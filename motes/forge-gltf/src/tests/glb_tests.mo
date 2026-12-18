// forge-gltf: the Binary glTF container, its writer and the document bridge.
//
// The parser tests build their `Buf` with the unconditional `Buf.new_u8` /
// `Buf.set_u8` natives (`std/src/buf_tests.mo`'s pattern), so they run without
// the `init/buf`/`std/buf` features the file/fetch callers need.

use std::list {}
use std::buf {Buf}
use init::shared {Shared}
use forge_math {vec3, quat_identity}
use forge_render {MeshData, mesh_cube, mesh_indices, mesh_vertex_count}
use lib::jv {Jv}
use lib::bytes {u32_bytes}
use lib::glb {
    GlbChunks, glb_magic, glb_version, glb_chunk_json, glb_chunk_bin,
    glb_read, glb_write, glb_parts
}
use lib::gltf {
    GltfOut, gltf_empty, Added, gltf_add_mesh, gltf_add_material, gltf_node, gltf_add_node,
    gltf_text, gltf_glb, gltf_read_glb, gltf_read_buf, gltf_to_glb, gltf_mesh
}

// ── A Buf from a byte list (no `buf` feature) ────────────────────────

#[terminating]
def glb_fill_buf (s : Shared (Buf U8)) (xs : List U8) (i : I64) : IO Unit :=
    match xs {
        List.empty => IO.pure unit,
        List.cons x rest => do {
            // `Buf.set_u8` takes the bare `Buf U8`; the `Shared.read`
            // continuation hands the payload over as a borrow for the write.
            let _ <- Shared.read s (fn buf => Buf.set_u8 buf i x);
            glb_fill_buf s rest (I64.add i 1i64)
        }
    }

def glb_buf_of (xs : List U8) : IO (Shared (Buf U8)) := do {
    let sx : Shared (List U8) := Shared.of xs;
    let b <- Buf.new_u8 (Shared.read sx (fn ys => List.length ys));
    let s : Shared (Buf U8) := Shared.of b;
    let _ <- Shared.read sx (fn ys => glb_fill_buf s ys 0i64);
    IO.pure s
}

// ── Fixtures ─────────────────────────────────────────────────────────

/// One cube in one node, with one material, as a builder and its roots.
def glb_cube_out : Pair GltfOut (List I64) :=
    let mat : Added := gltf_add_material gltf_empty "m" 0.5 0.6 0.7 1.0 false 0.5 in
    let mesh : Added := gltf_add_mesh mat.g "cube" (mesh_cube 0.5) mat.index in
    let node : Added := gltf_add_node mesh.g
        (gltf_node "n" mesh.index (vec3 0.0 0.0 0.0) quat_identity (vec3 1.0 1.0 1.0)
            List.empty Jv.jnull) in
    Pair.pair node.g [node.index]

/// `md` has the cube's vertex count and indices.
def glb_mesh_matches (md : MeshData) : Bool :=
    let smd : Shared MeshData := Shared.of md in
    let swant : Shared MeshData := Shared.of (mesh_cube 0.5) in
    let same : Bool :=
        Shared.read smd (fn m =>
            Shared.read swant (fn w =>
                mesh_vertex_count m == mesh_vertex_count w
                    && mesh_indices m == mesh_indices w)) in
    same

/// Read GLB bytes and compare the first mesh with the cube.
def glb_read_mesh (bs : List U8) : IO Bool := do {
    let b <- glb_buf_of bs;
    let ok : Bool :=
        match (gltf_read_glb b) {
            Result.err _ => false,
            Result.ok g =>
                match (gltf_mesh g 0i64) {
                    Result.err _ => false,
                    Result.ok p =>
                        match p {
                            Pair.pair md _ => glb_mesh_matches md
                        }
                }
        };
    IO.pure ok
}

/// A raw GLB header with the caller's fields, for malformed fixtures.
def glb_header (magic : I64) (version : I64) (total : I64) (json_len : I64)
    (json_type : I64) : List U8 :=
    u32_bytes [magic, version, total, json_len, json_type]

/// `"{}"` padded to a 4-byte JSON chunk.
def glb_json_body : List U8 := [123u8, 125u8, 32u8, 32u8]

/// A GLB whose fields are the caller's; `body` follows the header.
def glb_raw (magic : I64) (version : I64) (total : I64) (json_len : I64)
    (json_type : I64) (body : List U8) : List U8 :=
    List.append (glb_header magic version total json_len json_type) body

/// Whether `glb_read` rejects `bs`.
def glb_rejects (bs : List U8) : IO Bool := do {
    let b <- glb_buf_of bs;
    IO.pure (match (glb_read b) { Result.err _ => true, Result.ok _ => false })
}

/// Whether an optional byte list is exactly `want`.
def glb_opt_bytes_is (got : Option (List U8)) (want : List U8) : Bool :=
    match got {
        Option.none => false,
        Option.some xs => xs == want
    }

/// The parsed container's binary bucket is exactly `want`.
def glb_bin_is (c : GlbChunks) (want : List U8) : Bool :=
    match (glb_parts c) {
        Pair.pair _ bin => glb_opt_bytes_is bin want
    }

// ── Tests ────────────────────────────────────────────────────────────

