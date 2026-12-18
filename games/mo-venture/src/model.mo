// Mo Venture: the character and object model library, read from
// `web/models/models.glb`.
//
// `games/mo-venture-assets` writes the file: one scene root per model, tagged
// with the runtime name (`hero_xiaozhu`, `robot_scout`, `crate`, ...), and one
// child node per part with a unit mesh and a local TRS. This module turns
// that into `Models`, adding every mesh to the game's `Assets` once. A part's
// material stays a *name* (the palette entry: `wood`, `stone`, `dark`, ...);
// `look.mo` binds it to the material handle it already loaded, so a textured
// palette entry keeps its texture without a second GPU upload.
//
// A missing or broken file is not an error the game has to show: the library
// is empty and every spawn falls back to a simple placeholder, so the boot
// level still runs while the page fetches the real file.

use std::derive {}
use std::list {List.any}
use std::buf {Buf, Buf.of_list_own}
use init::shared {Shared}
use init::clone {Clone}
use forge_math {Vec3, Quat, Mat4Trs, mat4_to_trs}
use forge_render {Assets, assets_add_mesh, MeshAdded, MeshHandle}
use forge_gltf {
    GltfIn, gltf_read_buf, gltf_nodes, NodeIn, node_name, node_mesh, node_local, node_children,
    gltf_scene_roots, gltf_material_name, MeshCursor, mesh_cursor_empty, gltf_mesh_seq
}

/// One part of a model: its name, local TRS, mesh and palette material name.
pub struct ModelPart {
    name : String,
    at : Vec3,
    rot : Quat,
    scale : Vec3,
    mesh : MeshHandle,
    material : String
}

pub instance Copy ModelPart {
    def copy (p : ModelPart) : Pair ModelPart ModelPart := Pair.pair p p
}

pub def part_name (p : ModelPart) : String := p.name

pub def part_at (p : ModelPart) : Vec3 := p.at

pub def part_rot (p : ModelPart) : Quat := p.rot

pub def part_scale (p : ModelPart) : Vec3 := p.scale

pub def part_mesh (p : ModelPart) : MeshHandle := p.mesh

pub def part_material (p : ModelPart) : String := p.material

/// A tagged model: its root name and its parts.
pub struct Model {
    tag : String,
    parts : List ModelPart
}

pub instance Copy Model {
    def copy (m : Model) : Pair Model Model := Pair.pair m m
}

pub def model_tag (m : Model) : String := m.tag

pub def model_parts (m : Model) : List ModelPart := m.parts

/// Every model the file holds, plus what was skipped.
pub struct Models {
    models : List Model,
    warnings : List String
}

pub instance Copy Models {
    def copy (m : Models) : Pair Models Models := Pair.pair m m
}

pub def models_empty : Models := { models := List.empty, warnings := List.empty : Models }

pub def models_list (m : Models) : List Model := m.models

pub def models_warnings (m : Models) : List String := m.warnings

#[terminating]
pub def find_model (ms : List Model) (tag : String) : Option Model :=
    match ms {
        List.empty => Option.none,
        List.cons m rest => if m.tag == tag then Option.some m else find_model rest tag
    }

// ── Reading ─────────────────────────────────────────────────────────

/// One glTF mesh added to `Assets`, with the palette material its primitive
/// names.
struct LibMeshEntry {
    index : I64,
    handle : MeshHandle,
    material : String
}

pub instance Copy LibMeshEntry {
    def copy (e : LibMeshEntry) : Pair LibMeshEntry LibMeshEntry := Pair.pair e e
}

/// Mesh indices ascending: the files `models.mo` writes lay their accessors
/// out in mesh order, so a monotonic decode keeps the buffer cursor moving
/// forward (see `MeshCursor`) instead of re-walking the BIN per accessor.
#[terminating]
def mv_insert_id (i : I64) (xs : List I64) : List I64 :=
    match xs {
        List.empty => List.cons i List.empty,
        List.cons x rest =>
            if i <= x then List.cons i (List.cons x rest)
            else List.cons x (mv_insert_id i rest)
    }

#[terminating]
def mv_sort_ids (xs : List I64) : List I64 :=
    match xs {
        List.empty => List.empty,
        List.cons x rest => mv_insert_id x (mv_sort_ids rest)
    }

