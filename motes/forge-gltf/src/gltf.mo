// forge-gltf: writing and reading glTF 2.0 documents.
//
// WRITING is a builder (`GltfOut`): add materials, meshes and nodes and get
// their indices back, then `gltf_text` assembles the document with ONE
// buffer, embedded as a base64 `data:` URI. Meshes are forge's `MeshData`
// (stride 8: position, uv, normal) and become POSITION / TEXCOORD_0 / NORMAL
// float accessors plus 32-bit indices; POSITION carries the `min`/`max` the
// spec requires.
//
// READING (`GltfIn`) parses the document and decodes its embedded buffers:
// `data:` URIs in a `.gltf`, the BIN chunk for a URI-less buffer 0 in a
// `.glb` (`glb.mo`). It understands what forge writes and what common tools
// (Blender, three.js) write for static meshes: float vertex attributes,
// u8/u16/u32 indices or none, TRS or matrix nodes,
// `pbrMetallicRoughness.baseColorFactor`, an external-URI `baseColorTexture`
// with `KHR_texture_transform` scale, and `KHR_materials_unlit`. Skins,
// morph targets, animations, embedded images and external `.bin` buffers are
// not read (an external buffer is an error).

use std::derive {}
use std::buf {Buf}
use init::copy {Copy}
use init::shared {Shared}
use init::clone {Clone}
use forge_math {Vec3, vec3, vec4, Quat, quat, quat_identity, Mat4, mat4, mat4_trs, mat4_identity, mat4_mul, mat4_transform_point}
use forge_render {MeshData, mesh_data, mesh_vertices, mesh_indices, mesh_vertex_count}
use lib::jv {
    Jv, jv_num, jv_int, jv_str, jv_bool, jv_arr, jv_obj, jv_nums, jv_ints, kv, jv_get, jv_items,
    jv_as_num, jv_num_or, jv_int_or, jv_str_or, jv_nums_of, jv_list_of, jv_write, jv_parse,
    jv_put, jv_drop
}
use lib::bytes {f32_bytes, u32_bytes, take_f32, take_uint, Took, drop_bytes, data_uri, data_uri_bytes}
use lib::glb {GlbChunks, glb_read, glb_write, glb_parts, glb_magic_of_buf, glb_buf_text}

// ── Writing ─────────────────────────────────────────────────────────

/// The document under construction. Lists are kept in REVERSE (a cons per
/// add) with their counts, and flipped once in `gltf_text`.
pub struct GltfOut {
    chunks : List (List U8),
    byte_len : I64,
    views : List Jv,
    view_n : I64,
    accessors : List Jv,
    accessor_n : I64,
    meshes : List Jv,
    mesh_n : I64,
    materials : List Jv,
    material_n : I64,
    images : List Jv,
    image_n : I64,
    textures : List Jv,
    texture_n : I64,
    uv_ext : Bool,
    nodes : List Jv,
    node_n : I64
}

pub instance Copy GltfOut {
    def copy (g : GltfOut) : Pair GltfOut GltfOut := Pair.pair g g
}

pub def gltf_empty : GltfOut :=
    { chunks := List.empty, byte_len := 0, views := List.empty, view_n := 0,
      accessors := List.empty, accessor_n := 0, meshes := List.empty, mesh_n := 0,
      materials := List.empty, material_n := 0,
      images := List.empty, image_n := 0, textures := List.empty, texture_n := 0,
      uv_ext := false, nodes := List.empty, node_n := 0 : GltfOut }

/// A builder after an add, and the index of what was added.
pub struct Added {
    g : GltfOut,
    index : I64
}

pub instance Copy Added {
    def copy (a : Added) : Pair Added Added := Pair.pair a a
}

pub def added_gltf (a : Added) : GltfOut := a.g

pub def added_index (a : Added) : I64 := a.index

/// Zero bytes up to the next multiple of 4 (every accessor is 4-aligned).
#[terminating]
def pad_to4 (n : I64) : List U8 := if I64.rem n 4 == 0 then List.empty else List.cons (U32.to_u8 (I64.to_u32 0)) (pad_to4 (n + 1))

/// Append `bs` (already a multiple of 4 long) as a new buffer view.
/// `bs0` is named twice (its length and the chunk list), and a `List` has no
/// `Copy`, so `Clone.clone` buys the two owners -- the same deep copy the old
/// `Clone.clone` of the `Shared` handle paid for.
def add_view (g : GltfOut) (bs0 : List U8) (target : I64) : Added :=
    match (Clone.clone bs0) {
        Pair.pair bs_len bs_chunk =>
            let n : I64 := List.length bs_len in
            let view : Jv := jv_obj [kv "buffer" (jv_int 0), kv "byteOffset" (jv_int g.byte_len),
                                     kv "byteLength" (jv_int n), kv "target" (jv_int target)] in
            { g := { g with chunks := List.cons bs_chunk g.chunks, byte_len := g.byte_len + n,
                            views := List.cons view g.views, view_n := g.view_n + 1 },
              index := g.view_n : Added }
    }

def add_accessor (g : GltfOut) (acc : Jv) : Added :=
    { g := { g with accessors := List.cons acc g.accessors, accessor_n := g.accessor_n + 1 },
      index := g.accessor_n : Added }

/// A float attribute of `width` components (`"VEC3"`, `"VEC2"`).
def add_floats (g : GltfOut) (xs0 : List F64) (width : I64) (bounds : Option (Pair (List F64) (List F64))) : Added :=
    match (Clone.clone xs0) {
        Pair.pair xs_len xs_view =>
            let n : I64 := List.length xs_len in
            let v : Added := add_view g (f32_bytes xs_view) 34962 in
            let base : List (Pair String Jv) :=
                [kv "bufferView" (jv_int v.index), kv "componentType" (jv_int 5126),
                 kv "count" (jv_int (I64.div n width)), kv "type" (jv_str (if width == 3 then "VEC3" else "VEC2"))] in
            let fields : List (Pair String Jv) :=
                match bounds {
                    Option.none => base,
                    Option.some b => match b { Pair.pair lo hi => List.append base [kv "min" (jv_nums lo), kv "max" (jv_nums hi)] }
                } in
            add_accessor v.g (jv_obj fields)
    }

