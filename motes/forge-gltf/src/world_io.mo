// forge-gltf: a forge world as a glTF scene.
//
// Every entity with a `NodeTransform` becomes a node (TRS from the transform,
// children from `forge-scene`'s parent links); one with a `MeshComponent`
// also gets a mesh. glTF puts the material on the mesh's primitive, so each
// distinct (mesh, material) pair is written once and shared by every node
// that draws it. Materials keep their tint, highlight (as roughness) and
// unlit flag.

use std::derive {}
use std::map {HashMap, Map}
use forge_core::ecs {World, Entity, entity_id}
use forge_core::query {query_entities}
use forge_math {Vec3, Quat}
use forge_scene {NodeTransform, transform_identity, transform_name, entity_transform, entity_parent, entity_name}
use init::copy {Copy}
use init::shared {Shared}
use init::clone {Clone}
use forge_render {
    Assets, assets_mesh, assets_material, Material, material_tint, material_is_unlit, material_specular,
    MeshComponent, entity_mesh, mesh_component_mesh, mesh_component_material, mesh_handle_id, material_handle_id,
    color_r, color_g, color_b, color_a, MeshData
}
use lib::jv {Jv}
use lib::gltf {
    GltfOut, gltf_empty, Added, gltf_add_mesh, gltf_add_material, gltf_node, gltf_add_node,
    gltf_text, gltf_glb
}

/// What the walk has written so far: the builder, and the glTF index of
/// every (mesh, material) pair and material id already written.
struct Acc {
    g : GltfOut,
    meshes : HashMap String I64,
    materials : HashMap I64 I64
}

instance Copy Acc {
    def copy (a : Acc) : Pair Acc Acc := Pair.pair a a
}

/// The child lists, shared by handle down the walk.
struct Kids {
    m : HashMap U64 (List Entity)
}

instance Copy Kids {
    def copy (k : Kids) : Pair Kids Kids := Pair.pair k k
}

def pair_key (mesh : I64) (mat : I64) : String :=
    String.concat (I64.to_string mesh) (String.concat "/" (I64.to_string mat))

/// The glTF material for forge material `id`, written on first use.
def material_for (assets : Assets) (acc : Acc) (id : I64) : Pair Acc I64 :=
    match Map.lookup id acc.materials {
        Option.some i => Pair.pair acc i,
        Option.none =>
            match assets_material assets id {
                Option.none => Pair.pair acc (0 - 1),
                Option.some m0 =>
                    let m : Material := m0 in
                    let rough : F64 := 1.0 - material_specular m * 0.8 in
                    let a : Added :=
                        gltf_add_material acc.g (String.concat "material " (I64.to_string id))
                            (color_r (material_tint m)) (color_g (material_tint m)) (color_b (material_tint m))
                            (color_a (material_tint m)) (material_is_unlit m) rough in
                    Pair.pair { acc with g := a.g, materials := Map.insert id a.index acc.materials } a.index
            }
    }

/// The glTF mesh for this (mesh, material) pair, written on first use.
def mesh_for (assets : Assets) (acc : Acc) (mc : MeshComponent) : Pair Acc I64 :=
    let mesh : I64 := mesh_handle_id (mesh_component_mesh mc) in
    let mat : I64 := material_handle_id (mesh_component_material mc) in
    let key : String := pair_key mesh mat in
    match Map.lookup key acc.meshes {
        Option.some i => Pair.pair acc i,
        Option.none =>
            match assets_mesh assets mesh {
                Option.none => Pair.pair acc (0 - 1),
                Option.some md =>
                    match material_for assets acc mat {
                        Pair.pair acc10 gm =>
                            let acc1 : Acc := acc10 in
                            let a : Added := gltf_add_mesh acc1.g (String.concat "mesh " key) md gm in
                            Pair.pair { acc1 with g := a.g, meshes := Map.insert key a.index acc1.meshes } a.index
                    }
            }
    }

