// forge-app: the game's sound-effect hook.
//
// A game records what happened in a frame as names in the HUD (`mo-venture`'s
// `sound.mo` writes `"jump spark"`); this module turns that text into the
// pure `SoundFx` values oak's `Command.sound` plays. The hook is a value, not
// IO, so the page's `update` stays pure and a native test can assert exactly
// which sounds a step asks for.
//
// The runtime synthesizes `beep`/`hit` and plays `file`; there is no music
// sequencer here (see `Audio`/`MediaCmd` for that).

use std::derive {}
use std::list {List.filter}
use init::copy {Copy}
use web_event::sound {SoundFx}

/// A game's name -> sounds mapping. `Copy` (a function value is shared).
pub struct SoundHooks {
    fx_for : String -> List SoundFx
}

pub instance Copy SoundHooks {
    def copy (h : SoundHooks) : Pair SoundHooks SoundHooks := Pair.pair h h
}

/// The engine demo's hook: no sounds.
pub def sound_hooks_none : SoundHooks :=
    { fx_for := (fn (_name : String) => List.empty) : SoundHooks }

/// A game's hook.
pub def sound_hooks (f : String -> List SoundFx) : SoundHooks :=
    { fx_for := f : SoundHooks }

/// `"jump spark"` -> `["jump", "spark"]`; empty names (a doubled space, an
/// empty queue) are dropped.
pub def sound_events (s : String) : List String :=
    List.filter (fn (x : String) => Bool.not (String.is_empty x)) (String.split s " ")

#[terminating]
def fx_go (h : SoundHooks) (names : List String) (acc : List SoundFx) : List SoundFx :=
    match names {
        List.empty => acc,
        List.cons n rest => fx_go h rest (List.append acc (h.fx_for n))
    }

/// Every sound the step's HUD text asks for, in order.
pub def sound_fx (h : SoundHooks) (s : String) : List SoundFx :=
    fx_go h (sound_events s) List.empty
