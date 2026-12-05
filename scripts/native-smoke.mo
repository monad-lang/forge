// `native-smoke`: build the Canopy Studio binary and run its offscreen pixel
// probe.
//
//   monad script native-smoke            # build, then probe under SDL_VIDEO_DRIVER=offscreen
//   NO_BUILD=1 monad script native-smoke # probe the last build
//   monad script native-smoke -- --no-build   # the same, as a flag
//
// The work is `forge_scripts::native_app`; this file declares the clap spec
// and resolves the checkout.

use clap::spec {
    Cli.CommandSpec, Cli.command, Cli.with_args, Cli.positional, Cli.positional_optional,
    Cli.flag, Cli.flag_set, Cli.Parsed, Cli.positional_value, Cli.command_name
}
use clap::parse {Cli.run}
use forge_scripts::repo {repo_root_or}
use forge_scripts::native_app {native_smoke}

def native_smoke_spec : Cli.CommandSpec :=
    Cli.with_args
        [Cli.flag "no-build" "" "probe the last build instead of rebuilding"]
        (Cli.command "native-smoke" "Build and probe the native Studio (SDL3 offscreen)")

def native_smoke_decode (p : Cli.Parsed) : Result String Bool :=
    Result.ok (Cli.flag_set "no-build" p)

def native_smoke_run (no_build : Bool) : IO I64 := do {
    let root <- repo_root_or "native-smoke";
    match root {
        Option.none => IO.pure 1i64,
        Option.some r =>
            let root_dir : String := r in
            native_smoke root_dir no_build
    }
}

def main (args : List String) : IO I64 :=
    Cli.run native_smoke_spec args native_smoke_decode native_smoke_run
