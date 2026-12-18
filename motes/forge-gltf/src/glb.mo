// forge-gltf: the Binary glTF (`.glb`) container.
//
// A GLB file is a 12-byte header (magic, version, total length) followed by
// chunks: a mandatory JSON chunk first, then an optional BIN chunk. A chunk is
// `[length: u32le][type: u32le][data]`, the data padded so the chunk is a
// multiple of 4 bytes (JSON with spaces `0x20`, BIN with zeros `0x00`). The
// document's first buffer, when it has no `uri`, is the BIN chunk.
//
// Reading and writing are plain byte assembly over the caller's `Buf`: the
// container is length-prefixed, so no parser combinator is needed. (parsec's
// binary `Bytes` cursor was the first implementation, but its `Bytes` type
// collides with `canopy_text::bytes::Bytes` in a whole-program native build
// that links both motes -- see PLAN.md's gap table.) This module owns the
// CONTAINER only -- `gltf.mo` owns the document and buffer resolution, so
// nothing here imports it.
use std::list {}
use std::buf {Buf}
use init::shared {Shared}
use init::clone {Clone}
use init::copy {Copy}
use lib::bytes {u32_bytes}

// ── Constants ────────────────────────────────────────────────────────

/// `"glTF"` as the header's little-endian u32 field.
pub def glb_magic : I64 := 1179937895

/// The only GLB version this reader accepts.
pub def glb_version : I64 := 2

/// `"JSON"` as a chunk-type field.
pub def glb_chunk_json : I64 := 1313821514

/// `"BIN\0"` as a chunk-type field.
pub def glb_chunk_bin : I64 := 5130562

pub def glb_magic_bytes : List U8 := [103u8, 108u8, 84u8, 70u8]

// ── The parsed container ─────────────────────────────────────────────

/// The two chunks a GLB carries: the JSON document text and the binary bucket
/// (when the file has one).
pub struct GlbChunks {
    json : String,
    bin : Option (List U8)
}

pub instance Copy GlbChunks {
    def copy (c : GlbChunks) : Pair GlbChunks GlbChunks := Pair.pair c c
}

pub def glb_json (c : GlbChunks) : String := c.json
pub def glb_bin (c : GlbChunks) : Option (List U8) := c.bin

/// Both parts in one pair, so a caller outside this module reads the value
/// once (a hand-written `Copy` instance does not resolve across modules).
pub def glb_parts (c : GlbChunks) : Pair String (Option (List U8)) :=
    Pair.pair c.json c.bin

def glb_chunks (json : String) (bin : Option (List U8)) : GlbChunks :=
    let c : GlbChunks := { json := json, bin := bin } in c

/// A chunk tail's bookkeeping: where the BIN chunk's data starts, how long it
/// is, and whether one was seen.
struct BinSpan {
    at : I64,
    len : I64,
    has : Bool
}

instance Copy BinSpan {
    def copy (s : BinSpan) : Pair BinSpan BinSpan := Pair.pair s s
}

def bin_span (at : I64) (len : I64) (has : Bool) : BinSpan :=
    let s : BinSpan := { at := at, len := len, has := has } in s

// ── Reading ───────────────────────────────────────────────────────────

/// The little-endian u32 at `at`; callers range-check first. The buffer is
/// read through `Shared.read`: `Buf.get_u8` takes the bare `Buf U8`, and the
/// read continuation hands the payload over as a borrow that all four byte
/// reads share.
def glb_u32 (b : Shared (Buf U8)) (at : I64) : I64 :=
    let r : I64 :=
        Shared.read b (fn buf =>
            let b0 : I64 := U8.to_i64 (Buf.get_u8 buf at) in
            let b1 : I64 := U8.to_i64 (Buf.get_u8 buf (I64.add at 1i64)) in
            let b2 : I64 := U8.to_i64 (Buf.get_u8 buf (I64.add at 2i64)) in
            let b3 : I64 := U8.to_i64 (Buf.get_u8 buf (I64.add at 3i64)) in
            I64.add b0
                (I64.add (I64.mul b1 256i64)
                    (I64.add (I64.mul b2 65536i64) (I64.mul b3 16777216i64)))) in
    r

