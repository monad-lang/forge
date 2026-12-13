// `web-build`: build a forge web app into target/web/<app>/.
//
//   devenv shell -- monad script web-build               # the forge demo
//   devenv shell -- monad script web-build mo-venture    # the example game
//   devenv shell -- monad script web-build studio        # the glTF editor
//   MONAD_SRC=/path/to/monad monad script web-build
//
// Apps: demo (motes/forge-app-web, bin forge-app-web, page web/), mo-venture
// (games/mo-venture-web, bin mo-venture-web) and studio (motes/forge-studio,
// bin forge-studio-web). The work is `forge_scripts::web`; this file declares
// the clap spec and reports.

use clap::spec {
    Cli.CommandSpec, Cli.command, Cli.with_args, Cli.positional, Cli.positional_optional,
    Cli.flag, Cli.flag_set, Cli.Parsed, Cli.positional_value, Cli.command_name
}
use clap::parse {Cli.run}
use forge_scripts::apps {app_of, app_names}
use forge_scripts::repo {repo_root_or, fail_as}
use forge_scripts::web {web_build}

def web_build_spec : Cli.CommandSpec :=
    Cli.with_args
        [Cli.positional_optional "app" "demo (default), mo-venture or studio"]
        (Cli.command "web-build" "Build a forge web app into target/web/<app>/")

def web_build_decode (p : Cli.Parsed) : Result String String :=
    match Cli.positional_value 0i64 p {
        Option.some a => Result.ok a,
        Option.none => Result.ok "demo"
    }

def web_build_app (name : String) : IO I64 := do {
    match (app_of name) {
        Option.none => fail_as "web-build"
            (String.concat_list ["unknown app '", name, "' (", app_names, ")"]) 2,
        Option.some app => do {
            let root <- repo_root_or "web-build";
            match (root) {
                Option.none => IO.pure 1,
                Option.some r => do {
                    let built <- web_build r app;
                    match (built) {
                        Result.err message => fail_as "web-build" message 1,
                        Result.ok code =>
                            let c : I64 := code in
                            IO.pure c,
                    }
                },
            }
        },
    }
}

def main (args : List String) : IO I64 :=
    Cli.run web_build_spec args web_build_decode web_build_app
