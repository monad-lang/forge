// Build an app, then serve the page and the auth API from one broker process.
//
//   monad script serve-online mo-venture
//   PORT=9000 NO_BUILD=1 monad script serve-online mo-venture
//
// Development defaults: loopback origin, the dev provider enabled (it signs in
// a named player without a provider), no TLS. Production sets PUBLIC_ORIGIN,
// CSRF_SECRET, FORGE_ONLINE_DEV=0 and terminates TLS at a reverse proxy; Moon
// is plain HTTP and `PUBLIC_ORIGIN` is configuration, never derived from the
// request's `Host`.
//
// The broker reads its settings from the environment, so this script builds,
// then sets the four variables and hands over to `monad run services/forge-online`.

use std::process {exec_cmd, Proc.shell_quote}
use clap::spec {
    Cli.CommandSpec, Cli.command, Cli.with_args, Cli.positional, Cli.positional_optional,
    Cli.flag, Cli.flag_set, Cli.Parsed, Cli.positional_value, Cli.command_name
}
use clap::parse {Cli.run}
use forge_scripts::repo {repo_root_or, say, say_err, env_or, status_ok}
use forge_scripts::web {out_dir, build_unless_no_build}

/// The environment the broker reads, in the order the shell set it. Each value
/// honours the caller's own setting first, which is what makes a production
/// run (`PUBLIC_ORIGIN=https://... CSRF_SECRET=...`) the same command.
pub def online_env (root : String) (name : String) (port : String) : IO (List (Pair String String)) := do {
    let static_dir <- env_or "FORGE_STATIC_DIR" (out_dir root name);
    let origin <- env_or "PUBLIC_ORIGIN" (String.concat_list ["http://127.0.0.1:", port]);
    let dev <- env_or "FORGE_ONLINE_DEV" "1";
    IO.pure [
        Pair.pair "FORGE_STATIC_DIR" static_dir,
        Pair.pair "PUBLIC_ORIGIN" origin,
        Pair.pair "FORGE_PORT" port,
        Pair.pair "FORGE_ONLINE_DEV" dev,
    ]
}

/// `NAME='value' ...` for a `sh -c` prefix. Every value is quoted: an origin
/// or a path may contain characters a shell would otherwise split.
#[terminating]
def online_assign (env : List (Pair String String)) : String :=
    match (env) {
        List.empty => "",
        List.cons p rest =>
            match (p) {
                Pair.pair k v =>
                    String.concat (String.concat k "=") (String.concat (Proc.shell_quote v) (online_assign rest)),
            },
    }

/// Run the broker with that environment. `exec` so its signals are the
/// caller's, as the shell's own `exec monad run` did.
pub def online_run (root : String) (env : List (Pair String String)) (origin : String) (dev : String) : IO I64 := do {
    let _ <- say (String.concat_list
        ["serve-online: ", origin, "  (dev provider: ", dev, ")"]);
    let service : String := String.concat root "/services/forge-online";
    let line : String := String.concat_list
        [online_assign env, " exec monad run ", Proc.shell_quote service];
    exec_cmd "sh" ["-c", line]
}

/// Everything after the root is known: build, then hand over to the broker.
def online_at (name : String) (root : String) : IO I64 := do {
    let built <- build_unless_no_build "serve-online" root name;
    match (built) {
        Result.err code =>
            let c : I64 := code in
            IO.pure c,
        Result.ok _ => do {
            let port <- env_or "PORT" "8080";
            let env <- online_env root name port;
            let origin <- env_or "PUBLIC_ORIGIN" (String.concat_list ["http://127.0.0.1:", port]);
            let dev <- env_or "FORGE_ONLINE_DEV" "1";
            online_run root env origin dev
        },
    }
}

def online_app (name : String) : IO I64 := do {
    let root <- repo_root_or "serve-online";
    match (root) {
        Option.none => IO.pure 1,
        Option.some r => online_at name r,
    }
}

def serve_online_spec : Cli.CommandSpec :=
    Cli.with_args
        [Cli.positional_optional "app" "mo-venture (default)"]
        (Cli.command "serve-online" "Build an app and serve its page plus the auth broker")

def serve_online_decode (p : Cli.Parsed) : Result String String :=
    match Cli.positional_value 0i64 p {
        Option.some a => Result.ok a,
        Option.none => Result.ok "mo-venture"
    }

def main (args : List String) : IO I64 :=
    Cli.run serve_online_spec args serve_online_decode online_app
