// forge-studio: glTF text -> `StudioDocument`.
//
// The shape comes from `forge_gltf::scene_in`; this module copies the
// importer's nodes into studio rows, adds the mesh/material tables and the
// document totals, and keeps the importer's warnings.

use std::derive {}
use std::buf {Buf}
use init::shared {Shared}
use forge_math {Mat4Trs, mat4_to_trs}
use forge_render {MeshData, mesh_vertex_count, mesh_triangle_count}
use forge_gltf::gltf {
    GltfIn, gltf_read, gltf_read_buf, gltf_doc, gltf_nodes, gltf_mesh, gltf_scene_extras,
    gltf_material_color, gltf_material_name, gltf_material_unlit, gltf_material_roughness
}
use forge_gltf::scene_in {
    GltfImport, GltfImportNode, gltf_to_world, import_assets, import_world, import_nodes,
    import_warnings, import_node_index, import_node_entity, import_node_parent,
    import_node_children, import_node_depth, import_node_name, import_node_mesh,
    import_node_material, import_node_local, import_node_extras
}
use forge_gltf::jv {Jv, jv_list_of, jv_str_or}
use lib::document {
    StudioNode, studio_node, StudioMesh, studio_mesh, StudioMaterial, studio_material,
    StudioDocument, studio_document
}

def f64_at (xs : List F64) (i : I64) (d : F64) : F64 :=
    match List.get i xs {
        Option.some v => v,
        Option.none => d
    }

def is_root (p : Option I64) : Bool :=
    match p {
        Option.none => true,
        Option.some _ => false
    }

#[terminating]
def nodes_of (ns : List GltfImportNode) (acc : List StudioNode) : List StudioNode :=
    match ns {
        List.empty => List.reverse acc,
        List.cons i0 rest =>
            let i : GltfImportNode := i0 in
            let tr : Mat4Trs := mat4_to_trs (import_node_local i) in
            let n : StudioNode :=
                studio_node (import_node_index i) (import_node_entity i) (import_node_parent i)
                    (import_node_children i) (import_node_depth i) (import_node_name i)
                    (import_node_mesh i) (import_node_material i) tr.translation tr.rotation
                    tr.scale (import_node_local i) (import_node_extras i) in
            nodes_of rest (List.cons n acc)
    }

#[terminating]
def roots_of (ns : List StudioNode) (acc : List I64) : List I64 :=
    match ns {
        List.empty => List.reverse acc,
        List.cons n rest =>
            if is_root (n.parent) then roots_of rest (List.cons n.index acc)
            else roots_of rest acc
    }

#[terminating]
def meshes_go (jvs : Shared (List Jv)) (g : GltfIn) (i : I64) (n : I64)
    (acc : List StudioMesh) : List StudioMesh :=
    if i >= n then List.reverse acc
    else
        let name : String :=
            Shared.read jvs (fn xs => match List.get i xs {
                Option.none => "",
                Option.some m => jv_str_or m "name" ""
            }) in
        let prim_n : I64 :=
            Shared.read jvs (fn xs => match List.get i xs {
                Option.none => 0,
                Option.some m => List.length (jv_list_of m "primitives")
            }) in
        let row : StudioMesh :=
            match gltf_mesh g i {
                Result.err _ => studio_mesh i name prim_n 0 0,
                Result.ok p =>
                    match p {
                        Pair.pair md0 _mat =>
                            let md : MeshData := md0 in
                            studio_mesh i name prim_n (mesh_vertex_count md) (mesh_triangle_count md)
                    }
            } in
        meshes_go jvs g (i + 1) n (List.cons row acc)

#[terminating]
def materials_go (g : GltfIn) (i : I64) (n : I64) (acc : List StudioMaterial)
    : List StudioMaterial :=
    if i >= n then List.reverse acc
    else
        let c : Shared (List F64) := Shared.of (gltf_material_color g i) in
        let row : StudioMaterial :=
            Shared.read c (fn cs =>
                studio_material i (gltf_material_name g i) (f64_at cs 0 1.0)
                    (f64_at cs 1 1.0) (f64_at cs 2 1.0)
                    (f64_at cs 3 1.0) (gltf_material_unlit g i)
                    (gltf_material_roughness g i)) in
        materials_go g (i + 1) n (List.cons row acc)

#[terminating]
def sum_vertices (ms : List StudioMesh) (acc : I64) : I64 :=
    match ms {
        List.empty => acc,
        List.cons m rest => sum_vertices rest (acc + m.vertex_count)
    }

#[terminating]
def sum_triangles (ms : List StudioMesh) (acc : I64) : I64 :=
    match ms {
        List.empty => acc,
        List.cons m rest => sum_triangles rest (acc + m.triangle_count)
    }

/// A `GltfIn` as a studio document. The importer's warnings are kept; a
/// mesh that failed to decode is a zero-count row rather than a failure.
pub def studio_document_of_import (source : String) (g : GltfIn) : Result String StudioDocument :=
    match gltf_to_world g {
        Result.err e => Result.err e,
        Result.ok imp0 =>
            let imp : GltfImport := imp0 in
            let nodes_s : Shared (List StudioNode) :=
                Shared.of (nodes_of (import_nodes imp) List.empty) in
            let roots : List I64 :=
                Shared.read nodes_s (fn ns => roots_of ns List.empty) in
            let doc : Jv := gltf_doc g in
            let mesh_jvs : Shared (List Jv) := Shared.of (jv_list_of doc "meshes") in
            let mesh_count : I64 := Shared.read mesh_jvs (fn xs => List.length xs) in
            let meshes_s : Shared (List StudioMesh) :=
                Shared.of (meshes_go mesh_jvs g 0 mesh_count List.empty) in
            let materials : List StudioMaterial :=
                materials_go g 0 (List.length (jv_list_of doc "materials")) List.empty in
            let vc : I64 := Shared.read meshes_s (fn ms => sum_vertices ms 0) in
            let tc : I64 := Shared.read meshes_s (fn ms => sum_triangles ms 0) in
            Shared.read nodes_s (fn ns =>
                Shared.read meshes_s (fn ms =>
                    Result.ok
                        (studio_document source (import_assets imp) (import_world imp) roots ns ms
                            materials (import_warnings imp) (gltf_scene_extras g) vc tc)))
    }

/// Parse glTF text and import it.
pub def studio_document_of_gltf (source : String) (text : String)
    : Result String StudioDocument :=
    match gltf_read text {
        Result.err e => Result.err e,
        Result.ok g => studio_document_of_import source g
    }

/// Parse either `.gltf` (UTF-8 JSON) or `.glb` (binary container) bytes and
/// import them. The magic decides; everything after the parse is shared.
pub def studio_document_of_gltf_buf (source : String) (b : Shared (Buf U8))
    : Result String StudioDocument :=
    match gltf_read_buf b {
        Result.err e => Result.err e,
        Result.ok g => studio_document_of_import source g
    }
