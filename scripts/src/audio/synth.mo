// The synth primitives the WAV renderer builds on: envelopes, the three
// waveforms, and an RBJ biquad.
//
// These are ports of the pre-asset `web/audio.js` recipes, kept numerically
// identical where `F64` allows: exponential attack/decay envelopes, a
// polyBLEP-corrected square and sawtooth, and the cookbook biquad Web Audio's
// `BiquadFilterNode` uses.

use forge_scripts::audio::noise {Noise, noise_next}

/// The envelope's floor: -80 dB, the point the tails are cut at.
pub def env_eps : F64 := 0.0001

/// The gain at `tau` into a note of length `dur` with `attack` and `peak`.
///
/// Exponential attack from `env_eps` to `peak`, then exponential decay back to
/// `env_eps` at `dur`; after that the floor. Exponential in TIME on both
/// slopes, which is what `exponentialRampToValueAtTime` did.
pub def env_at (tau : F64) (attack : F64) (peak : F64) (dur : F64) : F64 :=
    if I64.beq (F64.to_i64 (if tau < 0.0 then 1.0 else 0.0)) 1 then env_eps
    else if tau < attack then
        env_eps * F64.pow_f64 (peak / env_eps) (tau / attack)
    else if tau < dur then
        peak * F64.pow_f64 (env_eps / peak) ((tau - attack) / (dur - attack))
    else env_eps

/// polyBLEP: the polynomial band-limited step that rounds a hard edge, so a
/// square wave does not alias at the top of its range.
pub def poly_blep (t : F64) (dt : F64) : F64 :=
    if t < dt then
        let x : F64 := t / dt in
        x + x - x * x - 1.0
    else if 1.0 - dt < t then
        let x : F64 := (t - 1.0) / dt in
        x * x + x + x + 1.0
    else 0.0

/// One sample of `type` at phase `t` (`[0, 1)`) for a step of `dt`.
///
/// `sine`, `square`, `sawtooth`, and anything else reads as `triangle` -- the
/// old `wave()`'s fallthrough, kept so a typo renders a triangle rather than
/// silence.
pub def wave_at (is_sine : Bool) (is_square : Bool) (is_saw : Bool) (t : F64) (dt : F64) : F64 :=
    if is_sine then F64.sin (2.0 * F64.pi * t)
    else if is_square then
        let v : F64 := if t < 0.5 then 1.0 else 0.0 - 1.0 in
        let wobbled : F64 := v + poly_blep t dt in
        // The second edge is half a cycle on, wrapped back into [0, 1).
        wobbled - poly_blep (fract_of (t + 0.5)) dt
    else if is_saw then
        2.0 * t - 1.0 - poly_blep t dt
    else
        // Triangle: |2t - 1| mapped to [-1, 1].
        2.0 * F64.abs (2.0 * t - 1.0) - 1.0

/// `a`'s fractional part in `[0, 1)`, for phase wrapping.
pub def fract_of (a : F64) : F64 := a - F64.floor a

/// The filter kinds `biquad_coeffs` understands.
///
/// The hand-written `Copy` below is what makes `kind` readable more than once
/// inside the renderer's loops: an enum bound by a parameter is affine without
/// one, exactly as a struct is (PLAN.md gap G3).
pub type FilterKind {
    lowpass,
    highpass,
    bandpass,
}

instance Copy FilterKind {
    def copy (k : FilterKind) : Pair FilterKind FilterKind := Pair.pair k k
}

