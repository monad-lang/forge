// The renderer: a mutable sample buffer plus the note primitives the effects
// and tracks are built from.
//
// A direct port of the `Renderer` class the pre-asset `web/audio.js` had (and
// of `scripts/render-audio.mjs`, which had already ported it). The shapes are
// kept exactly: an oscillator note with an exponential frequency ramp, a
// white-noise burst through a swept RBJ biquad, a hat, and an arpeggio.
//
// The buffer is a `Buf F64`, read and written in place through the handle the
// `Renderer` carries. `Array F64` cannot serve: its `set` is copy-then-write,
// which for a twenty-second track means millions of full-array copies.

// `init/buf` is the real surface; `std/buf`'s shim re-exports an explicit
// name list that does not yet include `Buf.new_f64`.
use init::buf {Buf, Buf.new_f64, Buf.get_f64, Buf.set_f64, Buf.length}
use forge_scripts::audio::noise {Noise, noise_of, noise_next}
use forge_scripts::audio::synth {
    env_at, wave_at, fract_of, biquad_coeffs, biquad_step,
    BiquadState, BiquadCoeffs, FilterKind,
}

/// A sample buffer, its rate, its noise stream, and where the last note ends.
///
/// `end_sample` is where the audible material stops, so the emitted file can
/// be trimmed: the envelopes decay to -80 dB and the rest is silence.
pub struct Renderer {
    /// Samples per second, as a float because every step divides by it.
    sr : F64,
    /// The buffer itself, mutated in place through `set_f64`.
    buf : Buf F64,
    /// Its length, cached: `Buf.length` boxes a `Shared` per call.
    len : I64,
    /// The effect's or track's own noise stream.
    noise : Noise,
    /// One past the last sample any note wrote into.
    end_sample : I64,
}

instance Copy Renderer {
    def copy (r : Renderer) : Pair Renderer Renderer := Pair.pair r r
}

/// A renderer for `count` samples at `sr`, seeded with `seed`.
pub def renderer_new (sr : I64) (count : I64) (seed : U32) : IO Renderer := do {
    let b <- Buf.new_f64 count;
    IO.pure { sr := I64.to_f64 sr, buf := b, len := count,
              noise := noise_of seed, end_sample := 0 : Renderer }
}

/// `n` as an index inside `[0, len]`.
pub def clamp_index (n : I64) (len : I64) : I64 :=
    if I64.lt n 0 then 0 else if I64.lt len n then len else n

/// `seconds` as a sample index, rounded as the JS `Math.round` did.
pub def sample_of (sr : F64) (seconds : F64) : I64 :=
    F64.to_i64 (F64.round (seconds * sr))

/// `f0`'s ramp toward `f1` at `tau` into a note of length `dur`.
///
/// Exponential -- a constant ratio per second -- which is what the old
/// `exponentialRampToValueAtTime` on a frequency did. A steady note
/// (`f1 == f0`) skips the `pow`, so it is exactly `f0`.
pub def sweep (f0 : F64) (f1 : F64) (tau : F64) (dur : F64) : F64 :=
    if f0 == f1 then f0
    else f0 * F64.pow_f64 (f1 / f0) (F64.min tau dur / dur)

/// A biquad's rest state: no history, so the first sample is unfiltered.
pub def zero_biquad : BiquadState :=
    { x1 := 0.0, x2 := 0.0, y1 := 0.0, y2 := 0.0 : BiquadState }

/// Add `v` to the buffer at `i`.
pub def mix_into (r : Renderer) (i : I64) (v : F64) : IO Unit := do {
    let prev : F64 := Buf.get_f64 r.buf i;
    Buf.set_f64 r.buf i (prev + v)
}

/// The buffer's value at `i`.
pub def value_at (r : Renderer) (i : I64) : F64 :=
    Buf.get_f64 r.buf i