def add_indices (g : GltfOut) (ix0 : List I64) : Added :=
    match (Clone.clone ix0) {
        Pair.pair ix_view ix_count =>
            let v : Added := add_view g (u32_bytes ix_view) 34963 in
            add_accessor v.g
                (jv_obj [kv "bufferView" (jv_int v.index), kv "componentType" (jv_int 5125),
                         kv "count" (jv_int (List.length ix_count)), kv "type" (jv_str "SCALAR")])
    }

/// forge's interleaved vertices split into the three attribute streams.
struct Streams {
    pos : List F64,
    uv : List F64,
    nrm : List F64
}

instance Copy Streams {
    def copy (s : Streams) : Pair Streams Streams := Pair.pair s s
}

def pop (xs : List F64) : Pair F64 (List F64) :=
    match xs {
        List.empty => Pair.pair 0.0 List.empty,
        List.cons x r => Pair.pair x r
    }

/// Element `i` of a short list (0 when missing). The payload is read through
/// `Shared.read`; the continuation hands it over as a borrow.
def at (s : Shared (List F64)) (i : I64) : F64 :=
    let r : F64 :=
        Shared.read s (fn xs => match List.get i xs {
            Option.some v => v,
            Option.none => 0.0
        }) in
    r

#[terminating]
def split_vertices (vs : List F64) (p : List F64) (u : List F64) (n : List F64) : Streams :=
    match vs {
        List.empty => { pos := List.reverse p, uv := List.reverse u, nrm := List.reverse n : Streams },
        List.cons px r1 =>
            match pop r1 { Pair.pair py r2 =>
            match pop r2 { Pair.pair pz r3 =>
            match pop r3 { Pair.pair tu r4 =>
            match pop r4 { Pair.pair tv r5 =>
            match pop r5 { Pair.pair nx r6 =>
            match pop r6 { Pair.pair ny r7 =>
            match pop r7 { Pair.pair nz rest =>
                split_vertices rest (List.cons pz (List.cons py (List.cons px p))) (List.cons tv (List.cons tu u))
                    (List.cons nz (List.cons ny (List.cons nx n))) } } } } } } }
    }

/// Per-axis min and max of a VEC3 stream.
struct Bounds3 {
    lo : Vec3,
    hi : Vec3
}

instance Copy Bounds3 {
    def copy (b : Bounds3) : Pair Bounds3 Bounds3 := Pair.pair b b
}

#[terminating]
def bounds_go (xs : List F64) (b : Bounds3) : Bounds3 :=
    match xs {
        List.empty => b,
        List.cons x0 r1 =>
            match pop r1 { Pair.pair y0 r2 =>
            match pop r2 { Pair.pair z0 rest =>
                let x : F64 := x0 in
                let y : F64 := y0 in
                let z : F64 := z0 in
                bounds_go rest
                    { lo := vec3 (min2 b.lo.x x) (min2 b.lo.y y) (min2 b.lo.z z),
                      hi := vec3 (max2 b.hi.x x) (max2 b.hi.y y) (max2 b.hi.z z) : Bounds3 } } }
    }

def min2 (a : F64) (b : F64) : F64 := if a < b then a else b

def max2 (a : F64) (b : F64) : F64 := if a > b then a else b

def big : F64 := 1000000000000.0

/// Add `m` as a one-primitive mesh drawn with material `material` (-1: none).
pub def gltf_add_mesh (g : GltfOut) (name : String) (m : MeshData) (material : I64) : Added :=
    let st : Streams := split_vertices (mesh_vertices m) List.empty List.empty List.empty in
    let b : Bounds3 := bounds_go st.pos { lo := vec3 big big big, hi := vec3 (0.0 - big) (0.0 - big) (0.0 - big) : Bounds3 } in
    let a_pos : Added := add_floats g st.pos 3 (Option.some (Pair.pair [b.lo.x, b.lo.y, b.lo.z] [b.hi.x, b.hi.y, b.hi.z])) in
    let a_nrm : Added := add_floats a_pos.g st.nrm 3 Option.none in
    let a_uv : Added := add_floats a_nrm.g st.uv 2 Option.none in
    let a_ix : Added := add_indices a_uv.g (mesh_indices m) in
    let attrs : Jv := jv_obj [kv "POSITION" (jv_int a_pos.index), kv "NORMAL" (jv_int a_nrm.index),
                              kv "TEXCOORD_0" (jv_int a_uv.index)] in
    let prim0 : List (Pair String Jv) := [kv "attributes" attrs, kv "indices" (jv_int a_ix.index), kv "mode" (jv_int 4)] in
    let prim : Jv := jv_obj (if material >= 0 then List.append prim0 [kv "material" (jv_int material)] else prim0) in
    let mesh : Jv := jv_obj [kv "name" (jv_str name), kv "primitives" (jv_arr [prim])] in
    let g2 : GltfOut := a_ix.g in
    { g := { g2 with meshes := List.cons mesh g2.meshes, mesh_n := g2.mesh_n + 1 }, index := g2.mesh_n : Added }

/// Add a material: a flat base colour (`KHR_materials_unlit` when `unlit`).
pub def gltf_add_material (g : GltfOut) (name : String) (r : F64) (gr : F64) (b : F64) (a : F64) (unlit : Bool)
    (roughness : F64) : Added :=
    let pbr : Jv := jv_obj [kv "baseColorFactor" (jv_nums [r, gr, b, a]), kv "metallicFactor" (jv_num 0.0),
                            kv "roughnessFactor" (jv_num roughness)] in
    let base : List (Pair String Jv) := [kv "name" (jv_str name), kv "pbrMetallicRoughness" pbr] in
    let mat : Jv := jv_obj (if unlit then List.append base [kv "extensions" (jv_obj [kv "KHR_materials_unlit" (jv_obj List.empty)])] else base) in
    { g := { g with materials := List.cons mat g.materials, material_n := g.material_n + 1 }, index := g.material_n : Added }

/// An image file served beside the document (an external URI; embedded
/// images are not written).
pub def gltf_add_image_uri (g : GltfOut) (uri : String) : Added :=
    let img : Jv := jv_obj [kv "uri" (jv_str uri)] in
    { g := { g with images := List.cons img g.images, image_n := g.image_n + 1 },
      index := g.image_n : Added }

/// A texture referencing image `image` with the default sampler.
pub def gltf_add_texture (g : GltfOut) (image : I64) : Added :=
    let t : Jv := jv_obj [kv "source" (jv_int image)] in
    { g := { g with textures := List.cons t g.textures, texture_n := g.texture_n + 1 },
      index := g.texture_n : Added }