// RBJ cookbook coefficients for `kind` at cutoff `f` with `Q`, all already
// divided by `a0`. The cutoff is clamped to 0.49 of the sample rate:
// `BiquadFilterNode` does the same, and it keeps the angle below Nyquist.
pub def biquad_coeffs (kind : FilterKind) (f : F64) (q : F64) (sr : F64) : BiquadCoeffs :=
    let cutoff : F64 := F64.min f (sr * 0.49) in
    let w0 : F64 := 2.0 * F64.pi * cutoff / sr in
    let c : F64 := F64.cos w0 in
    let s : F64 := F64.sin w0 in
    let alpha : F64 := s / (2.0 * q) in
    // The raw numerator, by kind. Spelled as a `match` in RETURN position
    // rather than `let raw := match ...`: a `let` whose right side is a match
    // does not parse in this compiler ("expected '('"), so the shape is a
    // named helper def instead.
    let raw : BiquadCoeffs := biquad_raw kind c alpha in
    normalized_raw raw (1.0 + alpha) (0.0 - 2.0 * c) (1.0 - alpha)

/// The un-normalized numerator for `kind`.
pub def biquad_raw (kind : FilterKind) (c : F64) (alpha : F64) : BiquadCoeffs :=
    match kind {
        FilterKind.lowpass =>
            { b0 := 0.5 * (1.0 - c), b1 := 1.0 - c, b2 := 0.5 * (1.0 - c),
              a1 := 0.0, a2 := 0.0 : BiquadCoeffs },
        FilterKind.highpass =>
            { b0 := 0.5 * (1.0 + c), b1 := 0.0 - (1.0 + c), b2 := 0.5 * (1.0 + c),
              a1 := 0.0, a2 := 0.0 : BiquadCoeffs },
        FilterKind.bandpass =>
            { b0 := alpha, b1 := 0.0, b2 := 0.0 - alpha, a1 := 0.0, a2 := 0.0 : BiquadCoeffs },
    }

/// `raw` with every coefficient divided by `a0`, and the real `a1`/`a2`.
pub def normalized_raw (raw : BiquadCoeffs) (a0 : F64) (a1 : F64) (a2 : F64) : BiquadCoeffs :=
    { b0 := raw.b0 / a0, b1 := raw.b1 / a0, b2 := raw.b2 / a0,
      a1 := a1 / a0, a2 := a2 / a0 : BiquadCoeffs }

/// A biquad's state, so `noiseBurst` and `hat` can run sample by sample.
pub struct BiquadState {
    x1 : F64,
    x2 : F64,
    y1 : F64,
    y2 : F64,
}

instance Copy BiquadState {
    def copy (b : BiquadState) : Pair BiquadState BiquadState := Pair.pair b b
}

/// A biquad's state, so `noiseBurst` and `hat` can run sample by sample.
pub struct BiquadState {
    x1 : F64,
    x2 : F64,
    y1 : F64,
    y2 : F64,
}

instance Copy BiquadState {
    def copy (b : BiquadState) : Pair BiquadState BiquadState := Pair.pair b b
}

/// The five RBJ coefficients. A struct rather than a tuple: a tuple TYPE is
/// refused in a signature, and named fields read better at the step site.
pub struct BiquadCoeffs {
    b0 : F64,
    b1 : F64,
    b2 : F64,
    a1 : F64,
    a2 : F64,
}

instance Copy BiquadCoeffs {
    def copy (c : BiquadCoeffs) : Pair BiquadCoeffs BiquadCoeffs := Pair.pair c c
}

/// One biquad step: the new state and the filtered sample.
/// A plain `def`, not `BiquadState.step`: a struct-named method used as a
/// `match` scrutinee makes the pattern matcher read the tuple's first
/// component as a field name (see `noise_next` in `audio::noise`).
pub def biquad_step (st : BiquadState) (k : BiquadCoeffs) (x0 : F64) : Pair BiquadState F64 :=
    let y0 : F64 := k.b0 * x0 + k.b1 * st.x1 + k.b2 * st.x2 - k.a1 * st.y1 - k.a2 * st.y2 in
    Pair.pair { x1 := x0, x2 := st.x1, y1 := y0, y2 := st.y1 : BiquadState } y0

/// A `BiquadState`'s newest output, for a test to read without a field pattern
/// on a tuple payload.
pub def biquad_out (st : BiquadState) : F64 := st.y1

// ─── Tests ──────────────────────────────────────────────────────────────

