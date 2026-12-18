// forge-gltf: a generic glTF scene -> forge `Assets` + `World` importer.
//
// The game-specific `level_of_gltf` reads `extras.mo` tags into a `Level`;
// this one keeps the glTF scene's shape: every node becomes a `NodeTransform`
// entity (parented the way the document says), every first-primitive mesh is
// added to `Assets` once, and every material becomes a flat (or unlit)
// forge material. Node extras are carried in the returned metadata so a
// caller (forge-studio) can show or edit them.
//
// What the reader supports is what this importer gets: embedded `data:`
// buffers, triangles, POSITION/NORMAL/TEXCOORD_0, TRS or matrix nodes,
// base-colour + `KHR_materials_unlit`. Animations, skins, morph targets,
// textures, external buffers and extra primitives are reported as warnings
// and skipped, never silently ignored.

use std::derive {}
use std::list {List.filter, List.any}
use init::copy {Copy}
use forge_core::ecs {World, Entity, Spawned, empty_world}
use forge_math {Mat4, Mat4Trs, mat4_to_trs}
use forge_scene {
    NodeTransform, transform_new, spawn_transform, spawn_transform_child, set_name,
    propagate_transforms
}
use forge_render {
    Assets, assets_empty, assets_add_mesh, assets_add_material,
    MeshAdded, MaterialAdded, MeshHandle, MaterialHandle, material_handle, material_flat,
    material_unlit, Material, color, mesh_component, set_mesh
}
use lib::jv {Jv, jv_list_of}
use lib::gltf {
    GltfIn, gltf_doc, gltf_nodes, NodeIn, node_name, node_mesh, node_local, node_children,
    node_extras, gltf_scene_roots, gltf_mesh, gltf_material_color, gltf_material_unlit
}

/// One imported node: its glTF index, its entity, its parent/children
/// indices, depth in the scene, and the local matrix it was given.
pub struct GltfImportNode {
    index : I64,
    entity : Entity,
    parent : Option I64,
    children : List I64,
    depth : I64,
    name : String,
    mesh : I64,
    material : I64,
    local : Mat4,
    extras : Jv
}

pub instance Copy GltfImportNode {
    def copy (n : GltfImportNode) : Pair GltfImportNode GltfImportNode := Pair.pair n n
}

pub def import_node_index (n : GltfImportNode) : I64 := n.index

pub def import_node_entity (n : GltfImportNode) : Entity := n.entity

pub def import_node_parent (n : GltfImportNode) : Option I64 := n.parent

pub def import_node_children (n : GltfImportNode) : List I64 := n.children

pub def import_node_depth (n : GltfImportNode) : I64 := n.depth

pub def import_node_name (n : GltfImportNode) : String := n.name

pub def import_node_mesh (n : GltfImportNode) : I64 := n.mesh

pub def import_node_material (n : GltfImportNode) : I64 := n.material

pub def import_node_local (n : GltfImportNode) : Mat4 := n.local

pub def import_node_extras (n : GltfImportNode) : Jv := n.extras

/// A whole imported scene. `Copy` (identity: persistent world/assets/lists).
pub struct GltfImport {
    assets : Assets,
    world : World,
    roots : List Entity,
    nodes : List GltfImportNode,
    warnings : List String
}

pub instance Copy GltfImport {
    def copy (i : GltfImport) : Pair GltfImport GltfImport := Pair.pair i i
}

pub def import_assets (i : GltfImport) : Assets := i.assets

pub def import_world (i : GltfImport) : World := i.world

pub def import_roots (i : GltfImport) : List Entity := i.roots

pub def import_nodes (i : GltfImport) : List GltfImportNode := i.nodes

pub def import_warnings (i : GltfImport) : List String := i.warnings

// ── Helpers ─────────────────────────────────────────────────────────

def f64_at (xs : List F64) (i : I64) (d : F64) : F64 :=
    match List.get i xs {
        Option.some v => v,
        Option.none => d
    }

def material_of (g : GltfIn) (i : I64) : Material :=
    let c : Shared (List F64) := Shared.of (gltf_material_color g i) in
    let m : Material :=
        Shared.read c (fn cs =>
            let r : F64 := f64_at cs 0 1.0 in
            let gr : F64 := f64_at cs 1 1.0 in
            let b : F64 := f64_at cs 2 1.0 in
            let a : F64 := f64_at cs 3 1.0 in
            if gltf_material_unlit g i
            then material_unlit (color r gr b a)
            else material_flat (color r gr b a)) in
    m

#[terminating]
def add_materials_go (g : GltfIn) (i : I64) (n : I64) (a : Assets)
    (acc : List (Pair I64 MaterialHandle)) : Pair Assets (List (Pair I64 MaterialHandle)) :=
    if i >= n
    then Pair.pair a acc
    else
        let added : MaterialAdded := assets_add_material a (material_of g i) in
        add_materials_go g (i + 1) n added.assets (List.cons (Pair.pair i added.handle) acc)