#[test]
def test_glb_header_golden : Bool :=
    let no_bin : Option (List U8) := Option.none in
    glb_write "{}" no_bin
        == [103u8, 108u8, 84u8, 70u8, 2u8, 0u8, 0u8, 0u8,
            24u8, 0u8, 0u8, 0u8, 4u8, 0u8, 0u8, 0u8,
            74u8, 83u8, 79u8, 78u8, 123u8, 125u8, 32u8, 32u8]

#[test]
def test_glb_json_and_bin_round_trip : IO Bool := do {
    let json : String :=
        "{\"asset\":{\"version\":\"2.0\"},\"buffers\":[{\"byteLength\":4}]}";
    let bytes : List U8 := glb_write json (Option.some [1u8, 2u8, 3u8, 4u8]);
    let b <- glb_buf_of bytes;
    let ok : Bool :=
        match (glb_read b) {
            Result.err _ => false,
            Result.ok c =>
                match (glb_parts c) {
                    Pair.pair got_json got_bin =>
                        String.trim got_json == json
                            && glb_opt_bytes_is got_bin [1u8, 2u8, 3u8, 4u8]
                }
        };
    IO.pure ok
}

#[test]
def test_glb_mesh_round_trip : IO Bool := do {
    let bytes : List U8 :=
        match (glb_cube_out) {
            Pair.pair g roots => gltf_glb g roots Jv.jnull
        };
    glb_read_mesh bytes
}

#[test]
def test_gltf_text_to_glb_round_trip : IO Bool := do {
    let text : String :=
        match (glb_cube_out) {
            Pair.pair g roots => gltf_text g roots Jv.jnull
        };
    match (gltf_to_glb text) {
        Result.err _ => IO.pure false,
        Result.ok bytes => glb_read_mesh bytes
    }
}

#[test]
def test_gltf_text_reads_from_bytes : IO Bool := do {
    let text : String :=
        match (glb_cube_out) {
            Pair.pair g roots => gltf_text g roots Jv.jnull
        };
    let b <- glb_buf_of (String.to_list text);
    let ok : Bool :=
        match (gltf_read_buf b) {
            Result.err _ => false,
            Result.ok g =>
                match (gltf_mesh g 0i64) {
                    Result.err _ => false,
                    Result.ok p =>
                        match p {
                            Pair.pair md _ => glb_mesh_matches md
                        }
                }
        };
    IO.pure ok
}

#[test]
def test_glb_empty_scene_has_no_bin : IO Bool := do {
    let bytes : List U8 := gltf_glb gltf_empty List.empty Jv.jnull;
    let b <- glb_buf_of bytes;
    let ok : Bool :=
        match (glb_read b) {
            Result.err _ => false,
            Result.ok c =>
                match (glb_parts c) {
                    Pair.pair _ bin =>
                        match bin {
                            Option.none => true,
                            Option.some _ => false
                        }
                }
        };
    IO.pure ok
}

#[test]
def test_glb_rejects_bad_headers : IO Bool := do {
    let bad_magic <- glb_rejects (glb_raw 0i64 glb_version 24i64 4i64 glb_chunk_json glb_json_body);
    let bad_version <- glb_rejects (glb_raw glb_magic 1i64 24i64 4i64 glb_chunk_json glb_json_body);
    let bad_length <- glb_rejects (glb_raw glb_magic glb_version 25i64 4i64 glb_chunk_json glb_json_body);
    let bad_type <- glb_rejects (glb_raw glb_magic glb_version 24i64 4i64 glb_chunk_bin glb_json_body);
    let bad_align <- glb_rejects (glb_raw glb_magic glb_version 23i64 3i64 glb_chunk_json [123u8, 125u8, 32u8]);
    let truncated <- glb_rejects (glb_raw glb_magic glb_version 24i64 4i64 glb_chunk_json [123u8, 125u8]);
    IO.pure (bad_magic && bad_version && bad_length && bad_type && bad_align && truncated)
}

#[test]
def test_glb_rejects_duplicate_bin : IO Bool := do {
    let total : I64 := 48i64;
    let bytes : List U8 :=
        List.append (glb_header glb_magic glb_version total 4i64 glb_chunk_json)
            (List.append glb_json_body
                (List.append (u32_bytes [4i64, glb_chunk_bin])
                    (List.append [1u8, 2u8, 3u8, 4u8]
                        (List.append (u32_bytes [4i64, glb_chunk_bin])
                            [5u8, 6u8, 7u8, 8u8]))));
    glb_rejects bytes
}

#[test]
def test_glb_skips_unknown_chunk : IO Bool := do {
    let total : I64 := 48i64;
    let bytes : List U8 :=
        List.append (glb_header glb_magic glb_version total 4i64 glb_chunk_json)
            (List.append glb_json_body
                (List.append (u32_bytes [4i64, 4660i64])
                    (List.append [9u8, 9u8, 9u8, 9u8]
                        (List.append (u32_bytes [4i64, glb_chunk_bin])
                            [1u8, 2u8, 3u8, 4u8]))));
    let b <- glb_buf_of bytes;
    let ok : Bool :=
        match (glb_read b) {
            Result.err _ => false,
            Result.ok c => glb_bin_is c [1u8, 2u8, 3u8, 4u8]
        };
    IO.pure ok
}