/// A material with a base-colour texture, a tint and a UV scale (the scale is
/// written as `KHR_texture_transform` when it is not 1:1).
pub def gltf_add_material_textured (g : GltfOut) (name : String) (texture : I64)
    (r : F64) (gr : F64) (b : F64) (a : F64) (sx : F64) (sy : F64) : Added :=
    let tex : Jv := jv_obj [kv "index" (jv_int texture), kv "texCoord" (jv_int 0)] in
    let pbr : Jv := jv_obj [kv "baseColorFactor" (jv_nums [r, gr, b, a]),
                            kv "metallicFactor" (jv_num 0.0), kv "roughnessFactor" (jv_num 1.0),
                            kv "baseColorTexture" tex] in
    let base : List (Pair String Jv) := [kv "name" (jv_str name), kv "pbrMetallicRoughness" pbr] in
    let scaled : Bool := Bool.not (sx == 1.0 && sy == 1.0) in
    let transform : Jv := jv_obj [kv "scale" (jv_nums [sx, sy])] in
    let ext : Jv := jv_obj [kv "KHR_texture_transform" transform] in
    let mat : Jv := if scaled then jv_obj (List.append base [kv "extensions" ext]) else jv_obj base in
    { g := { g with materials := List.cons mat g.materials, material_n := g.material_n + 1,
                    uv_ext := (if scaled then true else g.uv_ext) },
      index := g.material_n : Added }

/// A node: name, mesh (-1: none), translation/rotation/scale, children and
/// extras (`Jv.jnull`: none).
pub def gltf_node (name : String) (mesh : I64) (t : Vec3) (r : Quat) (s : Vec3) (children0 : List I64) (extras : Jv) : Jv :=
    match (Clone.clone children0) {
        Pair.pair children_len children_out =>
            let f0 : List (Pair String Jv) :=
                [kv "name" (jv_str name), kv "translation" (jv_nums [t.x, t.y, t.z]),
                 kv "rotation" (jv_nums [r.x, r.y, r.z, r.w]), kv "scale" (jv_nums [s.x, s.y, s.z])] in
            let f1 : List (Pair String Jv) := if mesh >= 0 then List.append f0 [kv "mesh" (jv_int mesh)] else f0 in
            let f2 : List (Pair String Jv) := if List.length children_len > 0 then List.append f1 [kv "children" (jv_ints children_out)] else f1 in
            jv_obj (match extras { Jv.jnull => f2, _ => List.append f2 [kv "extras" extras] })
    }

pub def gltf_add_node (g : GltfOut) (node : Jv) : Added :=
    { g := { g with nodes := List.cons node g.nodes, node_n := g.node_n + 1 }, index := g.node_n : Added }

pub def gltf_node_count (g : GltfOut) : I64 := g.node_n

/// `xs` reversed onto `acc` (one tail call).
#[terminating]
def onto (xs : List U8) (acc : List U8) : List U8 :=
    match xs {
        List.empty => acc,
        List.cons x rest => onto rest (List.cons x acc)
    }

/// The chunks (stored last-first) as one byte list, without `List.append`
/// (which recurses once per byte of its first list).
#[terminating]
def concat_rev_chunks (cs : List (List U8)) (acc : List U8) : List U8 :=
    match cs {
        List.empty => acc,
        List.cons c rest => concat_rev_chunks rest (onto (List.reverse c) acc)
    }

/// The builder's binary data, in order, without any base64 wrapping.
pub def gltf_bin (g : GltfOut) : List U8 :=
    concat_rev_chunks g.chunks List.empty

/// The finished document's JSON, with `buffer` as the single `buffers` member
/// (`none`: no binary data, so the member is omitted).
def gltf_json (g : GltfOut) (roots : List I64) (extras : Jv) (buffer : Option Jv) : String :=
    let scene0 : List (Pair String Jv) := [kv "nodes" (jv_ints roots)] in
    let scene : Jv := jv_obj (match (extras) { Jv.jnull => scene0, _ => List.append scene0 [kv "extras" extras] }) in
    let exts : List Jv :=
        if g.uv_ext
        then [jv_str "KHR_materials_unlit", jv_str "KHR_texture_transform"]
        else [jv_str "KHR_materials_unlit"] in
    let base : List (Pair String Jv) :=
        [ kv "asset" (jv_obj [kv "version" (jv_str "2.0"), kv "generator" (jv_str "forge-gltf")]),
          kv "extensionsUsed" (jv_arr exts),
          kv "scene" (jv_int 0),
          kv "scenes" (jv_arr [scene]),
          kv "nodes" (jv_arr (List.reverse g.nodes)),
          kv "meshes" (jv_arr (List.reverse g.meshes)),
          kv "materials" (jv_arr (List.reverse g.materials)) ] in
    let with_images : List (Pair String Jv) :=
        if g.image_n > 0
        then List.append base [kv "images" (jv_arr (List.reverse g.images))]
        else base in
    let with_textures : List (Pair String Jv) :=
        if g.texture_n > 0
        then List.append with_images [kv "textures" (jv_arr (List.reverse g.textures))]
        else with_images in
    let members0 : List (Pair String Jv) :=
        List.append with_textures
            [ kv "accessors" (jv_arr (List.reverse g.accessors)),
              kv "bufferViews" (jv_arr (List.reverse g.views)) ] in
    let members : List (Pair String Jv) :=
        match (buffer) {
            Option.none => members0,
            Option.some b => List.append members0 [kv "buffers" (jv_arr [b])]
        } in
    jv_write (jv_obj members)

/// The finished document: one scene with `roots`, `extras` on the scene
/// (`Jv.jnull`: none), as compact JSON text with one base64 data-URI buffer.
pub def gltf_text (g : GltfOut) (roots : List I64) (extras : Jv) : String :=
    let sb : Shared (List U8) := Shared.of (gltf_bin g) in
    let n : I64 := Shared.read sb (fn xs => List.length xs) in
    if n == 0i64
    then gltf_json g roots extras Option.none
    else gltf_json g roots extras
        (Option.some (jv_obj
            [kv "byteLength" (jv_int n), kv "uri" (jv_str (Shared.read sb (fn xs => data_uri xs)))]))

