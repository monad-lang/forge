// A deterministic PRNG and a string hash, for reproducible audio.
//
// The old in-browser synth used `Math.random()`. Rendering offline with a
// fixed stream is what makes regeneration reproducible, and therefore what
// makes `--check` mean anything: the same script must produce the same bytes
// every time, on every machine.

/// xorshift32 state, folded so a zero cannot stall the stream.
pub struct Noise {
    state : U32,
}

instance Copy Noise {
    def copy (n : Noise) : Pair Noise Noise := Pair.pair n n
}

/// A noise stream's state.
///
/// An accessor rather than a bare `p.state` read in a test body: reading a
/// field off a `Pair` payload is the shape the checker rejects, and a
/// one-line accessor costs nothing.
pub def noise_value (n : Noise) : U32 := n.state

/// The next state and a sample in `[-1, 1)`.
///
/// A plain `def`, not `pub def Noise.next`: a struct-named method used as a
/// `match` scrutinee makes the PATTERN matcher read the first component as a
/// field name ("field pattern names a field the constructor doesn't have").
///
/// A three-shift xorshift32, then the 32-bit value scaled exactly as the JS
/// `s >>> 0 / 4294967296 * 2 - 1` did.
pub def noise_next (n : Noise) : Pair Noise F64 :=
    let s0 : U32 := if n.state == 0u32 then 1u32 else n.state in
    let s1 : U32 := U32.xor s0 (U32.shl s0 13u32) in
    let s2 : U32 := U32.xor s1 (U32.shr s1 17u32) in
    let s3 : U32 := U32.xor s2 (U32.shl s2 5u32) in
    let unit : F64 := I64.to_f64 (U32.to_i64 s3) / 4294967296.0 in
    Pair.pair { state := s3 : Noise } (unit * 2.0 - 1.0)

/// FNV-1a over `s`'s bytes, as a `U32`: the seed for an event's or a track's
/// own noise stream, so each file's noise is fixed but distinct.
pub def noise_hash (s : String) : U32 :=
    fnv_go (String.to_list s) 2166136261u32

#[terminating]
def fnv_go (bytes : List U8) (h : U32) : U32 :=
    match bytes {
        List.empty => h,
        List.cons b rest =>
            // 16777619 is the FNV prime (2^24 + 2^8 + 0x93).
            fnv_go rest (U32.mul (U32.xor h (U8.to_u32 b)) 16777619u32),
    }

/// A noise stream seeded from `seed`; `0` is replaced, since xorshift cannot
/// leave zero.
pub def noise_of (seed : U32) : Noise :=
    { state := (if seed == 0u32 then 1u32 else seed) : Noise }

// ─── Tests ──────────────────────────────────────────────────────────────

#[test]
def test_hash_is_the_fnv_offset_basis_for_empty : Bool :=
    (noise_hash "") == 2166136261u32

#[test]
def test_hash_differs_per_name : Bool :=
    Bool.not ((noise_hash "sfx:jump") == (noise_hash "sfx:land"))

#[test]
def test_a_zero_seed_is_replaced : Bool :=
    match noise_next (noise_of 0u32) {
        Pair.pair n _ => Bool.not (noise_value n == 0u32),
    }

#[test]
def test_samples_stay_in_range : Bool :=
    // Eight consecutive values from a fixed seed, all inside [-1, 1).
    noise_in_range (noise_of (noise_hash "x")) 8

#[terminating]
def noise_in_range (n : Noise) (count : I64) : Bool :=
    if I64.lt count 1 then true
    else match noise_next n {
        Pair.pair next v =>
            let x : F64 := v in
            x < 1.0 && Bool.not (x < (0.0 - 1.0)) && noise_in_range next (count - 1),
    }

#[test]
def test_the_stream_repeats_from_the_same_seed : Bool :=
    match noise_next (noise_of 12345u32) {
        Pair.pair next1 v1 =>
            match noise_next (noise_of 12345u32) {
                Pair.pair next2 v2 =>
                    v1 == v2 && noise_value next1 == noise_value next2,
            },
    }

#[test]
def test_the_stream_advances : Bool :=
    // Two CONSECUTIVE samples differ: a stalled state renders silence.
    match noise_next (noise_of 7u32) {
        Pair.pair next1 v1 =>
            match noise_next next1 {
                Pair.pair _ v2 => Bool.not (v1 == v2),
            },
    }
