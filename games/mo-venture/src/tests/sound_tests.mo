// Mo Venture's event-name -> SoundFx table.

use lib::sound {sound_fx_for, mo_sound_hooks}
use forge_app {sound_fx}

#[test]
def test_mo_jump_is_one_short_sound : Bool :=
    List.length (sound_fx_for "jump") == 1

#[test]
def test_mo_unknown_event_is_silent : Bool :=
    List.length (sound_fx_for "not-an-event") == 0

#[test]
def test_mo_goal_is_an_arpeggio : Bool :=
    List.length (sound_fx_for "goal") >= 2

#[test]
def test_mo_hook_maps_the_hud_queue : Bool :=
    List.length (sound_fx mo_sound_hooks "jump spark") == 2

#[test]
def test_mo_every_event_has_a_sound_or_is_known_empty : Bool :=
    // The game's vocabulary (`sound.mo`'s header): every name is mapped.
    List.length (sound_fx_for "double_jump") == 2
        && List.length (sound_fx_for "land") == 1
        && List.length (sound_fx_for "dash") == 1
        && List.length (sound_fx_for "checkpoint") == 2
        && List.length (sound_fx_for "slam") == 1
        && List.length (sound_fx_for "spin") == 1
        && List.length (sound_fx_for "crate_break") == 1
        && List.length (sound_fx_for "switch") == 1
        && List.length (sound_fx_for "gate_open") == 1
        && List.length (sound_fx_for "fall") == 1
        && List.length (sound_fx_for "zap") == 1
        && List.length (sound_fx_for "crumble") == 1
        && List.length (sound_fx_for "swap") == 1