/// The finished document as a Binary glTF file: the JSON chunk plus the raw
/// vertex/index data as the BIN chunk (no base64).
pub def gltf_glb (g : GltfOut) (roots : List I64) (extras : Jv) : List U8 :=
    let bin : List U8 := gltf_bin g in
    match (Clone.clone bin) {
        Pair.pair bin_len bin_out =>
            let n : I64 := List.length bin_len in
            if n == 0i64
            then glb_write (gltf_json g roots extras Option.none) Option.none
            else glb_write
                (gltf_json g roots extras (Option.some (jv_obj [kv "byteLength" (jv_int n)])))
                (Option.some bin_out)
    }

// ── Reading ─────────────────────────────────────────────────────────

/// A parsed document and its decoded buffers (in order).
pub struct GltfIn {
    doc : Jv,
    buffers : List (List U8)
}

pub instance Copy GltfIn {
    def copy (g : GltfIn) : Pair GltfIn GltfIn := Pair.pair g g
}

pub def gltf_doc (g : GltfIn) : Jv := g.doc

/// The first `n` bytes of `xs` (clamped).
#[terminating]
def take_n_go (xs : List U8) (n : I64) (acc : List U8) : List U8 :=
    if I64.lt n 1i64
    then List.reverse acc
    else
        match xs {
            List.empty => List.reverse acc,
            List.cons x rest => take_n_go rest (I64.sub n 1i64) (List.cons x acc)
        }

def take_n (xs : List U8) (n : I64) : List U8 :=
    take_n_go xs n List.empty

/// Resolve every buffer to bytes. A buffer with a `uri` is a `data:` URI; a
/// URI-less buffer may only be index 0 and is the GLB BIN chunk. The chunk is
/// then consumed, so the tail (`bin := none`) can only carry URI buffers.
#[terminating]
def decode_buffers (bs : List Jv) (bin : Option (List U8)) (i : I64)
    (acc : List (List U8)) : Result String (List (List U8)) :=
    match bs {
        List.empty =>
            match bin {
                Option.none => Result.ok (List.reverse acc),
                Option.some _ => Result.err "the GLB BIN chunk is not used by buffer 0"
            },
        List.cons b rest =>
            let uri : String := jv_str_or b "uri" "" in
            if Bool.not (String.is_empty uri)
            then
                match data_uri_bytes uri {
                    Result.err e => Result.err e,
                    Result.ok bytes => decode_buffers rest bin (I64.add i 1i64) (List.cons bytes acc)
                }
            else if i == 0i64
            then
                match bin {
                    Option.none => Result.err "buffer 0 has no uri and the file has no GLB BIN chunk",
                    Option.some chunk =>
                        // `chunk` is named on every path below (its length and
                        // then either a `take_n` prefix or the whole list), so
                        // `Clone.clone` buys the two owners up front.
                        match (Clone.clone chunk) {
                            Pair.pair chunk_len chunk_out =>
                                let clen : I64 := List.length chunk_len in
                                let declared : I64 := jv_int_or b "byteLength" (0 - 1) in
                                if declared >= 0i64
                                then if I64.gt declared clen
                                     then Result.err "buffer 0's byteLength runs past the GLB BIN chunk"
                                     else decode_buffers rest Option.none (I64.add i 1i64)
                                         (List.cons (take_n chunk_out declared) acc)
                                else decode_buffers rest Option.none (I64.add i 1i64)
                                    (List.cons chunk_out acc)
                        },
                }
            else Result.err "only buffer 0 may use the GLB BIN chunk"
    }

def gltf_version_ok (doc : Jv) : Bool :=
    let version : String :=
        match jv_get doc "asset" { Option.some a => jv_str_or a "version" "", Option.none => "" } in
    String.starts_with "2." version

/// A parsed JSON document plus its resolved buffers (from `data:` URIs and,
/// when present, the GLB BIN chunk).
def gltf_in_of_doc (doc : Jv) (bin : Option (List U8)) : Result String GltfIn :=
    if Bool.not (gltf_version_ok doc)
    then Result.err "not a glTF 2.0 document"
    else
        match decode_buffers (jv_list_of doc "buffers") bin 0i64 List.empty {
            Result.err e => Result.err e,
            Result.ok bufs => Result.ok { doc := doc, buffers := bufs : GltfIn }
        }

/// Parse a `.gltf` text: version 2.x, embedded buffers.
pub def gltf_read (text : String) : Result String GltfIn :=
    match jv_parse text {
        Result.err e => Result.err (String.concat "not JSON: " e),
        Result.ok doc => gltf_in_of_doc doc Option.none
    }

/// Parse a Binary glTF (`.glb`) file: the container's JSON chunk plus its BIN
/// chunk as buffer 0.
pub def gltf_read_glb (b : Shared (Buf U8)) : Result String GltfIn :=
    match glb_read b {
        Result.err e => Result.err e,
        Result.ok chunks =>
            match (glb_parts chunks) {
                Pair.pair json bin =>
                    match jv_parse json {
                        Result.err e => Result.err (String.concat "not JSON: " e),
                        Result.ok doc => gltf_in_of_doc doc bin
                    }
            }
    }

/// Parse either format from bytes: the GLB magic selects the container, and
/// anything else is read as UTF-8 JSON text.
pub def gltf_read_buf (b : Shared (Buf U8)) : Result String GltfIn :=
    if glb_magic_of_buf b
    then gltf_read_glb b
    else gltf_read (glb_buf_text b)

