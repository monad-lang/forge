// Write 16-bit mono PCM WAV files.
//
// A 44-byte canonical RIFF header and then the samples, little-endian, exactly
// what `decodeAudioData` and `<audio>` accept everywhere. Both sample rates
// the game uses (44.1 kHz effects, 22.05 kHz music) are mono and 16-bit, which
// is why `.wav` is the format: no decoder is needed to regenerate them.
//
// Bytes are built as `List U8`, which has no `BEq` instance in `std`, so the
// header assertions below compare byte by byte rather than with `==`.

use std::path {Path}
use std::process {Proc.capture}
use forge_scripts::audio::lists {drop_n}

/// `v` clamped to the representable range.
pub def clip (v : F64) : F64 :=
    if v < (0.0 - 1.0) then 0.0 - 1.0
    else if 1.0 < v then 1.0
    else v

/// `v` as a signed 16-bit sample, rounded as the JS `Math.round` did.
pub def to_i16 (v : F64) : I64 := F64.to_i64 (F64.round (clip v * 32767.0))

/// `n`'s low byte, masked into range.
///
/// The `(x : U8)` ascription, NOT `U8.of`: `U8.of` type-checks but does not
/// convert (it silently yields the wrong value at run time), while an
/// ascription to `U8` converts. The mask keeps the value inside 0..255, which
/// is all a WAV header ever needs.
pub def low_byte (n : I64) : U8 := (I64.and n 255 : U8)

/// `n`'s byte at `shift` bits up, masked into range.
///
/// The mask is load-bearing, and so is the choice of `/`: an ascription to
/// `U8` does NOT truncate in this compiler (a real gap -- `(16384 : U8)`
/// keeps 16384), so the value has to be brought into 0..255 first. A WAV
/// sample may be negative, and its bytes are the TWO'S COMPLEMENT ones, so
/// mask to 16 bits before splitting rather than dividing a negative.
pub def byte_at_shift (n : I64) (shift : I64) : U8 :=
    (I64.and (I64.div n (pow2 shift)) 255 : U8)

/// The two's-complement byte of a signed 16-bit sample at `shift`.
///
/// Separate from `byte_at_shift` because a sample may be negative and its
/// bytes are two's complement: mask to 16 bits first. A header FIELD is never
/// negative and may be 32 bits wide, so masking it to 16 would truncate a
/// music file's data size (which is how a 22-second track came out as 0.6 s).
pub def sample_byte (s : I64) (shift : I64) : U8 :=
    byte_at_shift (I64.and s 65535) shift

/// 2^shift, for the byte extraction above.
#[terminating]
def pow2 (shift : I64) : I64 :=
    if I64.lt shift 1 then 1 else I64.mul 2 (pow2 (shift - 1))

/// `n`'s low byte then high byte, little-endian.
pub def le16 (n : I64) : List U8 :=
    [byte_at_shift n 0, byte_at_shift n 8]

/// `n` as four little-endian bytes.
pub def le32 (n : I64) : List U8 :=
    [byte_at_shift n 0, byte_at_shift n 8, byte_at_shift n 16, byte_at_shift n 24]

/// The 44-byte canonical header for `sample_count` 16-bit mono samples at
/// `sr`.
pub def wav_header (sample_count : I64) (sr : I64) : List U8 :=
    let data_bytes : I64 := sample_count * 2 in
    // In header order: "RIFF", size, "WAVE", "fmt ", 16, then
    // PCM / mono / rate / byte-rate / block-align / bits, then the data chunk.
    List.append (String.to_list "RIFF")
      (List.append (le32 (36 + data_bytes))
        (List.append (String.to_list "WAVE")
          (List.append (String.to_list "fmt ")
            (List.append (le32 16)
              (List.append (le16 1)
                (List.append (le16 1)
                  (List.append (le32 sr)
                    (List.append (le32 (sr * 2))
                      (List.append (le16 2)
                        (List.append (le16 16)
                          (List.append (String.to_list "data")
                            (le32 data_bytes))))))))))))

/// The samples as little-endian bytes, with the count that went in.
///
/// The count comes out of the same walk because a `List` is affine (see
/// `wav_bytes`). Bytes are accumulated in REVERSE and reversed at the end:
/// appending to the tail of an accumulator per sample is quadratic, and a
/// music track is hundreds of thousands of samples.
#[terminating]
def sample_bytes_rev (samples : List F64) (acc : List U8) (count : I64) : Pair I64 (List U8) :=
    match samples {
        List.empty => Pair.pair count acc,
        List.cons v rest =>
            // `and` on the high byte, because an arithmetic shift of a
            // negative sample would otherwise sign-extend into it.
            let s : I64 := to_i16 v in
            let lo : U8 := sample_byte s 0 in
            let hi : U8 := sample_byte s 8 in
            // Consumed hi then lo: the accumulator reads in reverse, so
            // reversing it puts lo first, which is little-endian.
            sample_bytes_rev rest (List.cons hi (List.cons lo acc)) (count + 1),
    }