/// Every meshed node's mesh index. Duplicates are added once per node; the
/// lookup below takes the first entry, so an instanced mesh still renders
/// (deduplicating the `Assets` entries is a later optimisation).
def mesh_ids_of (ns : List NodeIn) : List I64 :=
    List.filter (fn (m : I64) => m >= 0) (List.map (fn (n : NodeIn) => node_mesh n) ns)

/// One added mesh: its glTF index, forge handle and the primitive's material
/// index (-1 when the primitive names none).
pub struct MeshEntry {
    index : I64,
    handle : MeshHandle,
    material : I64
}

pub instance Copy MeshEntry {
    def copy (m : MeshEntry) : Pair MeshEntry MeshEntry := Pair.pair m m
}

#[terminating]
def add_meshes_go (g : GltfIn) (ids : List I64) (a : Assets) (acc : List MeshEntry)
    (warns : List String) : Pair (Pair Assets (List MeshEntry)) (List String) :=
    match ids {
        List.empty => Pair.pair (Pair.pair a acc) warns,
        List.cons i rest =>
            match gltf_mesh g i {
                Result.err e =>
                    add_meshes_go g rest a acc
                        (List.cons (String.concat "mesh " (String.concat (I64.to_string i)
                            (String.concat ": " e))) warns),
                Result.ok p =>
                    match p {
                        Pair.pair md mat =>
                            let added : MeshAdded := assets_add_mesh a md in
                            add_meshes_go g rest added.assets
                                (List.cons { index := i, handle := added.handle, material := mat : MeshEntry } acc)
                                warns
                    }
            }
    }

#[terminating]
def lookup_material (ms : List (Pair I64 MaterialHandle)) (i : I64) : MaterialHandle :=
    match ms {
        List.empty => material_handle (0 - 1),
        List.cons p rest =>
            match p {
                Pair.pair k h => if k == i then h else lookup_material rest i
            }
    }

#[terminating]
def lookup_mesh (ms : List MeshEntry) (i : I64) : Option MeshEntry :=
    match ms {
        List.empty => Option.none,
        List.cons m rest => if m.index == i then Option.some m else lookup_mesh rest i
    }

/// The recursive walk's state. `Copy` (identity).
struct SceneWalk {
    world : World,
    roots : List Entity,
    nodes : List GltfImportNode,
    visited : List I64,
    warns : List String
}

instance Copy SceneWalk {
    def copy (w : SceneWalk) : Pair SceneWalk SceneWalk := Pair.pair w w
}

def warn_of (msg : String) (warns : List String) : List String := List.cons msg warns

/// A fresh `Option I64` from a shared one (an `Option` is affine, so a
/// value read twice is rebuilt each time). The payload is read through
/// `Shared.read` and the `Option` rebuilt inside the continuation, so nothing
/// of the cell's payload is aliased.
def copy_opt_i64 (p : Shared (Option I64)) : Option I64 :=
    let r : Option I64 :=
        Shared.read p (fn o => match o {
            Option.none => Option.none,
            Option.some i => Option.some i
        }) in
    r

def copy_opt_entity (p : Shared (Option Entity)) : Option Entity :=
    let r : Option Entity :=
        Shared.read p (fn o => match o {
            Option.none => Option.none,
            Option.some e => Option.some e
        }) in
    r

/// `Option` has no `is none` sugar in Monad; the root test is a match.
def is_root (p : Option I64) : Bool :=
    match p {
        Option.none => true,
        Option.some _ => false
    }