/// Convert a parsed document to a Binary glTF file.
///
/// Zero buffers make a JSON-only GLB. Exactly one buffer becomes the BIN chunk
/// (its `uri` dropped and `byteLength` kept consistent). More than one is
/// refused: merging them would rewrite every bufferView's buffer/offset.
pub def gltf_doc_to_glb (g : GltfIn) : Result String (List U8) :=
    let first0 : Option Jv := List.get 0i64 (jv_list_of g.doc "buffers") in
    let sfirst : Shared (Option Jv) := Shared.of first0 in
    match (g.buffers) {
        List.empty => Result.ok (glb_write (jv_write g.doc) Option.none),
        List.cons b0 rest =>
            match (rest) {
                List.cons _ _ =>
                    Result.err "only single-buffer documents can be converted to GLB",
                List.empty =>
                    let sb : Shared (List U8) := Shared.of b0 in
                    let len0 : I64 := Shared.read sb (fn xs => List.length xs) in
                    let declared : I64 :=
                        Shared.read sfirst (fn fo => match fo {
                            Option.none => 0i64 - 1i64,
                            Option.some f => jv_int_or f "byteLength" (0i64 - 1i64),
                        }) in
                    let n : I64 := if declared >= 0i64 then declared else len0 in
                    if I64.gt n len0
                    then Result.err "the buffer's byteLength runs past its data"
                    else
                        let bin : List U8 := Shared.read sb (fn xs => take_n xs n) in
                        let buffer : Jv :=
                            Shared.read sfirst (fn fo => match fo {
                                Option.none => jv_obj [kv "byteLength" (jv_int n)],
                                Option.some f => jv_put (jv_drop f "uri") "byteLength" (jv_int n),
                            }) in
                        let doc : Jv := jv_put g.doc "buffers" (jv_arr [buffer]) in
                        Result.ok (glb_write (jv_write doc) (Option.some bin)),
            }
    }

/// Parse `.gltf` JSON text and convert it to GLB bytes.
pub def gltf_to_glb (text : String) : Result String (List U8) :=
    match gltf_read text {
        Result.err e => Result.err e,
        Result.ok g => gltf_doc_to_glb g
    }

def nth (xs : List Jv) (i : I64) : Option Jv := if i < 0 then Option.none else List.get i xs

def comps_of (t : String) : I64 :=
    if t == "SCALAR" then 1 else if t == "VEC2" then 2 else if t == "VEC3" then 3
    else if t == "VEC4" then 4 else if t == "MAT4" then 16 else 0

def size_of (ct : I64) : I64 :=
    if ct == 5126 || ct == 5125 then 4 else if ct == 5123 || ct == 5122 then 2 else if ct == 5121 || ct == 5120 then 1 else 0

/// Accessor `i`'s values, flattened (`count * components`), as `F64`.
/// Floats and unsigned integers; interleaved (strided) views are refused.
pub def gltf_accessor (g : GltfIn) (i : I64) : Result String (List F64) :=
    match nth (jv_list_of g.doc "accessors") i {
        Option.none => Result.err (String.concat "no accessor " (I64.to_string i)),
        Option.some acc => accessor_values g acc
    }

def accessor_values (g : GltfIn) (acc : Jv) : Result String (List F64) :=
    let ct : I64 := jv_int_or acc "componentType" 0 in
    let comps : I64 := comps_of (jv_str_or acc "type" "") in
    let count : I64 := jv_int_or acc "count" 0 in
    let size : I64 := size_of ct in
    if comps == 0 || size == 0 then Result.err "unsupported accessor type"
    else
        match nth (jv_list_of g.doc "bufferViews") (jv_int_or acc "bufferView" (0 - 1)) {
            Option.none => Result.ok (zeros (count * comps)),
            Option.some view0 =>
                let view : Jv := view0 in
                let stride : I64 := jv_int_or view "byteStride" 0 in
                if stride > 0 && Bool.not (stride == size * comps) then Result.err "interleaved buffer views are not supported"
                else
                    match List.get (jv_int_or view "buffer" 0) g.buffers {
                        Option.none => Result.err "missing buffer",
                        Option.some bytes =>
                            let start : I64 := jv_int_or view "byteOffset" 0 + jv_int_or acc "byteOffset" 0 in
                            let rest : List U8 := drop_bytes bytes start in
                            let t : Took := (if ct == 5126 then take_f32 rest (count * comps) else take_uint rest (count * comps) size) in
                            if List.length (took_values t) < count * comps then Result.err "accessor runs past its buffer"
                            else Result.ok (took_values t)
                    }
        }

def took_values (t : Took) : List F64 := t.values

#[terminating]
def zeros (n : I64) : List F64 := if n <= 0 then List.empty else List.cons 0.0 (zeros (n - 1))

#[terminating]
def range_go (i : I64) (n : I64) : List I64 := if i >= n then List.empty else List.cons i (range_go (i + 1) n)

#[terminating]
def to_ints (xs : List F64) : List I64 :=
    match xs {
        List.empty => List.empty,
        List.cons x rest => List.cons (F64.to_i64 x) (to_ints rest)
    }

/// Interleave streams back into forge's layout (pos, uv, normal). Stops at
/// the end of the position stream; a short uv/normal stream reads as 0.
#[terminating]
def interleave (p : List F64) (u : List F64) (n : List F64) (acc : List F64) : List F64 :=
    match p {
        List.empty => List.reverse acc,
        List.cons px pr1 =>
            match pop pr1 { Pair.pair py pr2 =>
            match pop pr2 { Pair.pair pz prest =>
            match pop u { Pair.pair tu ur1 =>
            match pop ur1 { Pair.pair tv urest =>
            match pop n { Pair.pair nx nr1 =>
            match pop nr1 { Pair.pair ny nr2 =>
            match pop nr2 { Pair.pair nz nrest =>
                interleave prest urest nrest
                    (List.cons nz (List.cons ny (List.cons nx (List.cons tv (List.cons tu (List.cons pz (List.cons py (List.cons px acc)))))))) } } } } } } }
    }

/// `n` copies of the up normal (a file without normals still lights).
#[terminating]
def ups (n : I64) : List F64 := if n <= 0 then List.empty else List.cons 0.0 (List.cons 1.0 (List.cons 0.0 (ups (n - 1))))

def attr_or (g : GltfIn) (attrs : Jv) (name : String) (fallback : List F64) : Result String (List F64) :=
    match jv_get attrs name {
        Option.none => Result.ok fallback,
        Option.some ix =>
            match jv_as_num ix {
                Option.none => Result.ok fallback,
                Option.some k => gltf_accessor g (F64.to_i64 k)
            }
    }

/// Mesh `i`'s first triangle primitive as forge `MeshData`, and its material
/// index (-1 when it has none).
pub def gltf_mesh (g : GltfIn) (i : I64) : Result String (Pair MeshData I64) :=
    match nth (jv_list_of g.doc "meshes") i {
        Option.none => Result.err (String.concat "no mesh " (I64.to_string i)),
        Option.some mesh =>
            match List.first (jv_list_of mesh "primitives") {
                Option.none => Result.err "a mesh without primitives",
                Option.some prim0 =>
                    let prim : Jv := prim0 in
                    if Bool.not (jv_int_or prim "mode" 4 == 4) then Result.err "only triangle primitives are supported"
                    else primitive_mesh g prim
            }
    }

