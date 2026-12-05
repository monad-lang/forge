// `render-textures`: render Mo Venture's tileable surface textures.
//
//   monad script render-textures              re-render games/mo-venture/web/textures/
//   monad script render-textures -- --check   fail if any file is out of date
//
// (The `--` matters: without it `--check` is read by the script runner.)
//
// The work is `forge_scripts::texture_assets`; this file declares the clap
// spec and reports.

use clap::spec {
    Cli.CommandSpec, Cli.command, Cli.with_args, Cli.flag, Cli.flag_set, Cli.Parsed
}
use clap::parse {Cli.run}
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

def render_textures_run (do_check : Bool) : IO I64 := do {
    let root <- repo_root_or "render-textures";
    match (root) {
        Option.none => IO.pure 1,
        Option.some r => render_textures_at r do_check,
    }
}

def render_textures_spec : Cli.CommandSpec :=
    Cli.with_args
        [Cli.flag "check" "" "fail if any file is out of date instead of writing"]
        (Cli.command "render-textures" "Render Mo Venture's tiled surface textures (or check them)")

def render_textures_decode (p : Cli.Parsed) : Result String Bool :=
    Result.ok (Cli.flag_set "check" p)

def main (args : List String) : IO I64 :=
    Cli.run render_textures_spec args render_textures_decode render_textures_run
