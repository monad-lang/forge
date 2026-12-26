// A minimal PNG encoder: RGBA8, filter 0 rows, one stored deflate block and a
// zlib wrapper. No compression library is needed, and the output is
// deterministic, which is what `render-textures --check` compares.
//
// PNG is the format because every browser's `Image` decodes it and Forge's
// texture path already loads images by URL.

use init::shared {Shared}
use init::clone {Clone}
use forge_scripts::audio::wav {le16}

/// `n`'s byte at `shift` bits up, masked into 0..255. The mask is
/// load-bearing: a bare `(n : U8)` ascription does not truncate in this
/// toolchain (AGENTS.md).
def byte_at (n : I64) (shift : I64) : U8 :=
    (I64.and (I64.shr n shift) 255 : U8)

/// Four big-endian bytes.
def be32 (n : I64) : List U8 :=
    [byte_at n 24, byte_at n 16, byte_at n 8, byte_at n 0]

/// Two big-endian bytes.
def be16 (n : I64) : List U8 := [byte_at n 8, byte_at n 0]

#[partial]
def crc_bits (c : I64) (n : I64) : I64 :=
    if n <= 0 then c
    else
        let next : I64 :=
            if I64.and c 1 == 1
            then I64.xor (I64.shr c 1) 3988292384
            else I64.shr c 1 in
        crc_bits next (n - 1)

def crc_byte (c : I64) (b : U8) : I64 :=
    crc_bits (I64.xor c (U8.to_i64 b)) 8

#[terminating bytes]
def crc_go (c : I64) (bytes : List U8) : I64 :=
    match (bytes) {
        List.empty => c,
        List.cons b rest => crc_go (crc_byte c b) rest
    }

/// The CRC-32 of `bytes` (the PNG chunk checksum).
pub def crc32 (bytes : List U8) : I64 :=
    I64.xor (crc_go 4294967295 bytes) 4294967295

#[terminating bytes]
def adler_go (a : I64) (b : I64) (bytes : List U8) : Pair I64 I64 :=
    match (bytes) {
        List.empty => Pair.pair a b,
        List.cons x rest =>
            let a1 : I64 := I64.rem (I64.add a (U8.to_i64 x)) 65521 in
            let b1 : I64 := I64.rem (I64.add b a1) 65521 in
            adler_go a1 b1 rest
    }

/// The Adler-32 of `bytes` (the zlib trailer).
pub def adler32 (bytes : List U8) : I64 :=
    match adler_go 1 0 bytes {
        Pair.pair a b => I64.add (I64.shl b 16) a
    }

/// `data` as one stored deflate block, wrapped in a zlib stream.
///
/// `data` is read three times (length, Adler-32, the block body), so it moves
/// into one `Shared` handle -- `Shared` is `Copy`, and each read goes through
/// `Shared.read`, which hands the payload to a continuation without giving an
/// owner out.
pub def zlib_stored (data : List U8) : List U8 :=
    let sh : Shared (List U8) := Shared.of data in
    let len : I64 := Shared.read sh (fn ys => List.length ys) in
    let nlen : I64 := I64.xor len 65535 in
    let adler : I64 := Shared.read sh (fn ys => adler32 ys) in
    let body1 : List U8 := Shared.read sh (fn ys => List.append ys (be32 adler)) in
    let body2 : List U8 := List.append (le16 nlen) body1 in
    let body3 : List U8 := List.append (le16 len) body2 in
    List.append [(120 : U8), (1 : U8), (1 : U8)] body3

/// One PNG chunk: length, type, data, CRC over type+data.
def chunk (kind : String) (data : List U8) : List U8 :=
    match (Clone.clone data) {
        Pair.pair data_len data_body =>
            let dlen : I64 := List.length data_len in
            let body : List U8 := List.append (String.to_list kind) data_body in
            let shb : Shared (List U8) := Shared.of body in
            let bcrc : I64 := Shared.read shb (fn ys => crc32 ys) in
            let body2 : List U8 := Shared.read shb (fn ys => List.append ys (be32 bcrc)) in
            List.append (be32 dlen) body2,
    }

def png_signature : List U8 := [137, 80, 78, 71, 13, 10, 26, 10]

