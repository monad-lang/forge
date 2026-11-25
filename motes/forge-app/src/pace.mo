// The web frame pacer: when to step the simulation, and by how much. Native
// (and tested) because `web.mo` is web-only.
//
// `requestAnimationFrame` fires at the display's rate: 60 Hz on most
// screens, 90/120/144 Hz on many phones. Stepping on every callback made a
// 120 Hz phone do twice the work of a 60 Hz one for no visible gain, and it
// made frame-counted timers (the companion's leash delay) half as long.
// The pacer accumulates the elapsed time and steps only once at least
// `pace_min_step` has built up; a skipped callback draws nothing, and the
// canvas keeps showing the last frame. Inputs are not lost: a press stays in
// the page's `Input` until the next step reports it.

use init::copy {Copy}

/// Below this much accumulated time, skip the step (seconds). 11 ms lets a
/// 90 Hz screen step every frame and a 120/144 Hz one every other frame,
/// while a 60 Hz callback (16.7 ms, with jitter) always steps.
pub def pace_min_step : F64 := 0.011

/// The longest single step (seconds). A stalled tab or a slow frame is
/// clamped here so one step cannot carry Mo through a platform.
pub def pace_max_step : F64 := 0.1

/// The pacer's decision for one callback.
pub struct Pace {
    /// Step the simulation this callback?
    step : Bool,
    /// The step's `dt` (seconds); 0 when not stepping.
    dt : F64,
    /// Accumulated time carried to the next callback.
    acc : F64
}

pub instance Copy Pace {
    def copy (p : Pace) : Pair Pace Pace := Pair.pair p p
}

pub def pace_step (p : Pace) : Bool := p.step

pub def pace_dt (p : Pace) : F64 := p.dt

pub def pace_acc (p : Pace) : F64 := p.acc

/// `acc` carried in, `dt` elapsed since the last callback. The first step is
/// taken with whatever has accumulated (it may be 0: the very first frame).
pub def pace (acc : F64) (dt : F64) (first : Bool) : Pace :=
    let total : F64 := acc + dt in
    if first then { step := true, dt := 0.0, acc := 0.0 : Pace }
    // A repeated timestamp (dt 0: never from a real display, but a host or a
    // test may re-run a frame) steps with dt 0, so a frame can be redrawn.
    else if total > 0.0 && total < pace_min_step then { step := false, dt := 0.0, acc := total : Pace }
    else { step := true, dt := (if total > pace_max_step then pace_max_step else total), acc := 0.0 : Pace }

// ── Tests ───────────────────────────────────────────────────────────

#[test]
def test_60hz_steps_every_frame : Bool :=
    let p : Pace := pace 0.0 0.0166 false in
    p.step && p.dt == 0.0166

#[test]
def test_120hz_steps_every_other_frame : Bool :=
    let a : Pace := pace 0.0 0.0083 false in
    let b : Pace := pace a.acc 0.0083 false in
    Bool.not a.step && b.step && b.dt > 0.0165 && b.dt < 0.0167

#[test]
def test_a_repeated_timestamp_redraws : Bool :=
    let p : Pace := pace 0.0 0.0 false in
    p.step && p.dt == 0.0

#[test]
def test_a_stall_is_clamped : Bool :=
    let p : Pace := pace 0.0 2.0 false in
    p.step && p.dt == pace_max_step

#[test]
def test_the_first_frame_steps_with_zero : Bool :=
    let p : Pace := pace 0.0 0.0 true in
    p.step && p.dt == 0.0
