// The generic glTF scene importer: hierarchy, matrices and warnings.

use lib::gltf {
    GltfOut, gltf_empty, Added, added_gltf, added_index, gltf_add_mesh, gltf_add_material,
    gltf_node, gltf_add_node, gltf_text, GltfIn, gltf_read
}
use lib::jv {Jv}
use lib::{
    gltf_to_world, GltfImport, GltfImportNode, import_assets, import_nodes, import_roots, import_warnings,
    import_node_name, import_node_parent, import_node_local
}
use forge_math {Vec3, vec3, quat_identity, Mat4, mat4_translation}
use forge_render {mesh_cube, assets_mesh_count, assets_material_count}

def sample_gltf : String :=
    let g0 : GltfOut := gltf_empty in
    let mat : Added := gltf_add_material g0 "red" 0.8 0.2 0.2 1.0 false 0.5 in
    let mesh : Added := gltf_add_mesh (added_gltf mat) "cube" (mesh_cube 1.0) (added_index mat) in
    let a : Added :=
        gltf_add_node (added_gltf mesh)
            (gltf_node "a" (added_index mesh) (vec3 1.0 0.0 0.0) quat_identity (vec3 1.0 1.0 1.0)
                List.empty Jv.jnull) in
    let b : Added :=
        gltf_add_node (added_gltf a)
            (gltf_node "b" (added_index mesh) (vec3 2.0 0.0 0.0) quat_identity (vec3 1.0 1.0 1.0)
                List.empty Jv.jnull) in
    let root : Added :=
        gltf_add_node (added_gltf b)
            (gltf_node "root" (0 - 1) (vec3 0.0 1.0 0.0) quat_identity (vec3 1.0 1.0 1.0)
                [added_index a, added_index b] Jv.jnull) in
    gltf_text (added_gltf root) [added_index root] Jv.jnull

def import_of (text : String) : Option GltfImport :=
    match gltf_read text {
        Result.err _ => Option.none,
        Result.ok g => match gltf_to_world g {
            Result.err _ => Option.none,
            Result.ok imp => Option.some imp
        }
    }

#[test]
def test_a_parented_scene_keeps_its_shape : Bool :=
    match import_of sample_gltf {
        Option.none => false,
        Option.some imp0 =>
            let imp : GltfImport := imp0 in
            List.length (import_nodes imp) == 3
                && List.length (import_roots imp) == 1
                && assets_mesh_count (import_assets imp) == 2
                && assets_material_count (import_assets imp) == 1
                && (match List.first (import_nodes imp) {
                        Option.some root0 =>
                            let root : GltfImportNode := root0 in
                            import_node_name root == "root"
                                && (match import_node_parent root {
                                        Option.none => true,
                                        Option.some _ => false
                                    }),
                        Option.none => false
                    })
                && (match List.get 1 (import_nodes imp) {
                        Option.some a0 =>
                            let a : GltfImportNode := a0 in
                            import_node_name a == "a"
                                && (match import_node_parent a {
                                        Option.some p => p == 2,
                                        Option.none => false
                                    }),
                        Option.none => false
                    })
    }

def matrix_doc : String :=
    String.concat_list
        ["{\"asset\":{\"version\":\"2.0\"},\"scene\":0,",
         "\"scenes\":[{\"nodes\":[0]}],",
         "\"nodes\":[{\"name\":\"m\",\"matrix\":[1,0,0,0,0,1,0,0,0,0,1,0,3,4,5,1]}]}"]

#[test]
def test_a_matrix_node_decomposes : Bool :=
    match import_of matrix_doc {
        Option.none => false,
        Option.some imp0 =>
            let imp : GltfImport := imp0 in
            match List.first (import_nodes imp) {
                Option.none => false,
                Option.some n0 =>
                    let n : GltfImportNode := n0 in
                    let p : Vec3 := mat4_translation (import_node_local n) in
                    p.x == 3.0 && p.y == 4.0 && p.z == 5.0
            }
    }

// glTF 2.0 allows a document with nodes but no `scenes`; the importer falls
// back to every node as a root, so a child is also listed there. It must be
// spawned once (under its parent), not again as a root.
def nodes_only_doc : String :=
    String.concat_list
        ["{\"asset\":{\"version\":\"2.0\"},",
         "\"nodes\":[{\"name\":\"root\",\"children\":[1]},{\"name\":\"child\"}]}"]

#[test]
def test_a_nodes_only_document_imports_each_node_once : Bool :=
    match import_of nodes_only_doc {
        Option.none => false,
        Option.some imp0 =>
            let imp : GltfImport := imp0 in
            List.length (import_nodes imp) == 2 && List.length (import_roots imp) == 1
    }

def warned_doc : String :=
    String.concat_list
        ["{\"asset\":{\"version\":\"2.0\"},\"scene\":0,",
         "\"scenes\":[{\"nodes\":[0]}],",
         "\"animations\":[{}],\"textures\":[{}],",
         "\"meshes\":[{\"primitives\":[{},{}]}],",
         "\"nodes\":[{\"name\":\"n\",\"mesh\":0}]}"]

#[test]
def test_skipped_features_become_warnings : Bool :=
    match import_of warned_doc {
        Option.none => false,
        Option.some imp0 =>
            let imp : GltfImport := imp0 in
            let all : String := String.concat_list (import_warnings imp) in
            String.contains all "animations"
                && String.contains all "textures"
                && String.contains all "more than one primitive"
                && String.contains all "mesh 0"
    }