/// The world's transformed entities, children grouped under their parent id.
#[terminating]
def children_go (world : World) (es : List Entity) (k : Kids) (roots : List Entity) : Pair Kids (List Entity) :=
    match es {
        List.empty => Pair.pair k (List.reverse roots),
        List.cons e rest =>
            match entity_parent world e {
                Option.none => children_go world rest k (List.cons e roots),
                Option.some p0 =>
                    let p : Entity := p0 in
                    let prev : List Entity := (match Map.lookup (entity_id p) k.m { Option.some l => l, Option.none => List.empty }) in
                    children_go world rest { m := Map.insert (entity_id p) (List.cons e prev) k.m : Kids } roots
            }
    }

/// Write `e` and its subtree; answers the node index of `e`.
#[terminating]
def write_entity (world : World) (assets : Assets) (kids : Kids) (acc : Acc) (e : Entity) (depth : I64)
    : Pair Acc I64 :=
    let below : List Entity := (match Map.lookup (entity_id e) kids.m { Option.some l => List.reverse l, Option.none => List.empty }) in
    let written : Pair Acc (List I64) := write_all world assets kids acc below (depth + 1) List.empty in
    match written {
        Pair.pair acc1 child_ix =>
            let mesh_pair : Pair Acc I64 :=
                (match entity_mesh world e { Option.some mc => mesh_for assets acc1 mc, Option.none => Pair.pair acc1 (0 - 1) }) in
            match mesh_pair {
                Pair.pair acc20 mesh_ix =>
                    let acc2 : Acc := acc20 in
                    let t : NodeTransform := (match entity_transform world e { Option.some t0 => t0, Option.none => transform_default }) in
                    // A named entity keeps its name (models carry stable tags);
                    // an unnamed one gets its entity id, which levels use.
                    let node_name : String :=
                        match entity_name world e {
                            Option.some n => n,
                            Option.none => String.concat "entity " (U64.to_string (entity_id e))
                        } in
                    let node : Jv := gltf_node node_name mesh_ix
                                       t.translation t.rotation t.scale child_ix Jv.jnull in
                    let a : Added := gltf_add_node acc2.g node in
                    Pair.pair { acc2 with g := a.g } a.index
            }
    }

#[terminating]
def write_all (world : World) (assets : Assets) (kids : Kids) (acc : Acc) (es : List Entity) (depth : I64)
    (out : List I64) : Pair Acc (List I64) :=
    if depth > 32 then Pair.pair acc List.empty
    else
        match es {
            List.empty => Pair.pair acc (List.reverse out),
            List.cons e rest =>
                match write_entity world assets kids acc e depth {
                    Pair.pair acc1 ix => write_all world assets kids acc1 rest depth (List.cons ix out)
                }
        }

def transform_default : NodeTransform := transform_identity

/// Every transformed entity of `world` as a builder plus its scene's root
/// indices. The `.gltf` and `.glb` serializers are the only difference after
/// this walk.
def world_gltf_out (world : World) (assets : Assets) : Pair GltfOut (List I64) :=
    let es : List Entity := query_entities world [transform_name] [] in
    match children_go world es { m := Map.empty : Kids } List.empty {
        Pair.pair kids roots =>
            let start : Acc := { g := gltf_empty, meshes := Map.empty, materials := Map.empty : Acc } in
            match write_all world assets kids start roots 0 List.empty {
                Pair.pair acc root_ix => Pair.pair acc.g root_ix
            }
    }

/// Every transformed entity of `world` as one glTF document, with `extras`
/// on its scene (`Jv.jnull`: none).
pub def world_to_gltf (world : World) (assets : Assets) (extras : Jv) : String :=
    match world_gltf_out world assets {
        Pair.pair g roots => gltf_text g roots extras
    }

/// The same document as a Binary glTF file.
pub def world_to_glb (world : World) (assets : Assets) (extras : Jv) : List U8 :=
    match world_gltf_out world assets {
        Pair.pair g roots => gltf_glb g roots extras
    }
