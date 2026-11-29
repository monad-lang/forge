// forge-studio: the platform-neutral document model.
//
// A `StudioDocument` is one imported glTF scene: the forge world/assets the
// renderer draws, plus the node rows an editor shows. Node indices are the
// glTF node indices (stable across a reload); entity ids are the pick ids.
//
// This module is pure and native-tested; `motes/forge-studio` maps it to an
// Oak view, and `motes/forge-studio-native` maps the same values to Canopy's
// `Element` chrome in an SDL3 window.

use std::derive {}
use init::copy {Copy}
use forge_core::ecs {Entity, World, entity_id}
use forge_math {Vec3, Quat, Mat4}
use forge_render {Assets}
use forge_gltf::jv {Jv, jv_write}

/// One imported node. `Copy` (identity).
pub struct StudioNode {
    index : I64,
    entity : Entity,
    parent : Option I64,
    children : List I64,
    depth : I64,
    name : String,
    mesh : I64,
    material : I64,
    translation : Vec3,
    rotation : Quat,
    scale : Vec3,
    local : Mat4,
    extras : Jv
}

pub instance Copy StudioNode {
    def copy (n : StudioNode) : Pair StudioNode StudioNode := Pair.pair n n
}

pub def studio_node (index : I64) (entity : Entity) (parent : Option I64) (children : List I64)
    (depth : I64) (name : String) (mesh : I64) (material : I64) (translation : Vec3)
    (rotation : Quat) (scale : Vec3) (local : Mat4) (extras : Jv) : StudioNode :=
    { index := index, entity := entity, parent := parent, children := children, depth := depth,
      name := name, mesh := mesh, material := material, translation := translation,
      rotation := rotation, scale := scale, local := local, extras := extras : StudioNode }

pub def studio_node_index (n : StudioNode) : I64 := n.index

pub def studio_node_entity (n : StudioNode) : Entity := n.entity

pub def studio_node_parent (n : StudioNode) : Option I64 := n.parent

pub def studio_node_children (n : StudioNode) : List I64 := n.children

pub def studio_node_depth (n : StudioNode) : I64 := n.depth

pub def studio_node_name (n : StudioNode) : String := n.name

pub def studio_node_mesh (n : StudioNode) : I64 := n.mesh

pub def studio_node_material (n : StudioNode) : I64 := n.material

pub def studio_node_translation (n : StudioNode) : Vec3 := n.translation

pub def studio_node_rotation (n : StudioNode) : Quat := n.rotation

pub def studio_node_scale (n : StudioNode) : Vec3 := n.scale

pub def studio_node_local (n : StudioNode) : Mat4 := n.local

pub def studio_node_extras (n : StudioNode) : Jv := n.extras

/// A mesh row: its glTF index, name, primitive count and geometry totals.
pub struct StudioMesh {
    index : I64,
    name : String,
    primitive_count : I64,
    vertex_count : I64,
    triangle_count : I64
}

pub instance Copy StudioMesh {
    def copy (m : StudioMesh) : Pair StudioMesh StudioMesh := Pair.pair m m
}

pub def studio_mesh (index : I64) (name : String) (primitive_count : I64) (vertex_count : I64)
    (triangle_count : I64) : StudioMesh :=
    { index := index, name := name, primitive_count := primitive_count,
      vertex_count := vertex_count, triangle_count := triangle_count : StudioMesh }

pub def studio_mesh_index (m : StudioMesh) : I64 := m.index

pub def studio_mesh_name (m : StudioMesh) : String := m.name

pub def studio_mesh_primitive_count (m : StudioMesh) : I64 := m.primitive_count

pub def studio_mesh_vertex_count (m : StudioMesh) : I64 := m.vertex_count

pub def studio_mesh_triangle_count (m : StudioMesh) : I64 := m.triangle_count

/// A material row. Forge materials are base colour + unlit; roughness is
/// carried for the inspector even though the flat shader does not use it.
pub struct StudioMaterial {
    index : I64,
    name : String,
    r : F64,
    g : F64,
    b : F64,
    a : F64,
    unlit : Bool,
    roughness : F64
}

pub instance Copy StudioMaterial {
    def copy (m : StudioMaterial) : Pair StudioMaterial StudioMaterial := Pair.pair m m
}

pub def studio_material (index : I64) (name : String) (r : F64) (g : F64) (b : F64) (a : F64)
    (unlit : Bool) (roughness : F64) : StudioMaterial :=
    { index := index, name := name, r := r, g := g, b := b, a := a, unlit := unlit,
      roughness := roughness : StudioMaterial }

pub def studio_material_index (m : StudioMaterial) : I64 := m.index

pub def studio_material_name (m : StudioMaterial) : String := m.name

