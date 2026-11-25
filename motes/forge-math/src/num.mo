// forge-math: the F64 layer the rest of this mote is built on.
//
// These are thin, stable names for the toolchain's `init::math`, which landed
// after this module was first written (it used to build `sqrt`, `sin`, `cos`,
// `abs`, rounding and int<->float conversion by hand, because `init::number`
// had only `+ - * /` and the comparisons). `init::math` is pure Monad over the
// arithmetic natives, so it runs on native and wasm alike, and every function
// here is now one call into it.
//
// Two names keep a guard the toolchain function does not:
//
//   * `f64_sqrt` is 0 for `x <= 0` (the toolchain's is NaN for a negative);
//   * `f64_round` is ties-to-even, which is what this name has always meant
//     here (`F64.round` rounds ties away from zero).
//
// Only the handful of scalars a consumer cannot do without are re-exported
// from `lib.mo`; the rest stay private to this module.

use std::derive {}
use init::math {*}

pub def f64_pi : F64 := F64.pi

pub def f64_half_pi : F64 := F64.half_pi

pub def f64_tau : F64 := F64.tau

/// `|x|`.
pub def f64_abs (x : F64) : F64 := F64.abs x

pub def f64_neg (x : F64) : F64 := F64.neg x

pub def f64_min (a : F64) (b : F64) : F64 := F64.min a b

pub def f64_max (a : F64) (b : F64) : F64 := F64.max a b

pub def f64_clamp (lo : F64) (hi : F64) (x : F64) : F64 := F64.clamp lo hi x

/// A small absolute tolerance for comparing computed floats.
pub def f64_epsilon : F64 := 0.0001

pub def f64_approx (a : F64) (b : F64) : Bool := F64.approx f64_epsilon a b

pub def f64_approx_eps (eps : F64) (a : F64) (b : F64) : Bool := F64.approx eps a b

/// `sqrt x`, and `0` for `x <= 0` (the toolchain's `F64.sqrt` is NaN for a
/// negative argument).
pub def f64_sqrt (x : F64) : F64 :=
    if x <= 0.0 then 0.0 else F64.sqrt x

/// `x` with whole turns removed, in `[-pi, pi)`.
pub def f64_wrap_angle (x : F64) : F64 := F64.reduce_turn x

/// `sin x` for any `x`.
pub def f64_sin (x : F64) : F64 := F64.sin x

/// `cos x` for any `x`.
pub def f64_cos (x : F64) : F64 := F64.cos x

/// `x` rounded to an integer, ties to even (`F64.round` goes away from zero).
pub def f64_round (x : F64) : F64 := F64.round_half_even x

/// The largest integer `<= x`.
pub def f64_floor (x : F64) : F64 := F64.floor x

/// `1/x` (a named spelling, so formulas read as reciprocals).
pub def f64_recip (x : F64) : F64 := 1.0 / x

/// `I64 -> F64`, exact for every `|n| < 2^53`.
pub def f64_of_i64 (n : I64) : F64 := I64.to_f64 n

#[test]
def test_f64_abs_neg : Bool := f64_approx (f64_abs (0.0 - 3.5)) 3.5

#[test]
def test_f64_abs_pos : Bool := f64_approx (f64_abs 3.5) 3.5

#[test]
def test_f64_sqrt_perfect_square : Bool := F64.beq (f64_sqrt 25.0) 5.0

#[test]
def test_f64_sqrt_quarter : Bool := F64.beq (f64_sqrt 0.25) 0.5

#[test]
def test_f64_sqrt_zero_is_exact : Bool := F64.beq (f64_sqrt 0.0) 0.0

#[test]
def test_f64_sqrt_tiny_and_huge : Bool :=
    f64_approx_eps 0.0000000000000001 (f64_sqrt 0.0000000001) 0.00001
        && F64.beq (f64_sqrt 1000000000000.0) 1000000.0

#[test]
def test_f64_sqrt_two : Bool := f64_approx_eps 0.0000001 (f64_sqrt 2.0) 1.4142135623730951

/// A negative argument is 0 here, not the toolchain's NaN.
#[test]
def test_f64_sqrt_negative_is_zero : Bool := F64.beq (f64_sqrt (0.0 - 4.0)) 0.0

