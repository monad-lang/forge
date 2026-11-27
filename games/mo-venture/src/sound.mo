// Mo Venture: sound events.
//
// The game does not play audio; it says what HAPPENED this frame, by name,
// and the page plays it (`web/index.html`'s Web Audio bridge, fed through
// `forge_app::web`'s hidden `#forge-audio` element; see AUDIO.md for the
// sound design). The queue is cleared at the start of every frame
// (`mo.sound.clear` is the first system), so after a step it holds exactly
// that step's events.
//
// Event names: jump, double_jump, land, dash, spark, checkpoint, goal,
// slam, spin, crate_break, switch, gate_open, fall, zap, crumble, swap.

use forge_core::ecs {World}
use forge_app {hud_set, hud_get, SoundHooks, sound_hooks}
use web_event::sound {SoundFx, Wave}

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

/// The music for a level, by its name (the page's sequencer knows these).
pub def music_for (level_name : String) : String :=
    if level_name == "Skyway" then "skyway"
    else if level_name == "Cloud Steps" then "clouds"
    else if level_name == "Drift Docks" then "docks"
    else if level_name == "Sun Spire" then "spire"
    else if level_name == "Vine Wall" then "vines"
    else if level_name == "Brick Yard" then "bricks"
    else "skyway"

/// The sounds an event name asks for. The old `audio.js` recipes swept
/// frequency or filtered noise; `SoundFx` is an oscillator note or a
/// lowpassed hit, so these are the closest shapes, not the originals.
pub def sound_fx_for (name : String) : List SoundFx :=
    if name == "jump" then
        [SoundFx.beep Wave.square 440.0 0.22 90i64]
    else if name == "double_jump" then
        [SoundFx.beep Wave.square 620.0 0.20 80i64, SoundFx.beep Wave.sine 880.0 0.15 70i64]
    else if name == "land" then
        [SoundFx.hit 0.22 70i64 800.0]
    else if name == "dash" then
        [SoundFx.hit 0.16 110i64 2000.0]
    else if name == "spark" then
        [SoundFx.beep Wave.sine 1046.0 0.18 60i64]
    else if name == "checkpoint" then
        [SoundFx.beep Wave.triangle 660.0 0.22 110i64, SoundFx.beep Wave.triangle 990.0 0.18 120i64]
    else if name == "goal" then
        [SoundFx.beep Wave.triangle 523.0 0.25 120i64, SoundFx.beep Wave.triangle 659.0 0.25 120i64,
         SoundFx.beep Wave.triangle 784.0 0.30 200i64]
    else if name == "slam" then
        [SoundFx.hit 0.35 150i64 500.0]
    else if name == "spin" then
        [SoundFx.beep Wave.sawtooth 300.0 0.15 120i64]
    else if name == "crate_break" then
        [SoundFx.hit 0.30 120i64 1200.0]
    else if name == "switch" then
        [SoundFx.beep Wave.square 500.0 0.18 70i64]
    else if name == "gate_open" then
        [SoundFx.beep Wave.triangle 220.0 0.24 220i64]
    else if name == "fall" then
        [SoundFx.beep Wave.sawtooth 440.0 0.20 200i64]
    else if name == "zap" then
        [SoundFx.hit 0.30 120i64 3000.0]
    else if name == "crumble" then
        [SoundFx.hit 0.20 100i64 600.0]
    else if name == "swap" then
        [SoundFx.beep Wave.sine 700.0 0.18 80i64]
    else List.empty

/// The page's hook: the HUD's `sfx` names -> their sounds.
pub def mo_sound_hooks : SoundHooks := sound_hooks sound_fx_for
