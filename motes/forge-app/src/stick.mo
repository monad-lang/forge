// The touch stick's pure math, native so it can be tested (web.mo is
// web-only).
//
// The stick FLOATS: it is centred where the thumb lands inside the stick
// zone (the lower-left of the screen), so a thumb never starts off-centre
// and the stick never has to be found by feel. Offsets below are from that
// centre, in CSS pixels.
//
// It is ANALOG: past a dead zone, the tilt follows a response curve, so a
// small tilt walks and only a full one runs. The dead zone has hysteresis
// (it engages at `stick_engage` and lets go only below `stick_release`), so
// a thumb resting near the edge of the dead zone does not flicker between
// moving and standing.

use std::list {}
use init::copy {Copy}
use forge_math {f64_abs, f64_sqrt}

/// The stick's radius in CSS pixels: a full tilt is this far from the centre.
pub def stick_radius : F64 := 60.0

/// The radius the knob is drawn within (the base ring's radius).
pub def stick_ring : F64 := 60.0

/// The tilt (fraction of the radius) that starts the stick moving.
pub def stick_engage : F64 := 0.25

/// The tilt below which a moving stick stops (less than `stick_engage`).
pub def stick_release : F64 := 0.15

/// One reading of the stick: the analog `(x, y)` (each -1..1, the length at
/// most 1; `y` < 0 is up/forward, as on screen) and whether it is engaged
/// (the hysteresis state the next reading starts from).
pub struct StickOut {
    x : F64,
    y : F64,
    engaged : Bool
}

pub instance Copy StickOut {
    def copy (o : StickOut) : Pair StickOut StickOut := Pair.pair o o
}

pub def stick_out_x (o : StickOut) : F64 := o.x

pub def stick_out_y (o : StickOut) : F64 := o.y

pub def stick_out_engaged (o : StickOut) : Bool := o.engaged

/// The response curve on the normalized tilt past the dead zone: `t^1.5`,
/// gentle near the centre and 1 at full tilt.
pub def stick_curve (t : F64) : F64 :=
    if t <= 0.0 then 0.0 else if t >= 1.0 then 1.0 else t * f64_sqrt t

/// The stick's value for an offset `(dx, dy)` from its centre, given whether
/// it was engaged on the previous reading.
pub def stick_value (dx : F64) (dy : F64) (engaged : Bool) : StickOut :=
    let len : F64 := stick_len dx dy in
    let tilt : F64 := len / stick_radius in
    let on : Bool := if engaged then tilt >= stick_release else tilt >= stick_engage in
    if Bool.not on || len <= 0.0 then { x := 0.0, y := 0.0, engaged := false : StickOut }
    else
        let t : F64 := (if tilt > 1.0 then 1.0 else tilt) in
        let mag : F64 := stick_curve ((t - stick_release) / (1.0 - stick_release)) in
        { x := dx / len * mag, y := dy / len * mag, engaged := true : StickOut }

/// Dead zone, as a fraction of the radius: a thumb has to move this far
/// before any direction engages (0.25 was too twitchy in play).
pub def stick_dead : F64 := 0.4

/// Half the diagonal cone (22.5 degrees): a drag this side of an axis
/// counts toward it, so eight directions come out of a round stick.
pub def stick_cone : F64 := 0.41421356

pub def stick_len (x : F64) (y : F64) : F64 := f64_sqrt (x * x + y * y)

/// The direction keys `(dx, dy)` (from the stick's centre) asks for, as
/// four booleans (W, S, A, D). Past the dead zone, the dominant axis wins
/// inside its cone; a diagonal engages both.
pub def stick_dirs (x : F64) (y : F64) : List Bool :=
    let len : F64 := stick_len x y in
    if len < stick_radius * stick_dead then [false, false, false, false]
    else
        let ax : F64 := f64_abs x in
        let ay : F64 := f64_abs y in
        let wide : Bool := ay >= ax * stick_cone in
        let tall : Bool := ax >= ay * stick_cone in
        [ y < 0.0 && wide, y > 0.0 && wide, x < 0.0 && tall, x > 0.0 && tall ]