#[terminating]
def mv_add_meshes_go (g : GltfIn) (ids : List I64) (a : Assets) (acc : List LibMeshEntry)
    (warns : List String) (cur : MeshCursor)
    : Pair (Pair Assets (List LibMeshEntry)) (Pair (List String) MeshCursor) :=
    match ids {
        List.empty => Pair.pair (Pair.pair a acc) (Pair.pair warns cur),
        List.cons i rest =>
            match gltf_mesh_seq g cur i {
                Result.err e =>
                    mv_add_meshes_go g rest a acc
                        (List.cons (String.concat "mesh " (String.concat (I64.to_string i)
                            (String.concat ": " e))) warns)
                        mesh_cursor_empty,
                Result.ok p =>
                    match p {
                        Pair.pair cur1 r =>
                            match r {
                                Pair.pair md0 mat0 =>
                                    let mat : I64 := mat0 in
                                    let added : MeshAdded := assets_add_mesh a md0 in
                                    let name : String := if mat >= 0 then gltf_material_name g mat else "" in
                                    mv_add_meshes_go g rest added.assets
                                        (List.cons { index := i, handle := added.handle, material := name : LibMeshEntry } acc)
                                        warns cur1
                            }
                    }
            }
    }

#[terminating]
def mv_lookup_mesh (ms : List LibMeshEntry) (i : I64) : Option LibMeshEntry :=
    match ms {
        List.empty => Option.none,
        List.cons m rest => if m.index == i then Option.some m else mv_lookup_mesh rest i
    }

/// The meshed node indices, each once.
#[terminating]
def mv_unique_ids_go (ns : List NodeIn) (seen : List I64) (acc : List I64) : List I64 :=
    match ns {
        List.empty => List.reverse acc,
        List.cons n rest =>
            let i : I64 := node_mesh n in
            if i < 0
            then mv_unique_ids_go rest seen acc
            else match Clone.clone seen {
                Pair.pair seen1 seen2 =>
                    if List.any (fn (s : I64) => s == i) seen1
                    then mv_unique_ids_go rest seen2 acc
                    else mv_unique_ids_go rest (List.cons i seen2) (List.cons i acc)
            }
    }

#[terminating]
def mv_parts_of (nodes : Shared (List NodeIn)) (entries : Shared (List LibMeshEntry)) (ids : List I64)
    (acc : List ModelPart) : List ModelPart :=
    match ids {
        List.empty => List.reverse acc,
        List.cons ix rest =>
            match Shared.read nodes (fn (ns : List NodeIn) => List.get ix ns) {
                Option.none => mv_parts_of nodes entries rest acc,
                Option.some n0 =>
                    let n : NodeIn := n0 in
                    match Shared.read entries (fn (es : List LibMeshEntry) => mv_lookup_mesh es (node_mesh n)) {
                        Option.none => mv_parts_of nodes entries rest acc,
                        Option.some e0 =>
                            let e : LibMeshEntry := e0 in
                            let tr : Mat4Trs := mat4_to_trs (node_local n) in
                            let p : ModelPart :=
                                { name := node_name n, at := tr.translation, rot := tr.rotation,
                                  scale := tr.scale, mesh := e.handle, material := e.material : ModelPart } in
                            mv_parts_of nodes entries rest (List.cons p acc)
                    }
            }
    }

#[terminating]
def mv_models_of_roots (nodes : Shared (List NodeIn)) (entries : Shared (List LibMeshEntry))
    (roots : List I64) (acc : List Model) : List Model :=
    match roots {
        List.empty => List.reverse acc,
        List.cons ix rest =>
            match Shared.read nodes (fn (ns : List NodeIn) => List.get ix ns) {
                Option.none => mv_models_of_roots nodes entries rest acc,
                Option.some n0 =>
                    let n : NodeIn := n0 in
                    let tag : String := node_name n in
                    let parts : List ModelPart :=
                        mv_parts_of nodes entries (node_children n) List.empty in
                    if String.is_empty tag
                    then mv_models_of_roots nodes entries rest acc
                    else mv_models_of_roots nodes entries rest
                        (List.cons { tag := tag, parts := parts : Model } acc)
            }
    }

/// The library in `bytes` (a `.glb`/`.gltf` document), with its meshes added
/// to `a`. A document that cannot be read answers an empty library and the
/// error as a warning.
pub def models_of_glb (a : Assets) (bytes : List U8) : Pair Models Assets :=
    let b : Buf U8 := Buf.of_list_own bytes in
    match gltf_read_buf (Shared.of b) {
        Result.err e => Pair.pair { models := List.empty, warnings := [e] : Models } a,
        Result.ok g0 =>
            let g : GltfIn := g0 in
            let nodes : Shared (List NodeIn) := Shared.of (gltf_nodes g) in
            let ids : List I64 :=
                Shared.read nodes (fn (ns : List NodeIn) =>
                    mv_sort_ids (mv_unique_ids_go ns (List.empty : List I64) List.empty)) in
            match mv_add_meshes_go g ids a List.empty List.empty mesh_cursor_empty {
                Pair.pair assets_entries warns_cur =>
                    match warns_cur {
                        Pair.pair warns _cur =>
                            match assets_entries {
                                Pair.pair assets1 entries =>
                                    let ms : List Model :=
                                        mv_models_of_roots nodes (Shared.of entries) (gltf_scene_roots g) List.empty in
                                    Pair.pair { models := ms, warnings := warns : Models } assets1
                            }
                    }
            }
    }
