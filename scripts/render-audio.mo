// `render-audio`: render Mo Venture's sound effects and music loops.
//
//   monad script render-audio              re-render games/mo-venture/web/audio/
//   monad script render-audio -- --check   fail if any file is out of date
//
// (The `--` matters: without it `monad script` reads `--check` itself.)
//
// The assets are generated, so `--check` compares BYTES against what the
// renderer produces now: change a recipe, run this, and commit the result.
//
// The work is `forge_scripts::audio_assets`; this file declares the clap spec
// and reports.

use clap::spec {
    Cli.CommandSpec, Cli.command, Cli.with_args, Cli.positional, Cli.positional_optional,
    Cli.flag, Cli.flag_set, Cli.Parsed, Cli.positional_value, Cli.command_name
}
use clap::parse {Cli.run}
use forge_scripts::audio_assets {audio_dir, render_all, tracked_files}
use forge_scripts::repo {repo_root_or, say, say_err, status_ok}

/// Render (or check) everything under `root`, reporting the total.
pub def render_audio_at (root : String) (do_check : Bool) : IO I64 := do {
    let dir : String := audio_dir root;
    let bad <- render_all root do_check;
    if Bool.not (do_check) then do {
        let _ <- say (String.concat "render-audio: wrote " dir);
        IO.pure 0
    }
    else if status_ok bad then do {
        let _ <- say (String.concat_list
            ["render-audio: ", dir, " is up to date (", I64.to_string tracked_files, " files)"]);
        IO.pure 0
    }
    else do {
        let _ <- say_err (String.concat_list
            ["render-audio: ", I64.to_string bad,
                " file(s) out of date; run `monad script render-audio` and commit the result"]);
        IO.pure 1
    }
}

def render_audio_run (do_check : Bool) : IO I64 := do {
    let root <- repo_root_or "render-audio";
    match (root) {
        Option.none => IO.pure 1,
        Option.some r => render_audio_at r do_check,
    }
}

def render_audio_spec : Cli.CommandSpec :=
    Cli.with_args
        [Cli.flag "check" "" "fail if any file is out of date instead of writing"]
        (Cli.command "render-audio" "Render Mo Venture's WAV assets (or check them)")

def render_audio_decode (p : Cli.Parsed) : Result String Bool :=
    Result.ok (Cli.flag_set "check" p)

def main (args : List String) : IO I64 :=
    Cli.run render_audio_spec args render_audio_decode render_audio_run