/// The knob offset for the drawn position, clamped to the ring.
pub def knob_of (x : F64) (y : F64) : Pair F64 F64 :=
    let len : F64 := stick_len x y in
    if len > stick_ring && len > 0.0
    then Pair.pair (x * stick_ring / len) (y * stick_ring / len)
    else Pair.pair x y

// ── Tests ───────────────────────────────────────────────────────────
//
// `stick_dirs`/`knob_of` take offsets from the stick CENTRE, which is what
// `stick_model` computes as `(offset_x - stick_radius, offset_y -
// stick_radius)`. A raw DOM offset of `(78,78)` is therefore `(0,0)` here.

/// The centre must be neutral. This is the regression: when the knob was the
/// event target, its centre reached `stick_model` as `(-46,-46)` and engaged
/// W+A.
#[test]
def test_centre_is_neutral : Bool :=
    stick_dirs 0.0 0.0 == [false, false, false, false]

#[test]
def test_inside_the_dead_zone_is_neutral : Bool :=
    stick_dirs 20.0 0.0 == [false, false, false, false]

#[test]
def test_right_is_d : Bool :=
    stick_dirs 60.0 0.0 == [false, false, false, true]

#[test]
def test_up_is_w : Bool :=
    stick_dirs 0.0 (0.0 - 60.0) == [true, false, false, false]

#[test]
def test_down_right_is_both : Bool :=
    stick_dirs 50.0 50.0 == [false, true, false, true]

#[test]
def test_up_left_is_both : Bool :=
    stick_dirs (0.0 - 50.0) (0.0 - 50.0) == [true, false, true, false]

#[test]
def test_knob_is_clamped : Bool :=
    match knob_of 200.0 0.0 {
        Pair.pair kx ky => f64_abs (kx - stick_ring) < 0.001 && f64_abs ky < 0.001
    }

// ── The analog stick ────────────────────────────────────────────────

#[test]
def test_analog_centre_and_dead_zone_are_still : Bool :=
    let a : StickOut := stick_value 0.0 0.0 false in
    let b : StickOut := stick_value (stick_radius * 0.2) 0.0 false in
    a.x == 0.0 && a.y == 0.0 && Bool.not b.engaged && b.x == 0.0

/// Hysteresis: 0.2 of the radius does not start the stick, but keeps a
/// moving one moving; below 0.15 it stops.
#[test]
def test_analog_hysteresis : Bool :=
    let r : F64 := stick_radius in
    Bool.not (stick_out_engaged (stick_value (r * 0.2) 0.0 false))
        && stick_out_engaged (stick_value (r * 0.2) 0.0 true)
        && Bool.not (stick_out_engaged (stick_value (r * 0.1) 0.0 true))

/// The curve: a half tilt is well under half speed, a full tilt is 1, and a
/// drag past the ring stays 1.
#[test]
def test_analog_curve : Bool :=
    let half : StickOut := stick_value (stick_radius * 0.5) 0.0 true in
    let full : StickOut := stick_value 0.0 (0.0 - stick_radius) true in
    let past : StickOut := stick_value (stick_radius * 3.0) 0.0 true in
    half.x > 0.1 && half.x < 0.4 && f64_abs (full.y + 1.0) < 0.000001 && f64_abs (past.x - 1.0) < 0.000001

#[test]
def test_analog_curve_is_monotonic : Bool :=
    stick_curve 0.2 < stick_curve 0.4 && stick_curve 0.4 < stick_curve 0.8 && stick_curve 0.8 < stick_curve 1.0

#[test]
def test_knob_passes_through_inside : Bool :=
    match knob_of 12.0 (0.0 - 7.0) {
        Pair.pair kx ky => f64_abs (kx - 12.0) < 0.001 && f64_abs (ky + 7.0) < 0.001
    }
