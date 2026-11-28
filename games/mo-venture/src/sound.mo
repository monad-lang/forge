// Mo Venture: sound events.
//
// The game does not play audio; it says what HAPPENED this frame, by name,
// and the page plays `web/audio/sfx/<name>.wav` (`web/audio.js`, fed through
// `forge_app::web`'s hidden `#forge-audio` element). The files are rendered
// by `monad script render-audio`; AUDIO.md is the sound design. The queue is
// cleared at the start of every frame (`mo.sound.clear` is the first system),
// so after a step it holds exactly that step's events.
//
// Event names: jump, double_jump, land, dash, spark, checkpoint, goal,
// slam, spin, crate_break, switch, gate_open, fall, zap, crumble, swap.

use forge_core::ecs {World}
use forge_app {hud_set, hud_get}

// The queue is the HUD entry `sfx` (space-separated names). Keeping it in
// the HUD resource rather than a new resource entity matters: a new entity in
// the world changed what the bot playthroughs did (PLAN.md, v5 notes).

/// Record that `name` happened this frame.
pub def world_sound (world : World) (name : String) : World :=
    match hud_get world "sfx" {
        Option.some prev0 =>
            let prev : String := prev0 in
            if String.is_empty prev then hud_set world "sfx" name
            else hud_set world "sfx" (String.concat prev (String.concat " " name)),
        Option.none => hud_set world "sfx" name
    }

/// This frame's events, space-separated, in the order they happened.
pub def world_sounds (world : World) : String :=
    match hud_get world "sfx" {
        Option.some s => s,
        Option.none => ""
    }

/// Forget last frame's events (the first system of every frame).
pub def world_clear_sounds (world : World) : World :=
    match hud_get world "sfx" {
        Option.some s => if String.is_empty s then world else hud_set world "sfx" "",
        Option.none => world
    }

/// The music for a level, by its name (the page plays `web/audio/music/<name>.wav`).
pub def music_for (level_name : String) : String :=
    if level_name == "Skyway" then "skyway"
    else if level_name == "Cloud Steps" then "clouds"
    else if level_name == "Drift Docks" then "docks"
    else if level_name == "Sun Spire" then "spire"
    else if level_name == "Vine Wall" then "vines"
    else if level_name == "Brick Yard" then "bricks"
    else "skyway"
