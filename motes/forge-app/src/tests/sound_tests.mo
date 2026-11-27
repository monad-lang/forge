// forge-app sound hooks: the HUD's space-separated event names become the
// pure `SoundFx` values oak's `Command.sound` plays.

use lib::sound {sound_events, sound_fx, sound_hooks, sound_hooks_none}
use web_event::sound {SoundFx, Wave}

#[test]
def test_events_split_on_spaces : Bool :=
    List.length (sound_events "jump  spark") == 2
        && (match List.first (sound_events "jump  spark") {
                Option.some x => x == "jump",
                Option.none => false
            })

#[test]
def test_an_empty_queue_has_no_events : Bool :=
    List.length (sound_events "") == 0

#[test]
def test_no_hook_is_silent : Bool :=
    List.length (sound_fx sound_hooks_none "jump spark") == 0

#[test]
def test_a_hook_maps_names_in_order : Bool :=
    let h := sound_hooks (fn (n : String) =>
        if n == "jump" then [SoundFx.beep Wave.sine 440.0 0.2 50i64]
        else if n == "spark" then [SoundFx.beep Wave.triangle 880.0 0.2 40i64]
        else List.empty) in
    let xs := sound_fx h "jump nope spark" in
    List.length xs == 2
        && (match List.first xs {
                Option.some x => match x {
                    SoundFx.beep _ f _ _ => f == 440.0,
                    _ => false
                },
                Option.none => false
            })
