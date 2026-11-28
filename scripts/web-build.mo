// `web-build`: build a forge web app into target/web/<app>/.
//
//   devenv shell -- monad script web-build               # the forge demo
//   devenv shell -- monad script web-build mo-venture    # the example game
//   devenv shell -- monad script web-build studio        # the glTF editor
//   MONAD_SRC=/path/to/monad monad script web-build
//
// Apps: demo (motes/forge-app, bin forge-app-web, page web/), mo-venture
// (games/mo-venture, bin mo-venture-web) and studio (motes/forge-studio, bin
// forge-studio-web). The work is `forge_scripts::web`; this file parses argv
// and reports.

use forge_scripts::apps {app_of, app_names}
use forge_scripts::args {first_arg_or}
use forge_scripts::repo {repo_root_or, fail_as}
use forge_scripts::web {web_build}

def web_build_main (args : List String) : IO I64 := do {
    let name : String := first_arg_or "demo" args;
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

def main (args : List String) : IO I64 := web_build_main args