pub def studio_material_r (m : StudioMaterial) : F64 := m.r

pub def studio_material_g (m : StudioMaterial) : F64 := m.g

pub def studio_material_b (m : StudioMaterial) : F64 := m.b

pub def studio_material_a (m : StudioMaterial) : F64 := m.a

pub def studio_material_unlit (m : StudioMaterial) : Bool := m.unlit

pub def studio_material_roughness (m : StudioMaterial) : F64 := m.roughness

/// A whole document. `Copy` (identity: persistent world/assets/lists).
pub struct StudioDocument {
    source : String,
    assets : Assets,
    world : World,
    roots : List I64,
    nodes : List StudioNode,
    meshes : List StudioMesh,
    materials : List StudioMaterial,
    warnings : List String,
    scene_extras : Jv,
    vertex_count : I64,
    triangle_count : I64
}

pub instance Copy StudioDocument {
    def copy (d : StudioDocument) : Pair StudioDocument StudioDocument := Pair.pair d d
}

pub def studio_document (source : String) (assets : Assets) (world : World) (roots : List I64)
    (nodes : List StudioNode) (meshes : List StudioMesh) (materials : List StudioMaterial)
    (warnings : List String) (scene_extras : Jv) (vertex_count : I64) (triangle_count : I64)
    : StudioDocument :=
    { source := source, assets := assets, world := world, roots := roots, nodes := nodes,
      meshes := meshes, materials := materials, warnings := warnings,
      scene_extras := scene_extras, vertex_count := vertex_count,
      triangle_count := triangle_count : StudioDocument }

pub def studio_document_source (d : StudioDocument) : String := d.source

pub def studio_document_assets (d : StudioDocument) : Assets := d.assets

pub def studio_document_world (d : StudioDocument) : World := d.world

pub def studio_document_roots (d : StudioDocument) : List I64 := d.roots

pub def studio_document_nodes (d : StudioDocument) : List StudioNode := d.nodes

pub def studio_document_meshes (d : StudioDocument) : List StudioMesh := d.meshes

pub def studio_document_materials (d : StudioDocument) : List StudioMaterial := d.materials

pub def studio_document_warnings (d : StudioDocument) : List String := d.warnings

pub def studio_document_scene_extras (d : StudioDocument) : Jv := d.scene_extras

pub def studio_document_vertex_count (d : StudioDocument) : I64 := d.vertex_count

pub def studio_document_triangle_count (d : StudioDocument) : I64 := d.triangle_count

pub def studio_node_count (d : StudioDocument) : I64 := List.length d.nodes

pub def studio_rows (d : StudioDocument) : List StudioNode := d.nodes

#[terminating]
def find_node (ns : List StudioNode) (index : I64) : Option StudioNode :=
    match ns {
        List.empty => Option.none,
        List.cons n rest => if n.index == index then Option.some n else find_node rest index
    }

pub def studio_node_at (d : StudioDocument) (index : I64) : Option StudioNode :=
    find_node d.nodes index

#[terminating]
def find_entity (ns : List StudioNode) (id : U64) : Option I64 :=
    match ns {
        List.empty => Option.none,
        List.cons n rest =>
            if entity_id n.entity == id then Option.some n.index else find_entity rest id
    }

pub def studio_node_of_entity (d : StudioDocument) (id : U64) : Option I64 :=
    find_entity d.nodes id

pub def studio_entity_of_node (d : StudioDocument) (index : I64) : Option U64 :=
    match studio_node_at d index {
        Option.none => Option.none,
        Option.some n => Option.some (entity_id n.entity)
    }

/// The node's extras as JSON text ("" for none).
pub def studio_extras_text (d : StudioDocument) (index : I64) : String :=
    match studio_node_at d index {
        Option.none => "",
        Option.some n0 =>
            let n : StudioNode := n0 in
            let ex : Jv := n.extras in
            match ex {
                Jv.jnull => "",
                _ => jv_write ex
            }
    }

pub def studio_summary (d : StudioDocument) : String :=
    String.concat (I64.to_string (studio_node_count d))
        (String.concat " nodes, "
            (String.concat (I64.to_string (List.length d.meshes))
                (String.concat " meshes, "
                    (String.concat (I64.to_string (List.length d.materials))
                        (String.concat " materials, "
                            (String.concat (I64.to_string d.triangle_count) " triangles"))))))

#[terminating]
def join_lines (xs : List String) (acc : String) : String :=
    match xs {
        List.empty => acc,
        List.cons x rest =>
            join_lines rest (if String.is_empty acc then x else String.concat acc (String.concat "\n" x))
    }

pub def studio_warnings_text (d : StudioDocument) : String :=
    join_lines d.warnings ""
