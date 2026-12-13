// forge-gltf: binary buffers. glTF stores vertex data as little-endian
// IEEE-754 binary32 floats and unsigned integers, embedded in the JSON as a
// base64 `data:` URI in a `.gltf`, or as the raw BIN chunk in a `.glb`.
//
// Monad has no bit cast between `F64` and an integer (only `F32.to_f64`),
// so binary32 is encoded and decoded here arithmetically: find the binary
// exponent by scaling, round the 23-bit mantissa to nearest (ties to even),
// handle subnormals, signed zero and overflow. The tests pin exact bit
// patterns.

use std::derive {}
use init::copy {Copy}
use std::base64 {B64.encode_std}

def u8_of (n : I64) : U8 := U32.to_u8 (I64.to_u32 n)

def two_23 : F64 := 8388608.0

/// 2^e for an integer `e` (exact: repeated doubling or halving).
#[terminating]
pub def pow2 (e : I64) : F64 :=
    if e == 0 then 1.0
    else if e > 0 then (if e >= 16 then 65536.0 * pow2 (e - 16) else 2.0 * pow2 (e - 1))
    else (if e <= 0 - 16 then pow2 (e + 16) / 65536.0 else pow2 (e + 1) / 2.0)

/// `(a, e)` with `a = x / 2^e` in [1, 2), for a positive finite `x`.
#[terminating]
def normalize (x : F64) (e : I64) : Pair F64 I64 :=
    if x >= 65536.0 then normalize (x / 65536.0) (e + 16)
    else if x >= 2.0 then normalize (x / 2.0) (e + 1)
    else if x < 1.0 / 65536.0 then normalize (x * 65536.0) (e - 16)
    else if x < 1.0 then normalize (x * 2.0) (e - 1)
    else Pair.pair x e

/// Round to nearest integer, ties to even (`x` >= 0).
def round_even (x : F64) : I64 :=
    let f : I64 := F64.to_i64 x in
    let frac : F64 := x - I64.to_f64 f in
    if frac > 0.5 then f + 1
    else if frac < 0.5 then f
    else if I64.rem f 2 == 0 then f else f + 1

/// The binary32 bit pattern nearest `x` (NaN: the quiet NaN 0x7fc00000).
pub def f32_bits (x : F64) : I64 :=
    if Bool.not (x == x) then 2143289344
    else
        let neg : Bool := x < 0.0 || (x == 0.0 && 1.0 / x < 0.0) in
        let sign : I64 := if neg then 2147483648 else 0 in
        let a : F64 := if x < 0.0 then 0.0 - x else x in
        if a == 0.0 then sign
        else if Bool.not (a - a == 0.0) then sign + 2139095040
        else sign + magnitude_bits a

def magnitude_bits (a : F64) : I64 :=
    match normalize a 0 {
        Pair.pair m e0 =>
            let e : I64 := e0 in
            if e < 0 - 126 then
                // Subnormal: units of 2^-149.
                // A result of 2^23 is exactly the smallest normal's pattern.
                round_even (a * pow2 149)
            else
                let q : I64 := round_even ((m - 1.0) * two_23) in
                let mant : I64 := if q == 8388608 then 0 else q in
                let ex : I64 := if q == 8388608 then e + 1 else e in
                if ex > 127 then 2139095040
                else (ex + 127) * 8388608 + mant
    }

/// The value of a binary32 bit pattern.
pub def f32_of_bits (bits : I64) : F64 :=
    let neg : Bool := bits >= 2147483648 in
    let b : I64 := if neg then bits - 2147483648 else bits in
    let ex : I64 := I64.div b 8388608 in
    let mant : I64 := I64.rem b 8388608 in
    let v : F64 :=
        if ex == 0 then I64.to_f64 mant * pow2 (0 - 149)
        else if ex == 255 then (if mant == 0 then 1.0 / 0.0 else 0.0 / 0.0)
        else (1.0 + I64.to_f64 mant / two_23) * pow2 (ex - 127) in
    if neg then 0.0 - v else v

/// `x` rounded to binary32 precision (what survives a glTF round trip).
pub def f32_round (x : F64) : F64 := f32_of_bits (f32_bits x)

// ── Little-endian bytes ─────────────────────────────────────────────