/// Mark `at + dur + 0.05` as the new end: the old renderer cut every source
/// 50 ms after its envelope finished, so that tail is part of the sound.
pub def note_end (at : F64) (dur : F64) (sr : F64) (end_sample : I64) : I64 :=
    let e : I64 := sample_of sr (at + dur + 0.05) in
    if I64.lt end_sample e then e else end_sample

/// The renderer with its end marker advanced past the note at `at`.
def Renderer.touch (r : Renderer) (at : F64) (dur : F64) : Renderer :=
    { sr := r.sr, buf := r.buf, len := r.len, noise := r.noise,
      end_sample := note_end at dur r.sr r.end_sample : Renderer }

/// One oscillator note, mixed in.
///
/// `is_*` picks the waveform (`wave_at`'s three flags); `f1` is the ramp's
/// target, equal to `f0` for a steady note. `at` is the start in seconds and
/// `attack` the envelope's rise.
pub def tone (r : Renderer) (is_sine : Bool) (is_square : Bool) (is_saw : Bool) (f0 : F64) (f1 : F64) (dur : F64) (peak : F64) (at : F64) (attack : F64) : IO Renderer := do {
    let n0 : I64 := sample_of r.sr at;
    let n1 : I64 := clamp_index (sample_of r.sr (at + dur + 0.05)) r.len;
    let out <- tone_loop r is_sine is_square is_saw f0 f1 dur peak attack n0 n1 n0 0.0;
    // Advance the end marker: the file is trimmed to it, so a note that does
    // not touch it would be cut off.
    IO.pure (Renderer.touch out at dur)
}

/// The per-sample loop of `tone`.
///
/// The hot path of the whole renderer: one note is thousands of samples and a
/// track is tens of seconds. The phase is threaded as a parameter rather than
/// held in a mutable box, and every write goes straight to the `Buf`.
#[terminating]
def tone_loop (r : Renderer) (is_sine : Bool) (is_square : Bool) (is_saw : Bool) (f0 : F64) (f1 : F64) (dur : F64) (peak : F64) (attack : F64) (n0 : I64) (n1 : I64) (n : I64) (phase : F64) : IO Renderer := do {
    if I64.lt n1 n then IO.pure r
    else if I64.lt n n1 then do {
        let tau : F64 := I64.to_f64 (n - n0) / r.sr;
        let f : F64 := sweep f0 f1 tau dur;
        let dt : F64 := f / r.sr;
        let g : F64 := env_at tau attack peak dur;
        mix_into r n (wave_at is_sine is_square is_saw phase dt * g);
        let next_phase : F64 := fract_of (phase + dt);
        tone_loop r is_sine is_square is_saw f0 f1 dur peak attack n0 n1 (n + 1) next_phase
    }
    else IO.pure r
}

/// A white-noise burst through a biquad whose cutoff sweeps from `f0` to `f1`.
pub def noise_burst (r : Renderer) (kind : FilterKind) (f0 : F64) (f1 : F64) (dur : F64) (peak : F64) (at : F64) (attack : F64) : IO Renderer := do {
    let n0 : I64 := sample_of r.sr at;
    let n1 : I64 := clamp_index (sample_of r.sr (at + dur + 0.05)) r.len;
    let code : I64 := filter_code kind;
    let out <- noise_loop r code f0 f1 dur peak attack n0 n1 n0 zero_biquad r.noise;
    IO.pure (Renderer.touch out at dur)
}

/// A `FilterKind` as a number, so the loops can carry it as a `Copy` scalar.
///
/// A `Copy` instance for an enum does not resolve from another module (the
/// same gap `PLAN.md` G3 describes for structs), and the renderer's loops are
/// recursion whose parameters are re-used every sample. A small integer crosses
/// that boundary without a dependency on instance resolution.
pub def filter_code (kind : FilterKind) : I64 :=
    match kind {
        FilterKind.lowpass => 0,
        FilterKind.highpass => 1,
        FilterKind.bandpass => 2,
    }

/// `code`'s `FilterKind`, the inverse of `filter_code`.
pub def filter_of (code : I64) : FilterKind :=
    if I64.beq code 1 then FilterKind.highpass
    else if I64.beq code 2 then FilterKind.bandpass
    else FilterKind.lowpass