/// `xs` reversed, in linear time.
#[terminating]
def reverse_u8 (xs : List U8) (acc : List U8) : List U8 :=
    match xs {
        List.empty => acc,
        List.cons x rest => reverse_u8 rest (List.cons x acc),
    }

/// The samples as little-endian bytes, with the count.
pub def sample_bytes (samples : List F64) : Pair I64 (List U8) :=
    match sample_bytes_rev samples List.empty 0 {
        Pair.pair count rev => Pair.pair count (reverse_u8 rev List.empty),
    }

/// Just the sample bytes.
pub def pcm_bytes (samples : List F64) : List U8 :=
    match sample_bytes samples {
        Pair.pair _ bytes => bytes,
    }

/// The peak absolute sample, for the clipping warning.
#[terminating]
def peak_of (samples : List F64) (best : F64) : F64 :=
    match samples {
        List.empty => best,
        List.cons v rest =>
            let a : F64 := F64.abs v in
            let next_best : F64 := if best < a then a else best in
            peak_of rest next_best,
    }

pub def peak (samples : List F64) : F64 := peak_of samples 0.0

/// A WAV file's bytes: the header, then the samples.
///
/// The sample count is taken while walking, not with a separate `List.length`:
/// a `List` is affine, so counting and then encoding would consume `samples`
/// twice.
pub def wav_bytes (samples : List F64) (sr : I64) : List U8 :=
    match sample_bytes samples {
        Pair.pair count pcm => List.append (wav_header count sr) pcm,
    }

/// Write `bytes` to `path`, truncating it. `Result.err` is a message.
///
/// `IO.write_file_bytes` rather than a `FdStream`: it takes the whole list at
/// once, which is what a WAV is, and leaves no buffer to close. A music track
/// is a few hundred KB and an effect under a hundred, so holding one file in
/// memory is not worth an incremental writer.
pub def write_bytes (path : String) (bytes : List U8) : IO (Result String Unit) :=
    match Path.of path {
        Result.err _ => IO.pure (Result.err (String.concat "bad path: " path)),
        Result.ok p => do {
            let r <- IO.write_file_bytes p bytes;
            match r {
                Result.err e => IO.pure (Result.err (String.concat_list
                    ["cannot write ", path, ": ", e.message])),
                Result.ok _ => IO.pure (Result.ok Unit.unit),
            }
        },
    }

/// `mkdir -p dir`. std::io has no directory creation, so a shell provides it.
pub def make_parents (dir : String) : IO Bool := do {
    let r <- Proc.capture "mkdir" ["-p", dir];
    match r {
        Pair.pair code _ => IO.pure (I64.beq code 0),
    }
}

/// Does the ASCII of `s` appear at `offset` in `bytes`?
#[terminating]
def ascii_at_go (rest : List U8) (want : List U8) : Bool :=
    match want {
        List.empty => true,
        List.cons c more =>
            match rest {
                List.empty => false,
                List.cons got tail =>
                    if Bool.not (U8.beq got c) then false else ascii_at_go tail more,
            },
    }

pub def ascii_at (bytes : List U8) (offset : I64) (s : String) : Bool :=
    ascii_at_go (drop_n bytes offset) (String.to_list s)

/// The two-byte little-endian value at `offset`, read in one pass.
pub def u16_at (bytes : List U8) (offset : I64) : I64 :=
    match drop_n bytes offset {
        List.cons lo rest =>
            match rest {
                List.cons hi _ => I64.add (U8.to_i64 lo) (I64.mul 256 (U8.to_i64 hi)),
                List.empty => U8.to_i64 lo,
            },
        List.empty => 0,
    }

/// The header fields one test needs, read in a single pass over the bytes:
/// a `List U8` is affine, so reading three offsets separately would consume
/// `bytes` three times.
pub struct HeaderProbe {
    riff : Bool,
    wave : Bool,
    data : Bool,
    audio_format : I64,
    channels : I64,
    bits : I64,
    sample_rate : I64,
    byte_rate : I64,
}