def primitive_mesh (g : GltfIn) (prim : Jv) : Result String (Pair MeshData I64) :=
    match jv_get prim "attributes" {
        Option.none => Result.err "a primitive without attributes",
        Option.some attrs0 =>
            let attrs : Jv := attrs0 in
            match attr_or g attrs "POSITION" List.empty {
                Result.err e => Result.err e,
                Result.ok pos0 =>
                    let sp : Shared (List F64) := Shared.of pos0 in
                    let n : I64 := I64.div (Shared.read sp (fn xs => List.length xs)) 3 in
                    if n == 0 then Result.err "a primitive without positions"
                    else
                        match attr_or g attrs "NORMAL" (ups n) {
                            Result.err e => Result.err e,
                            Result.ok nrm =>
                                match attr_or g attrs "TEXCOORD_0" (zeros (2 * n)) {
                                    Result.err e => Result.err e,
                                    Result.ok uv =>
                                        let ix : Result String (List I64) :=
                                            (match jv_get prim "indices" {
                                                Option.none => Result.ok (range_go 0 n),
                                                Option.some k =>
                                                    match gltf_accessor g (F64.to_i64 (jv_as_num_or k)) {
                                                        Result.ok xs => Result.ok (to_ints xs),
                                                        Result.err e => Result.err e
                                                    }
                                            }) in
                                        match ix {
                                            Result.err e => Result.err e,
                                            Result.ok idx =>
                                                Result.ok (Pair.pair (mesh_data (Shared.read sp (fn xs => interleave xs uv nrm List.empty)) idx)
                                                                     (jv_int_or prim "material" (0 - 1)))
                                        }
                                }
                        }
            }
    }

/// A walk position into one buffer: the byte offset and the list tail there.
/// Meshes are decoded in ascending offset order (`gltf_mesh_seq`), so each
/// accessor continues from the previous one instead of re-walking the whole
/// buffer. That re-walk allocated ~2.4 GiB in one web tick for a 326 KB
/// model BIN (100 accessors x an average 160 KB drop).
pub struct MeshCursor {
    buffer : I64,
    at : I64,
    tail : List U8,
    has : Bool
}

pub instance Copy MeshCursor {
    def copy (c : MeshCursor) : Pair MeshCursor MeshCursor := Pair.pair c c
}

pub def mesh_cursor_empty : MeshCursor :=
    { buffer := 0, at := 0, tail := List.empty, has := false : MeshCursor }

def decode_accessor_tail (rest : List U8) (buffer_ix : I64) (start : I64) (ct : I64)
    (count : I64) (comps : I64) (size : I64) : Pair (List F64) MeshCursor :=
    let want : I64 := I64.mul count comps in
    let t : Took := (if ct == 5126 then take_f32 rest want else take_uint rest want size) in
    Pair.pair (took_values t) { buffer := buffer_ix,
                                 at := I64.add start (I64.mul want size),
                                 tail := t.rest, has := true : MeshCursor }

/// Accessor `i`'s document node (`Jv.jnull` when the index is absent; a
/// null node decodes to "unsupported accessor type", the same failure the
/// non-cursor path reports).
def accessor_doc (g : GltfIn) (i : I64) : Jv :=
    match nth (jv_list_of g.doc "accessors") i {
        Option.none => Jv.jnull,
        Option.some a => a
    }

/// Accessor `acc`'s values, continuing from `c0` when the accessor is at or
/// after it and in the same buffer.
def accessor_values_cur (g : GltfIn) (acc : Jv) (c0 : MeshCursor) : Result String (Pair (List F64) MeshCursor) :=
    let ct : I64 := jv_int_or acc "componentType" 0 in
    let comps : I64 := comps_of (jv_str_or acc "type" "") in
    let count : I64 := jv_int_or acc "count" 0 in
    let size : I64 := size_of ct in
    if comps == 0 || size == 0 then Result.err "unsupported accessor type"
    else
        match nth (jv_list_of g.doc "bufferViews") (jv_int_or acc "bufferView" (0 - 1)) {
            Option.none => Result.ok (Pair.pair (zeros (count * comps)) c0),
            Option.some view0 =>
                let view : Jv := view0 in
                let stride : I64 := jv_int_or view "byteStride" 0 in
                if stride > 0 && Bool.not (stride == size * comps) then Result.err "interleaved buffer views are not supported"
                else
                    let buffer_ix : I64 := jv_int_or view "buffer" 0 in
                    let start : I64 := jv_int_or view "byteOffset" 0 + jv_int_or acc "byteOffset" 0 in
                    if c0.has && buffer_ix == c0.buffer && start >= c0.at
                    then
                        let rest : List U8 := drop_bytes c0.tail (I64.sub start c0.at) in
                        Result.ok (decode_accessor_tail rest buffer_ix start ct count comps size)
                    else
                        match List.get buffer_ix g.buffers {
                            Option.none => Result.err "missing buffer",
                            Option.some bytes =>
                                let rest : List U8 := drop_bytes bytes start in
                                Result.ok (decode_accessor_tail rest buffer_ix start ct count comps size)
                        }
        }

def attr_or_cur (g : GltfIn) (attrs : Jv) (name : String) (fallback : List F64) (c0 : MeshCursor)
    : Result String (Pair (List F64) MeshCursor) :=
    match jv_get attrs name {
        Option.none => Result.ok (Pair.pair fallback c0),
        Option.some ix =>
            match jv_as_num ix {
                Option.none => Result.ok (Pair.pair fallback c0),
                Option.some k => accessor_values_cur g (accessor_doc g (F64.to_i64 k)) c0
            }
    }