#[terminating]
def walk_go (g : GltfIn) (all : Shared (List NodeIn)) (meshes : Shared (List MeshEntry))
    (mats : Shared (List (Pair I64 MaterialHandle))) (ids : List I64)
    (parent_ix : Shared (Option I64)) (parent_e : Shared (Option Entity))
    (depth : I64) (st : SceneWalk) : SceneWalk :=
    match ids {
        List.empty => st,
        List.cons ix rest =>
            if depth > 64
            then walk_go g all meshes mats rest parent_ix parent_e depth
                    { st with warns := warn_of "node tree deeper than 64; the rest was skipped" st.warns }
            else if List.any (fn (v : I64) => v == ix) st.visited
            then // Already spawned under an earlier root (a document without
                 // `scenes` lists every node as a root, children included).
                walk_go g all meshes mats rest parent_ix parent_e depth st
            else
                let node_at : Option NodeIn := Shared.read all (fn ns => List.get ix ns) in
                match node_at {
                    Option.none =>
                        walk_go g all meshes mats rest parent_ix parent_e depth
                            { st with warns := warn_of
                                (String.concat "a child names missing node " (I64.to_string ix)) st.warns },
                    Option.some n0 =>
                        let n : NodeIn := n0 in
                        let root : Bool := is_root (copy_opt_i64 parent_ix) in
                        let tr : Mat4Trs := mat4_to_trs (node_local n) in
                        let t : NodeTransform := transform_new tr.translation tr.rotation tr.scale in
                        let sp : Spawned :=
                            match copy_opt_entity parent_e {
                                Option.none => spawn_transform st.world t,
                                Option.some pe => spawn_transform_child st.world t pe
                            } in
                        let named : World :=
                            if String.is_empty (node_name n) then sp.world
                            else set_name sp.world sp.entity (node_name n) in
                        let mesh_at : Option MeshEntry := Shared.read meshes (fn ms => lookup_mesh ms (node_mesh n)) in
                        let meshed : Pair World I64 :=
                            match mesh_at {
                                Option.none => Pair.pair named (0 - 1),
                                Option.some me0 =>
                                    let me : MeshEntry := me0 in
                                    Pair.pair
                                        (set_mesh named sp.entity
                                            (mesh_component me.handle
                                                (Shared.read mats (fn ms => lookup_material ms me.material))))
                                        me.material
                            } in
                        match meshed {
                            Pair.pair w mat_ix =>
                                let nd : GltfImportNode :=
                                    { index := ix, entity := sp.entity,
                                      parent := copy_opt_i64 parent_ix,
                                      children := node_children n, depth := depth,
                                      name := node_name n, mesh := node_mesh n, material := mat_ix,
                                      local := node_local n, extras := node_extras n : GltfImportNode } in
                                let st1 : SceneWalk :=
                                    { world := w,
                                      roots := (if root then List.cons sp.entity st.roots else st.roots),
                                      nodes := List.cons nd st.nodes,
                                      visited := List.cons ix st.visited,
                                      warns := st.warns } in
                                let st2 : SceneWalk :=
                                    walk_go g all meshes mats (node_children n)
                                        (Shared.of (Option.some ix))
                                        (Shared.of (Option.some sp.entity)) (depth + 1) st1 in
                                walk_go g all meshes mats rest parent_ix parent_e depth st2
                        }
                }
    }

// ── Warnings ────────────────────────────────────────────────────────

def count_warn (cond : Bool) (msg : String) (acc : List String) : List String :=
    if cond then List.cons msg acc else acc

#[terminating]
def multi_primitive_go (ms : List Jv) (acc : List String) : List String :=
    match ms {
        List.empty => acc,
        List.cons m rest =>
            let n : I64 := List.length (jv_list_of m "primitives") in
            multi_primitive_go rest
                (if n > 1 then List.cons "a mesh has more than one primitive; only the first is imported" acc else acc)
    }

/// What the importer skipped, one line per feature.
pub def gltf_warnings (g : GltfIn) : List String :=
    let doc : Jv := gltf_doc g in
    let acc0 : List String := List.empty in
    let acc1 : List String := count_warn (List.length (jv_list_of doc "animations") > 0)
        "animations are not imported" acc0 in
    let acc2 : List String := count_warn (List.length (jv_list_of doc "skins") > 0)
        "skins are not imported" acc1 in
    let acc3 : List String := count_warn
        (List.length (jv_list_of doc "textures") > 0 || List.length (jv_list_of doc "images") > 0)
        "textures are not imported; materials use their base colour" acc2 in
    let acc4 : List String := multi_primitive_go (jv_list_of doc "meshes") acc3 in
    List.reverse acc4

// ── The importer ────────────────────────────────────────────────────

/// Import `g` as a forge scene. Only a document whose buffers/meshes cannot
/// be read at all fails; a single bad mesh or node becomes a warning.
pub def gltf_to_world (g : GltfIn) : Result String GltfImport :=
    let doc : Jv := gltf_doc g in
    let nodes_s : Shared (List NodeIn) := Shared.of (gltf_nodes g) in
    let mat_n : I64 := List.length (jv_list_of doc "materials") in
    let mat_part := add_materials_go g 0 mat_n assets_empty List.empty in
    match mat_part {
        Pair.pair assets1 mats =>
            let mesh_ids : List I64 := Shared.read nodes_s (fn ns => mesh_ids_of ns) in
            let mesh_part := add_meshes_go g mesh_ids assets1 List.empty (gltf_warnings g) in
            match mesh_part {
                Pair.pair assets_meshes warns =>
                    match assets_meshes {
                        Pair.pair assets2 meshes =>
                            let start : SceneWalk :=
                                { world := empty_world, roots := List.empty, nodes := List.empty,
                                  visited := List.empty, warns := warns } in
                            let st : SceneWalk :=
                                walk_go g nodes_s (Shared.of meshes) (Shared.of mats)
                                    (gltf_scene_roots g)
                                    (Shared.of (Option.none : Option I64))
                                    (Shared.of (Option.none : Option Entity)) 0 start in
                            let all_n : I64 := Shared.read nodes_s (fn ns => List.length ns) in
                            let seen : I64 := List.length st.visited in
                            let warned : List String :=
                                if seen < all_n
                                then List.cons "some nodes are not reachable from the scene roots" st.warns
                                else st.warns in
                            Result.ok
                                { assets := assets2, world := propagate_transforms st.world,
                                  roots := List.reverse st.roots, nodes := List.reverse st.nodes,
                                  warnings := List.reverse warned : GltfImport }
                    }
            }
    }