instance Copy HeaderProbe {
    def copy (h : HeaderProbe) : Pair HeaderProbe HeaderProbe := Pair.pair h h
}

/// Read the header fields for `sample_count` samples at `sr`.
///
/// Rebuilding the header per field rather than walking one list: `wav_header`
/// is pure and 44 bytes, and a `List` is affine, so one shared list read eight
/// times is exactly what the rule forbids. Rebuilding says what is meant --
/// "the header of a file with N samples at SR" -- and costs nothing.
pub def header_probe (sample_count : I64) (sr : I64) : HeaderProbe :=
    { riff := ascii_at (wav_header sample_count sr) 0 "RIFF",
      wave := ascii_at (wav_header sample_count sr) 8 "WAVE",
      data := ascii_at (wav_header sample_count sr) 36 "data",
      audio_format := u16_at (wav_header sample_count sr) 20,
      channels := u16_at (wav_header sample_count sr) 22,
      bits := u16_at (wav_header sample_count sr) 34,
      sample_rate := u16_at (wav_header sample_count sr) 24,
      byte_rate := u16_at (wav_header sample_count sr) 28 : HeaderProbe }

// ─── Tests ──────────────────────────────────────────────────────────────

#[test]
def test_the_header_is_44_bytes : Bool :=
    (List.length (wav_header 0 44100)) == 44

#[test]
def test_the_header_names_a_pcm_mono_16_bit_file : Bool :=
    let p : HeaderProbe := header_probe 0 44100 in
    p.riff && p.wave && p.data

#[test]
def test_the_format_is_pcm_mono_16_bit : Bool :=
    // fmt chunk: audio format (1 = PCM), channels (1), bits (16).
    let p : HeaderProbe := header_probe 0 44100 in
    (p.audio_format == 1) && (p.channels == 1) && (p.bits == 16)

#[test]
def test_the_sample_rate_is_at_offset_24 : Bool :=
    let p : HeaderProbe := header_probe 0 22050 in
    p.sample_rate == 22050

#[test]
def test_the_byte_rate_is_twice_the_sample_rate : Bool :=
    // 16-bit mono at 22050 Hz: 44100 bytes a second.
    let p : HeaderProbe := header_probe 0 22050 in
    p.byte_rate == 44100

#[test]
def test_the_data_size_is_twice_the_sample_count : Bool :=
    let bytes : List U8 := wav_bytes [0.0, 0.0, 0.0] 44100 in
    (List.length bytes) == 50

#[test]
def test_the_riff_size_is_the_file_minus_the_first_eight_bytes : Bool :=
    // 44-byte header + 6 bytes of data = 50; RIFF's size field is 50 - 8 = 42.
    let bytes : List U8 := wav_bytes [0.0, 0.0, 0.0] 44100 in
    (u16_at bytes 4) == 42

#[test]
def test_a_full_scale_sample_clips_rather_than_wrapping : Bool :=
    (to_i16 2.0) == 32767

#[test]
def test_a_negative_full_scale_sample_clips : Bool :=
    (to_i16 (0.0 - 2.0)) == (0 - 32767)

#[test]
def test_silence_is_zero_bytes : Bool :=
    // Four bytes for two samples, and the first is a zero word.
    (List.length (pcm_bytes [0.0, 0.0])) == 4 && (u16_at (pcm_bytes [0.0, 0.0]) 0) == 0

#[test]
def test_a_negative_sample_is_twos_complement_little_endian : Bool :=
    // -1.0 -> -32767 -> 0x8001 -> little-endian 0x01 0x80 = 32769.
    let b : List U8 := pcm_bytes [0.0 - 1.0] in
    (u16_at b 0) == 32769

#[test]
def test_a_positive_sample_little_endian : Bool :=
    // 0.5 -> 16384 (0x4000) -> little-endian 0x00 0x40 = 16384.
    let b : List U8 := pcm_bytes [0.5] in
    (u16_at b 0) == 16384

#[test]
def test_the_peak_is_the_largest_magnitude : Bool :=
    F64.approx 0.000001 (peak [0.1, 0.0 - 0.7, 0.3]) 0.7

#[test]
def test_a_silent_file_has_a_zero_peak : Bool :=
    F64.approx 0.000001 (peak [0.0, 0.0]) 0.0

#[test]
def test_the_samples_follow_the_44_byte_header : Bool :=
    // Header then data, so the first sample's 16 bits are at 44.
    let bytes : List U8 := wav_bytes [0.5] 44100 in
    (u16_at bytes 44) == 16384
