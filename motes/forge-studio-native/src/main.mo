// Forge Studio, native: the binary's argument line and the two run modes.
//
//   forge-studio [scene.gltf|scene.glb]  open the sample or a glTF/GLB file
//   forge-studio --quit-after 2000      close after a budget (CI/users)
//   forge-studio --smoke               the offscreen pixel gate, then exit
//
// Everything else lives in `lib::shell` (the window) and `lib::model` / `lib::view`
// (the pure half).

use std::list {}
use std::io {IO.println}
use std::parse {Parse.i64}
use lib::model {StudioModel}
use lib::shell {StudioOutcome, initial_model, outcome_line, run_studio, smoke}

#[terminating]
def has_flag (flag : String) (args : List String) : Bool :=
    match args {
        List.empty => false,
        List.cons a rest =>
            if String.beq a flag then true else has_flag flag rest
    }

/// The first argument that is not a flag: the glTF path. `--quit-after` and its
/// value are skipped so the budget cannot be mistaken for a filename.
#[terminating]
def first_positional (args : List String) : Option String :=
    match args {
        List.empty => Option.none,
        List.cons a rest =>
            if String.beq a "--quit-after"
            then match rest {
                List.empty => Option.none,
                List.cons _ tail => first_positional tail
            }
            else if String.starts_with "-" a then first_positional rest
            else Option.some a
    }

/// `--quit-after <ms>`, or `0` for "run until the window is closed".
#[terminating]
def parse_quit_after (args : List String) : I64 :=
    match args {
        List.empty => 0i64,
        List.cons a rest =>
            if String.beq a "--quit-after"
            then match rest {
                List.empty => 0i64,
                List.cons v _ =>
                    match (Parse.i64 v) {
                        Option.some n => n,
                        Option.none => 0i64
                    }
            }
            else parse_quit_after rest
    }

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

def main (args : List String) : IO I64 := do {
    let initial <- initial_model (first_positional args);
    if has_flag "--smoke" args
    then smoke initial
    else run_main initial (parse_quit_after args)
}