/// Take at most `n` bytes, returning `(taken, rest)`.
#[terminating xs]
def take_go (n : I64) (xs : List U8) (acc : List U8) : Pair (List U8) (List U8) :=
    if n <= 0 then Pair.pair (List.reverse acc) xs
    else
        match (xs) {
            List.empty => Pair.pair (List.reverse acc) [],
            List.cons x rest => take_go (n - 1) rest (List.cons x acc)
        }

/// Filter-0 scanlines: a zero byte, then `width` RGBA pixels per row.
#[partial]
def rows_go (width : I64) (height : I64) (pixels : List U8) (acc : List U8) : List U8 :=
    if height <= 0 then acc
    else
        match (take_go (width * 4) pixels []) {
            Pair.pair row rest =>
                rows_go width (height - 1) rest (List.append acc (List.cons (0 : U8) row))
        }

/// A `width` x `height` RGBA8 PNG from `pixels` (row-major, top to bottom).
pub def png_rgba (width : I64) (height : I64) (pixels : List U8) : List U8 :=
    let ihdr : List U8 :=
        List.append (be32 width)
            (List.append (be32 height) [(8 : U8), (6 : U8), (0 : U8), (0 : U8), (0 : U8)]) in
    let raw : List U8 := rows_go width height pixels [] in
    List.append png_signature
        (List.append (chunk "IHDR" ihdr)
            (List.append (chunk "IDAT" (zlib_stored raw)) (chunk "IEND" [])))

// ─── Tests ──────────────────────────────────────────────────────────────

def byte_at_index (i : I64) (xs : Shared (List U8)) : I64 :=
    match (Shared.read xs (fn ys => List.get i ys)) {
        Option.some b => U8.to_i64 b,
        Option.none => 0 - 1,
    }

#[test]
def test_png_starts_with_the_signature : Bool :=
    let p : Shared (List U8) := Shared.of (png_rgba 1 1 [(255 : U8), (0 : U8), (0 : U8), (255 : U8)]) in
    byte_at_index 0 p == 137 && byte_at_index 1 p == 80
        && byte_at_index 2 p == 78 && byte_at_index 3 p == 71

/// The IDAT payload's stored-deflate row starts after: signature (8) + IHDR
/// chunk (25) + IDAT length/type (8) + zlib header (2) + block header/len/nlen
/// (5) = 48. A 1×1 pixel then lands at 48 (filter), 49..52 (r,g,b,a).
#[test]
def test_png_pixel_channel_order_is_rgba : Bool :=
    let p : Shared (List U8) :=
        Shared.of (png_rgba 1 1 [(10 : U8), (20 : U8), (30 : U8), (255 : U8)]) in
    byte_at_index 48 p == 0
        && byte_at_index 49 p == 10
        && byte_at_index 50 p == 20
        && byte_at_index 51 p == 30
        && byte_at_index 52 p == 255

#[test]
def test_png_ihdr_chunk_length_is_thirteen : Bool :=
    let p : Shared (List U8) := Shared.of (png_rgba 1 1 List.empty) in
    byte_at_index 8 p == 0 && byte_at_index 9 p == 0
        && byte_at_index 10 p == 0 && byte_at_index 11 p == 13

#[test]
def test_png_ihdr_holds_the_size_and_rgba : Bool :=
    let p : Shared (List U8) := Shared.of (png_rgba 2 3 List.empty) in
    byte_at_index 16 p == 0 && byte_at_index 19 p == 2
        && byte_at_index 20 p == 0 && byte_at_index 23 p == 3
        && byte_at_index 24 p == 8 && byte_at_index 25 p == 6

#[test]
def test_png_ends_with_the_iend_crc : Bool :=
    let p : Shared (List U8) := Shared.of (png_rgba 1 1 List.empty) in
    let n : I64 := Shared.read p (fn ys => List.length ys) in
    byte_at_index (n - 4) p == 174
        && byte_at_index (n - 3) p == 66
        && byte_at_index (n - 2) p == 96
        && byte_at_index (n - 1) p == 130

#[test]
def test_crc32_of_empty_is_zero : Bool := crc32 [] == 0

#[test]
def test_crc32_matches_the_known_iend_value : Bool :=
    crc32 (String.to_list "IEND") == 2923585666