/// The chunk tail, starting at absolute `pos` (the byte after the JSON chunk).
///
/// Offsets are tracked arithmetically: a 4-byte length plus a 4-byte type
/// precede every chunk. Unknown chunk types are skipped (the spec requires
/// clients to ignore them); a second JSON or BIN chunk is an error.
#[terminating]
def glb_chunks_go (b : Shared (Buf U8)) (pos : I64) (total : I64)
    (has_bin : Bool) (bin_at : I64) (bin_len : I64) : Result String BinSpan :=
    if I64.gt pos (I64.sub total 1i64)
    then Result.ok (bin_span bin_at bin_len has_bin)
    else if I64.gt (I64.add pos 8i64) total
    then Result.err (String.concat "truncated GLB chunk header at byte " (I64.to_string pos))
    else
        let len : I64 := glb_u32 b pos in
        let ty : I64 := glb_u32 b (I64.add pos 4i64) in
        let end : I64 := I64.add (I64.add pos 8i64) len in
        if Bool.not (I64.rem len 4i64 == 0i64)
        then Result.err "each GLB chunk must be 4-byte aligned"
        else if I64.gt end total
        then Result.err "a GLB chunk runs past the file"
        else if ty == glb_chunk_bin
        then
            (if has_bin
             then Result.err "a GLB file may have only one BIN chunk"
             else glb_chunks_go b end total true (I64.add pos 8i64) len)
        else if ty == glb_chunk_json
        then Result.err "a GLB file may have only one JSON chunk"
        else glb_chunks_go b end total has_bin bin_at bin_len

/// `from`..`from+n` of `b` as a list, clamped to the buffer.
#[terminating]
def buf_slice_go (b : Shared (Buf U8)) (i : I64) (to : I64) (acc : List U8) : List U8 :=
    if I64.gt i (I64.sub to 1i64)
    then List.reverse acc
    else buf_slice_go b (I64.add i 1i64) to (List.cons (Shared.read b (fn buf => Buf.get_u8 buf i)) acc)

pub def buf_slice (b : Shared (Buf U8)) (from : I64) (n : I64) : List U8 :=
    let end : I64 := I64.add from n in
    let blen : I64 := Shared.read b (fn buf => Buf.length buf) in
    let limit : I64 := if I64.gt end blen then blen else end in
    buf_slice_go b from limit List.empty

/// The sliced BIN bytes as the chunk's bucket.
def glb_chunks_of (json : String) (span : BinSpan) (b : Shared (Buf U8)) : GlbChunks :=
    if span.has
    then glb_chunks json (Option.some (buf_slice b span.at span.len))
    else glb_chunks json Option.none

/// Parse and validate a GLB container. The document is `gltf.mo`'s job; this
/// answers the JSON text and the raw BIN bytes. The BIN chunk is sliced from
/// the `Buf` by offset, never decoded through `String` (lossy for invalid
/// UTF-8).
pub def glb_read (b : Shared (Buf U8)) : Result String GlbChunks :=
    let total : I64 := Shared.read b (fn buf => Buf.length buf) in
    if I64.lt total 20i64
    then Result.err "not a GLB file: too short for a header and JSON chunk"
    else if Bool.not (glb_magic_of_buf b)
    then Result.err "not a GLB file (bad magic)"
    else
        let version : I64 := glb_u32 b 4i64 in
        if Bool.not (version == glb_version)
        then Result.err "GLB version 2 required"
        else
            let length : I64 := glb_u32 b 8i64 in
            if Bool.not (length == total)
            then Result.err "the GLB header length does not match the file size"
            else
                let json_len : I64 := glb_u32 b 12i64 in
                let json_type : I64 := glb_u32 b 16i64 in
                if Bool.not (json_type == glb_chunk_json)
                then Result.err "the first GLB chunk must be JSON"
                else if Bool.not (I64.rem json_len 4i64 == 0i64)
                then Result.err "the GLB JSON chunk must be 4-byte aligned"
                else if I64.gt json_len (I64.sub total 20i64)
                then Result.err "the GLB JSON chunk runs past the file"
                else
                    let json : String := String.from_list (buf_slice b 20i64 json_len) in
                    match (glb_chunks_go b (I64.add 20i64 json_len) total false 0i64 0i64) {
                        Result.err e => Result.err e,
                        Result.ok span => Result.ok (glb_chunks_of json span b),
                    }