#[test]
def test_the_envelope_peaks_at_the_attack : Bool :=
    // Attack of 0.01 s, peak 0.3: at tau == attack the gain is the peak.
    F64.approx 0.000001 (env_at 0.01 0.01 0.3 0.2) 0.3

#[test]
def test_the_envelope_falls_below_its_peak_after_the_attack : Bool :=
    env_at 0.05 0.01 0.3 0.2 < 0.3

#[test]
def test_the_envelope_is_at_the_floor_before_the_note : Bool :=
    F64.approx 0.000001 (env_at 0.0 0.01 0.3 0.2) env_eps

#[test]
def test_the_envelope_is_at_the_floor_after_the_note : Bool :=
    F64.approx 0.000001 (env_at 0.5 0.01 0.3 0.2) env_eps

#[test]
def test_poly_blep_is_zero_away_from_an_edge : Bool :=
    F64.approx 0.000001 (poly_blep 0.5 0.01) 0.0

#[test]
def test_poly_blep_squares_toward_the_wrap : Bool :=
    // Past the wrap the term is (1 + x)^2 with x = (t - 1) / dt, so one
    // thousandth of a step before the end (x = -0.99) the value is 1e-4.
    F64.approx 0.000001 (poly_blep 0.9901 0.01) 0.0001

#[test]
def test_a_sine_starts_at_zero : Bool :=
    F64.approx 0.000001 (wave_at true false false 0.0 0.01) 0.0

#[test]
def test_a_sine_peaks_a_quarter_in : Bool :=
    F64.approx 0.000001 (wave_at true false false 0.25 0.01) 1.0

#[test]
def test_a_square_switches_sign_at_half : Bool :=
    // Away from the edges (polyBLEP is 0 there), the square is +1 then -1.
    let low : F64 := wave_at false true false 0.3 0.0001 in
    let high : F64 := wave_at false true false 0.7 0.0001 in
    low > 0.5 && high < (0.0 - 0.5)

#[test]
def test_a_saw_rises_across_the_phase : Bool :=
    let low : F64 := wave_at false false true 0.2 0.0001 in
    let high : F64 := wave_at false false true 0.8 0.0001 in
    high > low

#[test]
def test_a_triangle_is_odd_about_half : Bool :=
    F64.approx 0.000001 (wave_at false false false 0.5 0.01) (0.0 - 1.0)

#[test]
def test_a_lowpass_dc_gain_is_the_normalized_sum : Bool :=
    // The cookbook lowpass at 1 kHz / 44.1 kHz: (1 - c) / a0, a small positive
    // number (a 1 kHz cutoff well below Nyquist). The point is that it is
    // finite, positive and below unity -- not that it is exactly 1, which
    // would be a different (denormalized) coefficient set.
    let k : BiquadCoeffs := biquad_coeffs FilterKind.lowpass 1000.0 1.0 44100.0 in
    let dc : F64 := k.b0 + k.b1 + k.b2 in
    dc > 0.0 && dc < 1.0

#[test]
def test_the_cutoff_is_clamped_below_nyquist : Bool :=
    // A cutoff above Nyquist still yields finite coefficients.
    let k : BiquadCoeffs := biquad_coeffs FilterKind.lowpass 40000.0 1.0 44100.0 in
    F64.is_finite k.b0 && F64.is_finite k.a1

#[test]
def test_a_biquad_step_holds_its_state : Bool :=
    let st : BiquadState := { x1 := 0.0, x2 := 0.0, y1 := 0.0, y2 := 0.0 : BiquadState } in
    let k : BiquadCoeffs := { b0 := 0.5, b1 := 0.0, b2 := 0.0, a1 := 0.0, a2 := 0.0 : BiquadCoeffs } in
    match biquad_step st k 1.0 {
        Pair.pair next out =>
            F64.approx 0.000001 out 0.5 && F64.approx 0.000001 (biquad_out next) 0.5,
    }