/// The per-sample loop of `noise_burst`, with the filter state and the noise
/// stream threaded.
///
/// The coefficients are recomputed per sample because the cutoff moves: the
/// old bridge drove `frequency.exponentialRampToValueAtTime`, and matching
/// its SHAPE is what preserves the sound. See `sweep`.
#[terminating]
def noise_loop (r : Renderer) (kind_code : I64) (f0 : F64) (f1 : F64) (dur : F64) (peak : F64) (attack : F64) (n0 : I64) (n1 : I64) (n : I64) (st : BiquadState) (nz : Noise) : IO Renderer := do {
    if I64.lt n1 n then IO.pure r
    else if I64.lt n n1 then do {
        let tau : F64 := I64.to_f64 (n - n0) / r.sr;
        let k : BiquadCoeffs := biquad_coeffs (filter_of kind_code) (sweep f0 f1 tau dur) 1.0 r.sr;
        match noise_next nz {
            Pair.pair nz2 x0 =>
                match biquad_step st k x0 {
                    Pair.pair st2 y0 => do {
                        mix_into r n (y0 * env_at tau attack peak dur);
                        noise_loop r kind_code f0 f1 dur peak attack n0 n1 (n + 1) st2 nz2
                    },
                },
        }
    }
    else IO.pure r
}

/// The hat's envelope floor, the same -80 dB the other envelopes use.
pub def hat_floor : F64 := 0.0001

/// A hat: noise through a fixed 7 kHz highpass with a hard 0.05 start.
///
/// The old hat had no attack ramp, so its gain starts at `0.05` and decays
/// exponentially over 40 ms rather than following `env_at`.
pub def hat (r : Renderer) (at : F64) : IO Renderer := do {
    let n0 : I64 := sample_of r.sr at;
    let n1 : I64 := clamp_index (sample_of r.sr (at + 0.06)) r.len;
    let st : BiquadState := zero_biquad;
    let out <- hat_loop r 7000.0 n0 n1 n0 st r.noise;
    IO.pure (Renderer.touch out at 0.06)
}

/// The hat's gain at `tau`: 0.05 falling to the floor over 40 ms, then the
/// floor. Separate from the loop so the shape reads as one line.
pub def hat_gain (tau : F64) : F64 :=
    if tau < 0.04 then 0.05 * F64.pow_f64 (hat_floor / 0.05) (tau * 25.0)
    else hat_floor

/// The per-sample loop of `hat`.
#[terminating]
def hat_loop (r : Renderer) (cutoff : F64) (n0 : I64) (n1 : I64) (n : I64) (st : BiquadState) (nz : Noise) : IO Renderer := do {
    if I64.lt n1 n then IO.pure r
    else if I64.lt n n1 then do {
        let tau : F64 := I64.to_f64 (n - n0) / r.sr;
        let k : BiquadCoeffs := biquad_coeffs FilterKind.highpass cutoff 1.0 r.sr;
        match noise_next nz {
            Pair.pair nz2 x0 =>
                match biquad_step st k x0 {
                    Pair.pair st2 y0 => do {
                        let g : F64 := hat_gain tau;
                        mix_into r n (y0 * g);
                        hat_loop r cutoff n0 n1 (n + 1) st2 nz2
                    },
                },
        }
    }
    else IO.pure r
}

/// Where the file should end: 5 ms past the last note's 50 ms tail.
///
/// The old `samples()` used `ceil((end + 0.005) * sr)`, clamped to the buffer
/// and to at least one sample.
pub def keep_count (r : Renderer) : I64 :=
    let n : I64 := F64.to_i64 (F64.ceil ((I64.to_f64 r.end_sample / r.sr + 0.005) * r.sr)) in
    if I64.lt r.len n then r.len else if I64.lt n 1 then 1 else n

