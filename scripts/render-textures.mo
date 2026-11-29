// `render-textures`: render Mo Venture's tileable surface textures.
//
//   monad script render-textures              re-render games/mo-venture/web/textures/
//   monad script render-textures -- --check   fail if any file is out of date
//
// (The `--` matters: without it `--check` is read by the script runner.)
//
// The work is `forge_scripts::texture_assets`; this file parses argv and
// reports.

use forge_scripts::args {has_flag}
use forge_scripts::repo {repo_root_or, say, say_err, status_ok}
use forge_scripts::texture_assets {textures_dir, render_textures, texture_count}

pub def render_textures_at (root : String) (do_check : Bool) : IO I64 := do {
    let dir : String := textures_dir root;
    let bad <- render_textures root do_check;
    if Bool.not do_check then do {
        let _ <- say (String.concat "render-textures: wrote " dir);
        IO.pure 0
    }
    else if status_ok bad then do {
        let _ <- say (String.concat_list
            ["render-textures: ", dir, " is up to date (", I64.to_string texture_count, " files)"]);
        IO.pure 0
    }
    else do {
        let _ <- say_err (String.concat_list
            ["render-textures: ", I64.to_string bad,
                " file(s) out of date; run `monad script render-textures` and commit the result"]);
        IO.pure 1
    }
}

def render_textures_main (args : List String) : IO I64 := do {
    let do_check : Bool := has_flag "--check" args;
    let root <- repo_root_or "render-textures";
    match root {
        Option.none => IO.pure 1,
        Option.some r => render_textures_at r do_check
    }
}

def main (args : List String) : IO I64 := render_textures_main args