/// Whether `b` starts with the GLB magic (the byte path's format dispatch).
pub def glb_magic_of_buf (b : Shared (Buf U8)) : Bool :=
    let r : Bool :=
        Shared.read b (fn buf =>
            if I64.lt (Buf.length buf) 4i64
            then false
            else
                U8.beq (Buf.get_u8 buf 0i64) 103u8
                    && U8.beq (Buf.get_u8 buf 1i64) 108u8
                    && U8.beq (Buf.get_u8 buf 2i64) 84u8
                    && U8.beq (Buf.get_u8 buf 3i64) 70u8) in
    r

/// The whole buffer as a String: the JSON-text fallback when the file is a
/// `.gltf`, not a `.glb`.
pub def glb_buf_text (b : Shared (Buf U8)) : String :=
    let n : I64 := Shared.read b (fn buf => Buf.length buf) in
    String.from_list (buf_slice b 0i64 n)

// ── Writing ───────────────────────────────────────────────────────────

/// `n` copies of `byte`, for padding.
#[terminating]
def pad_n (n : I64) (byte : U8) (acc : List U8) : List U8 :=
    if I64.lt n 1i64 then acc else pad_n (I64.sub n 1i64) byte (List.cons byte acc)

/// The trailing bytes that take an `n`-byte chunk to a multiple of 4.
def padding (n : I64) (byte : U8) : List U8 :=
    let r : I64 := I64.rem n 4i64 in
    if r == 0i64 then List.empty else pad_n (I64.sub 4i64 r) byte List.empty

/// `xs` followed by its chunk padding. The list is read twice (once for the
/// append, once for its length), so it travels as a `Shared` handle and both
/// reads go through `Shared.read` -- `List.append` rebuilds the first
/// argument's spine, so the result shares nothing with the cell's payload.
def padded (xs : List U8) (byte : U8) : List U8 :=
    let sx : Shared (List U8) := Shared.of xs in
    let r : List U8 :=
        Shared.read sx (fn ys => List.append ys (padding (List.length ys) byte)) in
    r

/// The padded length a chunk's `n` unpadded bytes occupy.
def pad_len (n : I64) : I64 :=
    let r : I64 := I64.rem n 4i64 in
    if r == 0i64 then n else I64.add n (I64.sub 4i64 r)

def glb_without_bin (json_bytes : List U8) (json_len : I64) : List U8 :=
    let total : I64 := I64.add 20i64 json_len in
    List.append
        (u32_bytes [glb_magic, glb_version, total, json_len, glb_chunk_json])
        json_bytes

def glb_with_bin (json_bytes : List U8) (json_len : I64) (b0 : List U8) : List U8 :=
    let bb0 : List U8 := padded b0 0u8 in
    // `bb0` is named twice (its length and the append tail), and a `List` has
    // no `Copy`, so `Clone.clone` buys the two owners the way the old
    // `Clone.clone` of the `Shared` handle did.
    match (Clone.clone bb0) {
        Pair.pair bb_len bb_out =>
            let bin_len : I64 := List.length bb_len in
            let total : I64 := I64.add (I64.add 20i64 json_len) (I64.add 8i64 bin_len) in
            List.append
                (u32_bytes [glb_magic, glb_version, total, json_len, glb_chunk_json])
                (List.append json_bytes
                    (List.append (u32_bytes [bin_len, glb_chunk_bin]) bb_out))
    }

/// Wrap `json` and an optional binary bucket into a GLB file.
///
/// The JSON chunk is padded with spaces and the BIN chunk with zeros; the
/// header's length covers the whole file, and each chunk's length covers its
/// padding. An absent bucket omits the BIN chunk entirely.
pub def glb_write (text : String) (bucket : Option (List U8)) : List U8 :=
    (match bucket {
        Option.none =>
            let jb : List U8 := padded (String.to_list text) 32u8 in
            let jl : I64 := pad_len (String.length text) in
            glb_without_bin jb jl,
        Option.some b0 =>
            let jb : List U8 := padded (String.to_list text) 32u8 in
            let jl : I64 := pad_len (String.length text) in
            glb_with_bin jb jl b0,
    })
