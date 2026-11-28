// `render-audio`: render Mo Venture's sound effects and music loops.
//
//   monad script render-audio             re-render games/mo-venture/web/audio/
//   monad script render-audio -- --check  fail if any file is out of date
//
// (The `--` matters: without it `--check` is read by the script runner.)
//
// The assets are generated, so `--check` compares BYTES against what the
// renderer produces now: change a recipe, run this, and commit the result.
//
// The work is `forge_scripts::audio_assets`; this file parses argv and reports.

use std::path {Path}
use forge_scripts::args {has_flag}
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

def render_audio_main (args : List String) : IO I64 := do {
    let do_check : Bool := has_flag "--check" args;
    let root <- repo_root_or "render-audio";
    match (root) {
        Option.none => IO.pure 1,
        Option.some r => render_audio_at r do_check,
    }
}

def main (args : List String) : IO I64 := render_audio_main args
