// Forge Studio, native: the binary's command line and the two run modes.
//
//   forge-studio [scene.gltf|scene.glb]  open the sample or a glTF/GLB file
//   forge-studio --quit-after 2000      close after a budget (CI/users)
//   forge-studio --smoke                the offscreen pixel gate, then exit
//   forge-studio --help                 usage
//
// Everything else lives in `lib::shell` (the window) and `lib::model` /
// `lib::view` (the pure half). The spec is clap's, so flag order, `--help` and
// a non-numeric `--quit-after` are handled by the shared parser.

use std::io {IO.println}
use std::parse {Parse.i64}
use init::copy {Copy}
use clap::spec {
    Cli.CommandSpec, Cli.command, Cli.with_args, Cli.positional_optional, Cli.flag,
    Cli.option_i64_optional, Cli.Parsed, Cli.positional_value, Cli.option_value,
    Cli.flag_set
}
use clap::parse {Cli.run}
use lib::model {StudioModel}
use lib::shell {StudioOutcome, initial_model, outcome_line, run_studio, smoke}

pub struct StudioCliArgs {
    scene : Option String,
    smoke : Bool,
    quit_after : I64
}

/// Immutable command-line data, read field-by-field in `studio_cli_run`;
/// identity `Copy` like the model's persistent structs (the checker cannot
/// resolve a parametric `Copy (Option A)`, so the instance is written here).
pub instance Copy StudioCliArgs {
    def copy (a : StudioCliArgs) : Pair StudioCliArgs StudioCliArgs := Pair.pair a a
}

pub def studio_cli_spec : Cli.CommandSpec :=
    Cli.with_args
        [Cli.positional_optional "scene" "a .gltf or .glb file (default: the built-in sample)",
         Cli.flag "smoke" "" "run the offscreen pixel gate and exit",
         Cli.option_i64_optional "quit-after" "" "MS" "close after a budget"]
        (Cli.command "forge-studio" "Forge Studio's native glTF viewer")

def studio_cli_decode (p : Cli.Parsed) : Result String StudioCliArgs :=
    let quit : I64 :=
        match Cli.option_value "quit-after" p {
            Option.some s =>
                (match (Parse.i64 s) {
                    Option.some n => n,
                    Option.none => 0i64
                }),
            Option.none => 0i64
        } in
    Result.ok
        { scene := Cli.positional_value 0i64 p,
          smoke := Cli.flag_set "smoke" p,
          quit_after := quit : StudioCliArgs }

def report (r : Result String StudioOutcome) : IO I64 :=
    match r {
        Result.err e => do {
            IO.println (String.concat "forge-studio: " e);
            IO.pure 1i64
        },
        Result.ok o => do {
            IO.println (outcome_line o);
            IO.pure 0i64
        }
    }

def run_main (initial : StudioModel) (quit_after_ms : I64) : IO I64 := do {
    let r <- run_studio initial quit_after_ms;
    report r
}

def studio_cli_run (a : StudioCliArgs) : IO I64 := do {
    let initial <- initial_model a.scene;
    if a.smoke
    then smoke initial
    else run_main initial a.quit_after
}

def main (args : List String) : IO I64 :=
    Cli.run studio_cli_spec args studio_cli_decode studio_cli_run