/// `n` (0 <= n < 2^32) as four little-endian bytes, prepended in REVERSE
/// order to `acc` (writers build their buffers backwards and flip once).
pub def u32_le_rev (n : I64) (acc : List U8) : List U8 :=
    List.cons (u8_of (I64.rem (I64.div n 16777216) 256))
        (List.cons (u8_of (I64.rem (I64.div n 65536) 256))
            (List.cons (u8_of (I64.rem (I64.div n 256) 256))
                (List.cons (u8_of (I64.rem n 256)) acc)))

/// Floats as binary32 little-endian bytes, in order.
pub def f32_bytes (xs : List F64) : List U8 := List.reverse (f32s_rev xs List.empty)

#[terminating]
def f32s_rev (xs : List F64) (acc : List U8) : List U8 :=
    match xs {
        List.empty => acc,
        List.cons x rest => f32s_rev rest (u32_le_rev (f32_bits x) acc)
    }

/// Unsigned 32-bit integers as little-endian bytes, in order.
pub def u32_bytes (xs : List I64) : List U8 := List.reverse (u32s_rev xs List.empty)

#[terminating]
def u32s_rev (xs : List I64) (acc : List U8) : List U8 :=
    match xs {
        List.empty => acc,
        List.cons x rest => u32s_rev rest (u32_le_rev x acc)
    }

/// What a reader got: the values and the bytes left after them.
pub struct Took {
    values : List F64,
    rest : List U8
}

pub instance Copy Took {
    def copy (t : Took) : Pair Took Took := Pair.pair t t
}

/// Element-wise equality of two float lists (tests and callers that
/// compare decoded data).
#[terminating]
pub def same_f64s (a : List F64) (b : List F64) : Bool :=
    match a {
        List.empty => (match b { List.empty => true, List.cons _ _ => false }),
        List.cons x xs =>
            match b {
                List.empty => false,
                List.cons y ys => x == y && same_f64s xs ys
            }
    }

#[terminating]
def take_go (bs : List U8) (n : I64) (size : I64) (kind : I64) (acc : List F64) : Took :=
    if n <= 0 then { values := List.reverse acc, rest := bs : Took }
    else
        match read_le bs size 0 1 {
            Option.none => { values := List.reverse acc, rest := List.empty : Took },
            Option.some p =>
                match p {
                    Pair.pair v rest =>
                        let x : F64 := if kind == 0 then f32_of_bits v else I64.to_f64 v in
                        take_go rest (n - 1) size kind (List.cons x acc)
                }
        }

/// Four little-endian bytes as a u32, in one match: the general byte loop
/// below allocates an `Option`/`Pair` PER BYTE, and a 326 KB model BIN
/// decoded into 49k floats and 32k indices allocated gigabytes inside one
/// web tick (before the collector could run).
def read_u32 (bs : List U8) : Option (Pair I64 (List U8)) :=
    match bs {
        List.empty => Option.none,
        List.cons a r1 =>
            match r1 {
                List.empty => Option.none,
                List.cons b r2 =>
                    match r2 {
                        List.empty => Option.none,
                        List.cons c r3 =>
                            match r3 {
                                List.empty => Option.none,
                                List.cons d rest =>
                                    Option.some (Pair.pair
                                        (I64.add (U8.to_i64 a)
                                            (I64.add (I64.mul (U8.to_i64 b) 256)
                                                (I64.add (I64.mul (U8.to_i64 c) 65536)
                                                    (I64.mul (U8.to_i64 d) 16777216)))) rest)
                            }
                    }
            }
    }

def read_u16 (bs : List U8) : Option (Pair I64 (List U8)) :=
    match bs {
        List.empty => Option.none,
        List.cons a r1 =>
            match r1 {
                List.empty => Option.none,
                List.cons b rest =>
                    Option.some (Pair.pair
                        (I64.add (U8.to_i64 a) (I64.mul (U8.to_i64 b) 256)) rest)
            }
    }

def read_u8 (bs : List U8) : Option (Pair I64 (List U8)) :=
    match bs {
        List.empty => Option.none,
        List.cons a rest => Option.some (Pair.pair (U8.to_i64 a) rest)
    }