def primitive_mesh_cur (g : GltfIn) (prim : Jv) (c0 : MeshCursor)
    : Result String (Pair MeshCursor (Pair MeshData I64)) :=
    match jv_get prim "attributes" {
        Option.none => Result.err "a primitive without attributes",
        Option.some attrs0 =>
            let attrs : Jv := attrs0 in
            match attr_or_cur g attrs "POSITION" List.empty c0 {
                Result.err e => Result.err e,
                Result.ok pc =>
                    match pc {
                        Pair.pair pos0 c1 =>
                            let sp : Shared (List F64) := Shared.of pos0 in
                            let n : I64 := I64.div (Shared.read sp (fn xs => List.length xs)) 3 in
                            if n == 0 then Result.err "a primitive without positions"
                            else
                                match attr_or_cur g attrs "NORMAL" (ups n) c1 {
                                    Result.err e => Result.err e,
                                    Result.ok nc =>
                                        match nc {
                                            Pair.pair nrm c2 =>
                                                match attr_or_cur g attrs "TEXCOORD_0" (zeros (2 * n)) c2 {
                                                    Result.err e => Result.err e,
                                                    Result.ok uc =>
                                                        match uc {
                                                            Pair.pair uv c3 =>
                                                                match jv_get prim "indices" {
                                                                    Option.none =>
                                                                        Result.ok (Pair.pair c3
                                                                            (Pair.pair (mesh_data (Shared.read sp (fn xs => interleave xs uv nrm List.empty)) (range_go 0 n))
                                                                                (jv_int_or prim "material" (0 - 1)))),
                                                                    Option.some k =>
                                                                        match accessor_values_cur g (accessor_doc g (F64.to_i64 (jv_as_num_or k))) c3 {
                                                                            Result.err e => Result.err e,
                                                                            Result.ok ic =>
                                                                                match ic {
                                                                                    Pair.pair idx0 c4 =>
                                                                                        Result.ok (Pair.pair c4
                                                                                            (Pair.pair (mesh_data (Shared.read sp (fn xs => interleave xs uv nrm List.empty)) (to_ints idx0))
                                                                                                (jv_int_or prim "material" (0 - 1))))
                                                                                }
                                                                        }
                                                                }
                                                        }
                                                }
                                        }
                                }
                    }
            }
    }

/// Mesh `i`'s first triangle primitive, decoded after cursor `c0` (see
/// `MeshCursor`); answers the advanced cursor.
pub def gltf_mesh_seq (g : GltfIn) (c0 : MeshCursor) (i : I64)
    : Result String (Pair MeshCursor (Pair MeshData I64)) :=
    match nth (jv_list_of g.doc "meshes") i {
        Option.none => Result.err (String.concat "no mesh " (I64.to_string i)),
        Option.some mesh =>
            match List.first (jv_list_of mesh "primitives") {
                Option.none => Result.err "a mesh without primitives",
                Option.some prim0 =>
                    let prim : Jv := prim0 in
                    if Bool.not (jv_int_or prim "mode" 4 == 4) then Result.err "only triangle primitives are supported"
                    else primitive_mesh_cur g prim c0
            }
    }

def jv_as_num_or (j : Jv) : F64 :=
    match jv_as_num j { Option.some n => n, Option.none => 0.0 - 1.0 }

/// A node as read: its name, mesh (-1), local matrix, children and extras.
pub struct NodeIn {
    name : String,
    mesh : I64,
    local : Mat4,
    children : List I64,
    extras : Jv
}

pub instance Copy NodeIn {
    def copy (n : NodeIn) : Pair NodeIn NodeIn := Pair.pair n n
}

pub def node_name (n : NodeIn) : String := n.name

pub def node_mesh (n : NodeIn) : I64 := n.mesh

pub def node_local (n : NodeIn) : Mat4 := n.local

pub def node_children (n : NodeIn) : List I64 := n.children

pub def node_extras (n : NodeIn) : Jv := n.extras

def vec_or (xs : List F64) (d : Vec3) : Vec3 :=
    let s : Shared (List F64) := Shared.of xs in
    if Shared.read s (fn ys => List.length ys) >= 3 then vec3 (at s 0) (at s 1) (at s 2) else d

def quat_or (xs : List F64) : Quat :=
    let s : Shared (List F64) := Shared.of xs in
    if Shared.read s (fn ys => List.length ys) >= 4 then quat (at s 0) (at s 1) (at s 2) (at s 3) else quat_identity

/// A column-major glTF `matrix` as forge's `Mat4` (columns). The list travels
/// as a `Shared` handle so `node_of` can read its length and then hand the
/// same handle here, without extracting an owner.
def matrix_of (s : Shared (List F64)) : Mat4 :=
    mat4 (vec4 (at s 0) (at s 1) (at s 2) (at s 3)) (vec4 (at s 4) (at s 5) (at s 6) (at s 7))
         (vec4 (at s 8) (at s 9) (at s 10) (at s 11)) (vec4 (at s 12) (at s 13) (at s 14) (at s 15))

def node_of (j : Jv) : NodeIn :=
    let sm : Shared (List F64) := Shared.of (jv_nums_of j "matrix") in
    let local : Mat4 :=
        if Shared.read sm (fn xs => List.length xs) == 16 then matrix_of sm
        else mat4_trs (vec_or (jv_nums_of j "translation") (vec3 0.0 0.0 0.0)) (quat_or (jv_nums_of j "rotation"))
                      (vec_or (jv_nums_of j "scale") (vec3 1.0 1.0 1.0)) in
    { name := jv_str_or j "name" "", mesh := jv_int_or j "mesh" (0 - 1), local := local,
      children := to_ints (jv_nums_of j "children"),
      extras := (match jv_get j "extras" { Option.some e => e, Option.none => Jv.jnull }) : NodeIn }

/// Every node, in document order.
pub def gltf_nodes (g : GltfIn) : List NodeIn := List.map (fn (j : Jv) => node_of j) (jv_list_of g.doc "nodes")

/// The default scene: its root node indices and extras.
pub def gltf_scene_roots (g : GltfIn) : List I64 :=
    match nth (jv_list_of g.doc "scenes") (jv_int_or g.doc "scene" 0) {
        Option.some s => to_ints (jv_nums_of s "nodes"),
        Option.none => range_go 0 (List.length (jv_list_of g.doc "nodes"))
    }

pub def gltf_scene_extras (g : GltfIn) : Jv :=
    match nth (jv_list_of g.doc "scenes") (jv_int_or g.doc "scene" 0) {
        Option.some s => match jv_get s "extras" { Option.some e => e, Option.none => Jv.jnull },
        Option.none => Jv.jnull
    }

/// Material `i`'s name ("" when absent).
pub def gltf_material_name (g : GltfIn) (i : I64) : String :=
    match nth (jv_list_of g.doc "materials") i {
        Option.none => "",
        Option.some m => jv_str_or m "name" ""
    }