/// The rendered samples, as a list, trimmed to `keep_count`.
///
/// `Buf.to_list` gives the whole buffer; the caller slices. Kept as a list
/// because that is what `wav_bytes` takes, and a track is a few hundred
/// thousand samples.
pub def samples_of (r : Renderer) (count : I64) : IO (List F64) :=
    gather_f64 (Shared.of r.buf) 0 count

/// Elements `[0, count)` of a buffer, in order. `std` ships `Buf.to_list_f32`
/// but no `F64` counterpart, so this is the gather the audio side needs.
///
/// The buffer travels as a `Shared` handle because every step reads it twice
/// (the recursion and the element read), and `Shared` is `Copy`.
#[terminating]
def gather_f64 (bs : Shared (Buf F64)) (i : I64) (count : I64) : IO (List F64) :=
    if I64.lt i count
    then do {
        let rest <- gather_f64 bs (i + 1) count;
        IO.pure (List.cons (Shared.read bs (fn b => Buf.get_f64 b i)) rest)
    }
    else IO.pure List.empty

/// The rendered samples, trimmed at the end marker, in ONE use of the
/// renderer.
///
/// `keep_count` and `samples_of` both read the renderer, and it is affine, so
/// the pair lives here rather than at each call site.
pub def render_trimmed (r : Renderer) : IO (List F64) := do {
    let keep : I64 := keep_count r;
    samples_of r keep
}

/// Renderer progress, for the caller to report: how many samples it will keep.
pub def rendered_count (r : Renderer) : I64 := keep_count r

// ─── Tests ──────────────────────────────────────────────────────────────

#[test]
def test_a_steady_sweep_is_exactly_the_frequency : Bool :=
    F64.approx 0.000001 (sweep 440.0 440.0 0.5 1.0) 440.0

#[test]
def test_a_rising_sweep_starts_at_f0 : Bool :=
    F64.approx 0.000001 (sweep 100.0 400.0 0.0 1.0) 100.0

#[test]
def test_a_rising_sweep_ends_at_f1 : Bool :=
    F64.approx 0.000001 (sweep 100.0 400.0 1.0 1.0) 400.0

#[test]
def test_a_sweep_is_clamped_past_the_note : Bool :=
    // tau > dur reads as dur, so the frequency stops at f1.
    F64.approx 0.000001 (sweep 100.0 400.0 5.0 1.0) 400.0

#[test]
def test_clamp_index_keeps_in_range : Bool :=
    (clamp_index (0 - 5) 10) == 0 && (clamp_index 5 10) == 5 && (clamp_index 50 10) == 10

#[test]
def test_a_note_extends_the_end_by_its_tail : Bool :=
    // 0.5 s at 44100 Hz, plus the 50 ms tail: 0.55 * 44100.
    (note_end 0.0 0.5 44100.0 0) == 24255

#[test]
def test_the_end_never_moves_backwards : Bool :=
    (note_end 0.0 0.1 44100.0 999999) == 999999

#[test]
def test_the_keep_count_has_a_five_ms_margin : Bool :=
    // 0.5 s of material at 44100 Hz: end_sample is 0.55 * 44100 = 24255, and
    // the file keeps ceil((0.55 + 0.005) * 44100) = 24476 samples.
    (keep_of 44100.0 100000 24255) == 24476

#[test]
def test_the_keep_count_stops_at_the_buffer : Bool :=
    (keep_of 44100.0 100 999999) == 100

#[test]
def test_the_keep_count_is_at_least_one : Bool :=
    // No material at all still keeps the 5 ms margin: 0.005 * 44100 = 221.
    (keep_of 44100.0 100000 0) == 221

/// The keep arithmetic on plain numbers, so a test needs no buffer.
///
/// `keep_count` is defined in terms of a `Renderer`; this is the same formula
/// with the buffer length passed explicitly, which is what the tests can build
/// without allocating one.
def keep_of (sr : F64) (len : I64) (end_sample : I64) : I64 :=
    let n : I64 := F64.to_i64 (F64.ceil ((I64.to_f64 end_sample / sr + 0.005) * sr)) in
    if I64.lt len n then len else if I64.lt n 1 then 1 else n