/// One little-endian unsigned integer of `size` bytes.
#[terminating]
def read_le (bs : List U8) (size : I64) (acc : I64) (scale : I64) : Option (Pair I64 (List U8)) :=
    if size == 4 then read_u32 bs
    else if size == 2 then read_u16 bs
    else if size == 1 then read_u8 bs
    else if size == 0 then Option.some (Pair.pair acc bs)
    else
        match bs {
            List.empty => Option.none,
            List.cons b rest => read_le rest (size - 1) (acc + U8.to_i64 b * scale) (scale * 256)
        }

/// `n` binary32 floats from the front of `bs`.
pub def take_f32 (bs : List U8) (n : I64) : Took := take_go bs n 4 0 List.empty

/// `n` unsigned integers of `size` bytes (1, 2 or 4) from the front of `bs`.
pub def take_uint (bs : List U8) (n : I64) (size : I64) : Took := take_go bs n size 1 List.empty

/// Drop the first `n` bytes.
#[terminating]
pub def drop_bytes (bs : List U8) (n : I64) : List U8 :=
    if n <= 0 then bs
    else
        match bs {
            List.empty => List.empty,
            List.cons _ rest => drop_bytes rest (n - 1)
        }

// ── Base64 ──────────────────────────────────────────────────────────
//
// std's `B64` recurses once per 4-character group without a tail call,
// which overflows the wasm stack on a level's buffer (~34 KB of base64).
// These loops each make exactly ONE self call, in tail position, which the
// compiler turns into a jump (`codegen/src/tco.mo`).

def b64_alphabet : String := "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"

def b64_char (n : I64) : String := String.slice b64_alphabet n 1

/// A base64 character's value; -1 for padding or anything else.
def b64_val (c : I64) : I64 :=
    if c >= 65 && c <= 90 then c - 65
    else if c >= 97 && c <= 122 then c - 71
    else if c >= 48 && c <= 57 then c + 4
    else if c == 43 || c == 45 then 62
    else if c == 47 || c == 95 then 63
    else 0 - 1

def byte_or (bs : List U8) : Pair I64 (List U8) :=
    match bs {
        List.empty => Pair.pair (0 - 1) List.empty,
        List.cons b rest => Pair.pair (U8.to_i64 b) rest
    }

/// Three bytes (or fewer at the end) as four characters, prepended in
/// reverse to `acc`.
def enc_group (a : I64) (b : I64) (c : I64) (acc : List String) : List String :=
    let b0 : I64 := if b < 0 then 0 else b in
    let c0 : I64 := if c < 0 then 0 else c in
    let n : I64 := a * 65536 + b0 * 256 + c0 in
    let s1 : String := b64_char (I64.div n 262144) in
    let s2 : String := b64_char (I64.rem (I64.div n 4096) 64) in
    let s3 : String := if b < 0 then "=" else b64_char (I64.rem (I64.div n 64) 64) in
    let s4 : String := if c < 0 then "=" else b64_char (I64.rem n 64) in
    List.cons s4 (List.cons s3 (List.cons s2 (List.cons s1 acc)))

#[terminating]
def enc_go (bs : List U8) (acc : List String) : List String :=
    let p1 : Pair I64 (List U8) := byte_or bs in
    match p1 {
        Pair.pair a0 r1 =>
            let a : I64 := a0 in
            let p2 : Pair I64 (List U8) := byte_or r1 in
            match p2 {
                Pair.pair b0 r2 =>
                    let b : I64 := b0 in
                    let p3 : Pair I64 (List U8) := byte_or r2 in
                    match p3 {
                        Pair.pair c0 r3 =>
                            let c : I64 := c0 in
                            let done : Bool := a < 0 in
                            let acc2 : List String := if done then acc else enc_group a b c acc in
                            let more : List U8 := if done || b < 0 || c < 0 then List.empty else r3 in
                            if done then acc2 else enc_go more acc2
                    }
            }
    }

/// Standard base64 (with padding).
pub def b64_encode (bs : List U8) : String := String.concat_list (List.reverse (enc_go bs List.empty))