/// Does material `i` carry `KHR_materials_unlit`?
pub def gltf_material_unlit (g : GltfIn) (i : I64) : Bool :=
    match nth (jv_list_of g.doc "materials") i {
        Option.none => false,
        Option.some m =>
            match jv_get m "extensions" {
                Option.none => false,
                Option.some e =>
                    match jv_get e "KHR_materials_unlit" {
                        Option.none => false,
                        Option.some _ => true
                    }
            }
    }

/// Material `i`'s `roughnessFactor` (1.0 when absent).
pub def gltf_material_roughness (g : GltfIn) (i : I64) : F64 :=
    match nth (jv_list_of g.doc "materials") i {
        Option.none => 1.0,
        Option.some m =>
            match jv_get m "pbrMetallicRoughness" {
                Option.none => 1.0,
                Option.some p => jv_num_or p "roughnessFactor" 1.0
            }
    }

/// Material `i`'s base colour (white when absent).
pub def gltf_material_color (g : GltfIn) (i : I64) : List F64 :=
    match nth (jv_list_of g.doc "materials") i {
        Option.none => [1.0, 1.0, 1.0, 1.0],
        Option.some m =>
            match jv_get m "pbrMetallicRoughness" {
                Option.none => [1.0, 1.0, 1.0, 1.0],
                Option.some p =>
                    // The colour list is named twice (the length check and the
                    // returned owner), so `Clone.clone` buys both -- the same
                    // deep copy the old `Clone.clone` of the handle paid.
                    let color : List F64 := jv_nums_of p "baseColorFactor" in
                    match (Clone.clone color) {
                        Pair.pair color_len color_out =>
                            if List.length color_len == 4 then color_out else [1.0, 1.0, 1.0, 1.0]
                    }
            }
    }

/// A material's base-colour texture reference.
pub struct GltfTexture {
    index : I64,
    scale_x : F64,
    scale_y : F64
}

pub instance Copy GltfTexture {
    def copy (t : GltfTexture) : Pair GltfTexture GltfTexture := Pair.pair t t
}

pub def gltf_texture_index (t : GltfTexture) : I64 := t.index

pub def gltf_texture_scale_x (t : GltfTexture) : F64 := t.scale_x

pub def gltf_texture_scale_y (t : GltfTexture) : F64 := t.scale_y

/// Texture `i`'s image URI ("" when the image is absent or embedded).
pub def gltf_texture_uri (g : GltfIn) (i : I64) : String :=
    match nth (jv_list_of g.doc "textures") i {
        Option.none => "",
        Option.some t0 =>
            let t : Jv := t0 in
            let source : I64 := jv_int_or t "source" (0 - 1) in
            if source < 0 then ""
            else
                match nth (jv_list_of g.doc "images") source {
                    Option.none => "",
                    Option.some im => jv_str_or im "uri" ""
                }
    }

def pair_scale (s : Shared (List F64)) (dx : F64) (dy : F64) : Pair F64 F64 :=
    let r : Pair F64 F64 :=
        Shared.read s (fn xs =>
            if List.length xs < 2 then Pair.pair dx dy
            else
                match List.get 0 xs {
                    Option.some x =>
                        match List.get 1 xs {
                            Option.some y => Pair.pair x y,
                            Option.none => Pair.pair dx dy
                        },
                    Option.none => Pair.pair dx dy
                }) in
    r

/// `KHR_texture_transform`'s scale on an object (`1,1` when absent).
def transform_scale (j : Jv) : Pair F64 F64 :=
    match jv_get j "extensions" {
        Option.none => Pair.pair 1.0 1.0,
        Option.some e =>
            match jv_get e "KHR_texture_transform" {
                Option.none => Pair.pair 1.0 1.0,
                Option.some t0 =>
                    let t : Jv := t0 in
                    pair_scale (Shared.of (jv_nums_of t "scale")) 1.0 1.0
            }
    }

/// The texture reference's UV scale when it sets one, else the material's.
def uv_scale_of (bt : Jv) (m : Jv) : Pair F64 F64 :=
    match transform_scale bt {
        Pair.pair ox0 oy0 =>
            let ox : F64 := ox0 in
            let oy : F64 := oy0 in
            match transform_scale m {
                Pair.pair mx my =>
                    if ox == 1.0 && oy == 1.0 then Pair.pair mx my else Pair.pair ox oy
            }
    }

/// Material `i`'s base-colour texture (none when it has none).
pub def gltf_material_texture (g : GltfIn) (i : I64) : Option GltfTexture :=
    match nth (jv_list_of g.doc "materials") i {
        Option.none => Option.none,
        Option.some m0 =>
            let m : Jv := m0 in
            match jv_get m "pbrMetallicRoughness" {
                Option.none => Option.none,
                Option.some p =>
                    match jv_get p "baseColorTexture" {
                        Option.none => Option.none,
                        Option.some bt0 =>
                            let bt : Jv := bt0 in
                            let ix : I64 := jv_int_or bt "index" (0 - 1) in
                            if ix < 0 then Option.none
                            else
                                match uv_scale_of bt m {
                                    Pair.pair sx sy =>
                                        Option.some { index := ix, scale_x := sx, scale_y := sy : GltfTexture }
                                }
                    }
            }
    }

/// The local-to-world matrix of every node, walking down from the scene's
/// roots, as `(node index, world matrix)` pairs.
pub def gltf_world_matrices (g : GltfIn) : List (Pair I64 Mat4) :=
    world_go (Shared.of (gltf_nodes g)) (gltf_scene_roots g) mat4_identity 0 List.empty

#[terminating]
def world_go (nodes : Shared (List NodeIn)) (ids : List I64) (parent : Mat4) (depth : I64) (acc : List (Pair I64 Mat4)) : List (Pair I64 Mat4) :=
    if depth > 64 then acc
    else
        match ids {
            List.empty => acc,
            List.cons i rest =>
                let node_at : Option NodeIn := Shared.read nodes (fn ns => List.get i ns) in
                match node_at {
                    Option.none => world_go nodes rest parent depth acc,
                    Option.some n0 =>
                        let n : NodeIn := n0 in
                        let w : Mat4 := mat4_mul parent n.local in
                        let acc1 : List (Pair I64 Mat4) := world_go nodes n.children w (depth + 1) (List.cons (Pair.pair i w) acc) in
                        world_go nodes rest parent depth acc1
                }
        }