#[test]
def test_f64_sin_zero : Bool := f64_approx (f64_sin 0.0) 0.0

#[test]
def test_f64_sin_half_pi : Bool := f64_approx_eps 0.00001 (f64_sin f64_half_pi) 1.0

#[test]
def test_f64_cos_zero : Bool := f64_approx_eps 0.00001 (f64_cos 0.0) 1.0

#[test]
def test_f64_sin_pi_is_zero : Bool := f64_approx_eps 0.00001 (f64_sin f64_pi) 0.0

#[test]
def test_f64_cos_pi_is_neg_one : Bool := f64_approx_eps 0.00001 (f64_cos f64_pi) (0.0 - 1.0)

#[test]
def test_f64_sin_reduces_large : Bool :=
    // sin(2*pi + pi/2) = 1
    f64_approx_eps 0.00001 (f64_sin (f64_tau + f64_half_pi)) 1.0

#[test]
def test_f64_min_max_clamp : Bool :=
    f64_approx (f64_clamp 0.0 1.0 5.0) 1.0

#[test]
def test_f64_wrap_angle_small_is_identity : Bool :=
    F64.beq (f64_wrap_angle 1.25) 1.25 && F64.beq (f64_wrap_angle (0.0 - 3.0)) (0.0 - 3.0)

#[test]
def test_f64_wrap_angle_many_turns : Bool :=
    f64_approx_eps 0.000001 (f64_wrap_angle (1.0 + f64_tau * 1000.0)) 1.0
        && f64_approx_eps 0.000001 (f64_wrap_angle (0.0 - 1.0 - f64_tau * 1000.0)) (0.0 - 1.0)
        && f64_approx_eps 0.000001 (f64_wrap_angle (f64_pi + 0.5 + f64_tau * 77.0)) (0.5 - f64_pi)

def unit_circle_at (x : F64) : Bool :=
    let s : F64 := f64_sin x in
    let c : F64 := f64_cos x in
    f64_approx_eps 0.000001 (s * s + c * c) 1.0 && s <= 1.000001 && s >= 0.0 - 1.000001

/// Past 21pi the old reduction gave up; `sin^2 + cos^2` stays 1 far beyond.
#[test]
def test_f64_sin_cos_large_arguments : Bool :=
    let ok : F64 -> Bool := unit_circle_at in
    ok 100.0 && ok 1000.0 && ok 123456.789 && ok 1000000.0 && ok (0.0 - 1000000.0)

/// `sin` many turns out matches `sin` of the reduced angle.
#[test]
def test_f64_sin_periodic_far_out : Bool :=
    f64_approx_eps 0.00001 (f64_sin (0.7 + f64_tau * 5000.0)) (f64_sin 0.7)
        && f64_approx_eps 0.00001 (f64_cos (0.0 - 2.0 - f64_tau * 300.0)) (f64_cos 2.0)

#[test]
def test_f64_floor : Bool :=
    F64.beq (f64_floor 2.5) 2.0 && F64.beq (f64_floor (0.0 - 2.5)) (0.0 - 3.0) && F64.beq (f64_floor 3.0) 3.0
        && F64.beq (f64_floor (0.0 - 0.25)) (0.0 - 1.0) && F64.beq (f64_floor 0.75) 0.0
        && F64.beq (f64_floor 10000000000.5) 10000000000.0 && F64.beq (f64_floor (0.0 - 7.0)) (0.0 - 7.0)

#[test]
def test_f64_round_ties_to_even : Bool :=
    F64.beq (f64_round 2.5) 2.0 && F64.beq (f64_round 3.5) 4.0 && F64.beq (f64_round (0.0 - 1.4)) (0.0 - 1.0)

#[test]
def test_f64_of_i64 : Bool :=
    F64.beq (f64_of_i64 0) 0.0 && F64.beq (f64_of_i64 1) 1.0 && F64.beq (f64_of_i64 37) 37.0
        && F64.beq (f64_of_i64 1024) 1024.0 && F64.beq (f64_of_i64 (I64.sub 0 6)) (0.0 - 6.0)