/// Four characters from `i` as up to three bytes, prepended in reverse.
def dec_group (s : String) (i : I64) (acc : List U8) : List U8 :=
    let a : I64 := b64_val (char_at s i) in
    let b : I64 := b64_val (char_at s (i + 1)) in
    let c : I64 := b64_val (char_at s (i + 2)) in
    let d : I64 := b64_val (char_at s (i + 3)) in
    if a < 0 || b < 0 then acc
    else
        let n : I64 := a * 262144 + b * 4096 + (if c < 0 then 0 else c * 64) + (if d < 0 then 0 else d) in
        let acc1 : List U8 := List.cons (u8_of (I64.div n 65536)) acc in
        let acc2 : List U8 := if c < 0 then acc1 else List.cons (u8_of (I64.rem (I64.div n 256) 256)) acc1 in
        if d < 0 then acc2 else List.cons (u8_of (I64.rem n 256)) acc2

def char_at (s : String) (i : I64) : I64 :=
    match String.get s i {
        Option.some b => U8.to_i64 b,
        Option.none => 61
    }

#[terminating]
def dec_go (s : String) (i : I64) (n : I64) (acc : List U8) : List U8 :=
    let next : List U8 := if i >= n then acc else dec_group s i acc in
    if i >= n then next else dec_go s (i + 4) n next

/// Standard (or URL-safe) base64 to bytes; characters past a malformed
/// group are ignored.
pub def b64_decode (s : String) : List U8 := List.reverse (dec_go s 0 (String.length s) List.empty)

// ── Data URIs ───────────────────────────────────────────────────────

pub def octet_prefix : String := "data:application/octet-stream;base64,"

/// Bytes as a glTF buffer URI.
pub def data_uri (bs : List U8) : String := String.concat octet_prefix (b64_encode bs)

/// The bytes of a base64 `data:` URI (any media type), or an error.
pub def data_uri_bytes (uri : String) : Result String (List U8) :=
    if Bool.not (String.starts_with "data:" uri) then Result.err "only embedded (data:) buffers are supported"
    else
        let comma : I64 := index_of_comma uri 0 in
        if comma < 0 then Result.err "malformed data URI"
        else
            Result.ok (b64_decode (String.drop (comma + 1) uri))

#[terminating]
def index_of_comma (s : String) (i : I64) : I64 :=
    match String.get s i {
        Option.none => 0 - 1,
        Option.some b => if U8.to_i64 b == 44 then i else index_of_comma s (i + 1)
    }

// ── Tests ───────────────────────────────────────────────────────────

#[test]
def test_f32_known_patterns : Bool :=
    f32_bits 1.0 == 1065353216 && f32_bits (0.0 - 2.0) == 3221225472 && f32_bits 0.5 == 1056964608
        && f32_bits 0.1 == 1036831949 && f32_bits 0.0 == 0 && f32_bits (0.0 * (0.0 - 1.0)) == 2147483648

#[test]
def test_f32_round_trip_and_rounding : Bool :=
    f32_of_bits (f32_bits 3.25) == 3.25 && f32_of_bits (f32_bits (0.0 - 1234.5)) == (0.0 - 1234.5)
        && f32_round 0.1 > 0.0999999 && f32_round 0.1 < 0.1000001 && Bool.not (f32_round 0.1 == 0.1)

#[test]
def test_f32_subnormal_and_overflow : Bool :=
    f32_bits (pow2 (0 - 149)) == 1 && f32_of_bits 1 == pow2 (0 - 149) && f32_bits (pow2 130) == 2139095040

#[test]
def test_bytes_round_trip : Bool :=
    let t : Took := take_f32 (f32_bytes [1.0, 0.0 - 0.5, 2.75]) 3 in
    let u : Took := take_uint (u32_bytes [0, 1, 70000]) 3 4 in
    same_f64s t.values [1.0, 0.0 - 0.5, 2.75] && same_f64s u.values [0.0, 1.0, 70000.0]

#[test]
def test_data_uri_round_trip : Bool :=
    let bs : List U8 := f32_bytes [1.0, 2.0] in
    match data_uri_bytes (data_uri bs) {
        Result.ok back =>
            let t : Took := take_f32 back 2 in
            same_f64s t.values [1.0, 2.0],
        Result.err _ => false
    }

#[test]
def test_b64_matches_std : Bool :=
    let a : Bool := b64_encode (String.to_list "Mo Venture!") == B64.encode_std (String.to_list "Mo Venture!") in
    let b : Bool := b64_encode (String.to_list "ab") == "YWI=" && b64_encode (String.to_list "a") == "YQ==" in
    let c : Bool := String.from_list (b64_decode "TW8gVmVudHVyZSE=") == "Mo Venture!" in
    a && b && c
