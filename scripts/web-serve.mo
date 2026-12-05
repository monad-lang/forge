// Build a forge web app and serve the built page for a browser.
//
//   monad script web-serve               # the demo, http://localhost:8080
//   monad script web-serve mo-venture    # the example game
//   monad script web-serve studio        # the glTF editor
//   PORT=9000 monad script web-serve
//   NO_BUILD=1 monad script web-serve mo-venture   # serve the last build
//
// The page is plain files under `target/web/<app>`, so any static server
// works; this one runs Python's, bound to loopback. ES modules and
// WebAssembly do not load from `file://` URLs, so opening `index.html`
// directly will not work.

use std::path {Path}
use std::process {exec_cmd}
use clap::spec {
    Cli.CommandSpec, Cli.command, Cli.with_args, Cli.positional, Cli.positional_optional,
    Cli.flag, Cli.flag_set, Cli.Parsed, Cli.positional_value, Cli.command_name
}
use clap::parse {Cli.run}
use forge_scripts::repo {repo_root_or, say, say_err, env_or, status_ok, run_in}
use forge_scripts::web {out_dir, build_unless_no_build}

/// Refuse to serve a directory with no `app.wasm` (a `NO_BUILD` with nothing
/// built in it).
def serve_have_build (dir : String) : IO Bool := do {
    let have <- IO.file_exists (Path.unsafe (String.concat dir "/app.wasm"));
    if Bool.not have then do {
        let _ <- say_err (String.concat_list
            ["web-serve: no build in ", dir, " (drop NO_BUILD)"]);
        IO.pure false
    }
    else IO.pure true
}

/// Is `python3` on PATH? `command -v` rather than a spawn attempt, so the
/// message names what is missing instead of failing inside the server.
def serve_have_python : IO Bool := do {
    let code <- run_in "/" "sh" ["-c", "command -v python3"];
    if Bool.not (status_ok code) then do {
        let _ <- say_err
            "web-serve: python3 not found; serve target/web with any static server";
        IO.pure false
    }
    else IO.pure true
}

/// Serve `dir`, after the checks. The server owns the terminal until Ctrl-C.
def serve_run (dir : String) : IO I64 := do {
    let port <- env_or "PORT" "8080";
    let _ <- say (String.concat_list
        ["web-serve: http://localhost:", port, "  (Ctrl-C to stop)"]);
    exec_cmd "python3"
        ["-m", "http.server", port, "--bind", "127.0.0.1", "--directory", dir]
}

/// Everything after the root is known: build, then check and serve.
def serve_at (name : String) (root : String) : IO I64 := do {
    let built <- build_unless_no_build "web-serve" root name;
    match (built) {
        Result.err code =>
            let c : I64 := code in
            IO.pure c,
        Result.ok _ => do {
            let dir : String := out_dir root name;
            let ready <- serve_have_build dir;
            if Bool.not ready then IO.pure 1
            else do {
                let py <- serve_have_python;
                if Bool.not py then IO.pure 1 else serve_run dir
            }
        },
    }
}

def serve_app (name : String) : IO I64 := do {
    let root <- repo_root_or "web-serve";
    match (root) {
        Option.none => IO.pure 1,
        Option.some r => serve_at name r,
    }
}

def web_serve_spec : Cli.CommandSpec :=
    Cli.with_args
        [Cli.positional_optional "app" "demo (default), mo-venture or studio"]
        (Cli.command "web-serve" "Build and serve a forge web app (PORT, NO_BUILD)")

def web_serve_decode (p : Cli.Parsed) : Result String String :=
    match Cli.positional_value 0i64 p {
        Option.some a => Result.ok a,
        Option.none => Result.ok "demo"
    }

def main (args : List String) : IO I64 :=
    Cli.run web_serve_spec args web_serve_decode serve_app
