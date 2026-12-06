// forge-gltf: write a document, read it back.

use forge_math {vec3, quat_identity, Mat4, mat4_translation, Vec3}
use forge_render {MeshData, mesh_cube, mesh_sphere, mesh_cylinder, mesh_vertices, mesh_indices, mesh_vertex_count}
use lib::jv {Jv, jv_obj, jv_str, kv, jv_str_or, jv_get, jv_nums_of, jv_list_of}
use lib::bytes {f32_round, same_f64s}
use lib::gltf {
    GltfOut, gltf_empty, Added, gltf_add_mesh, gltf_add_material, gltf_add_material_textured,
    gltf_add_image_uri, gltf_add_texture, gltf_node, gltf_add_node, gltf_text,
    GltfIn, gltf_read, gltf_mesh, gltf_nodes, NodeIn, gltf_scene_extras, gltf_world_matrices, gltf_doc,
    GltfTexture, gltf_material_texture, gltf_texture_index, gltf_texture_scale_x, gltf_texture_scale_y,
    gltf_texture_uri
}

#[terminating]
def rounded (xs : List F64) : List F64 :=
    match xs {
        List.empty => List.empty,
        List.cons x rest => List.cons (f32_round x) (rounded rest)
    }

/// One mesh in a document with one node.
def doc_of (m : MeshData) : String :=
    let mat : Added := gltf_add_material gltf_empty "grass" 0.36 0.74 0.32 1.0 false 0.9 in
    let mesh : Added := gltf_add_mesh mat.g "m" m mat.index in
    let node : Added := gltf_add_node mesh.g (gltf_node "n" mesh.index (vec3 1.0 2.0 3.0) quat_identity (vec3 1.0 1.0 1.0) List.empty Jv.jnull) in
    gltf_text node.g [node.index] (jv_obj [kv "level" (jv_str "test")])

/// Vertices come back at f32 precision, indices exactly.
def mesh_round_trips (m : MeshData) (copy : MeshData) : Bool :=
    match gltf_read (doc_of m) {
        Result.err _ => false,
        Result.ok g =>
            match gltf_mesh g 0 {
                Result.err _ => false,
                Result.ok p =>
                    match p {
                        Pair.pair back0 mat =>
                            let back : MeshData := back0 in
                            mat == 0 && mesh_indices back == mesh_indices copy
                                && same_f64s (mesh_vertices back) (rounded (mesh_vertices copy))
                    }
            }
    }

#[test]
def test_cube_round_trips : Bool := mesh_round_trips (mesh_cube 0.5) (mesh_cube 0.5)

#[test]
def test_sphere_round_trips : Bool := mesh_round_trips (mesh_sphere 0.5 6 8) (mesh_sphere 0.5 6 8)

#[test]
def test_cylinder_round_trips : Bool := mesh_round_trips (mesh_cylinder 0.5 1.0 8) (mesh_cylinder 0.5 1.0 8)

/// POSITION carries min/max (the spec requires them), and the scene keeps
/// its extras and the node its translation.
#[test]
def test_document_shape : Bool :=
    match gltf_read (doc_of (mesh_cube 0.5)) {
        Result.err _ => false,
        Result.ok g0 =>
            let g : GltfIn := g0 in
            let acc0 : List Jv := jv_list_of (gltf_doc g) "accessors" in
            let first_min : List F64 := (match List.first acc0 { Option.some a => jv_nums_of a "min", Option.none => List.empty }) in
            let extras_ok : Bool := jv_str_or (gltf_scene_extras g) "level" "" == "test" in
            let at : Vec3 := (match List.first (gltf_world_matrices g) {
                Option.some p => (match p { Pair.pair _ m => mat4_translation m }),
                Option.none => vec3 0.0 0.0 0.0 }) in
            first_min == [0.0 - 0.5, 0.0 - 0.5, 0.0 - 0.5] && extras_ok && at.x == 1.0 && at.z == 3.0
    }

/// A hand-written document in the shape Blender exports: a matrix node, a
/// u16 index accessor, no normals and no material.
#[test]
def test_foreign_document : Bool :=
    let text : String := String.concat_list [
        "{\"asset\":{\"version\":\"2.0\",\"generator\":\"hand\"},\"scene\":0,\"scenes\":[{\"nodes\":[0]}],",
        "\"nodes\":[{\"mesh\":0,\"matrix\":[2,0,0,0, 0,2,0,0, 0,0,2,0, 5,0,0,1]}],",
        "\"meshes\":[{\"primitives\":[{\"attributes\":{\"POSITION\":0},\"indices\":1}]}],",
        "\"accessors\":[{\"bufferView\":0,\"componentType\":5126,\"count\":3,\"type\":\"VEC3\"},",
        "{\"bufferView\":1,\"componentType\":5123,\"count\":3,\"type\":\"SCALAR\"}],",
        "\"bufferViews\":[{\"buffer\":0,\"byteOffset\":0,\"byteLength\":36},{\"buffer\":0,\"byteOffset\":36,\"byteLength\":6}],",
        // three vertices (0,0,0) (1,0,0) (0,0,1), then indices 0 1 2 (u16)
        "\"buffers\":[{\"byteLength\":42,\"uri\":\"data:application/octet-stream;base64,AAAAAAAAAAAAAAAAAACAPwAAAAAAAAAAAAAAAAAAAAAAAIA/AAABAAIA\"}]}" ] in
    match gltf_read text {
        Result.err _ => false,
        Result.ok g0 =>
            let g : GltfIn := g0 in
            match gltf_mesh g 0 {
                Result.err _ => false,
                Result.ok p =>
                    match p {
                        Pair.pair m0 mat =>
                            let m : MeshData := m0 in
                            let at : Vec3 := (match List.first (gltf_world_matrices g) {
                                Option.some q => (match q { Pair.pair _ w => mat4_translation w }),
                                Option.none => vec3 0.0 0.0 0.0 }) in
                            mesh_vertex_count m == 3 && mesh_indices m == [0, 1, 2] && mat == 0 - 1 && at.x == 5.0
                    }
            }
    }

/// A textured material keeps its image URI, tint and UV scale across the
/// document, and an untextured document gains no images/textures members.
#[test]
def test_textured_material_round_trips : Bool :=
    let a0 : Added := gltf_add_image_uri gltf_empty "stone.png" in
    let a1 : Added := gltf_add_texture a0.g a0.index in
    let mat : Added := gltf_add_material_textured a1.g "stone" a1.index 0.9 0.8 0.7 1.0 2.0 3.0 in
    let mesh : Added := gltf_add_mesh mat.g "m" (mesh_cube 0.5) mat.index in
    let node : Added :=
        gltf_add_node mesh.g
            (gltf_node "n" mesh.index (vec3 0.0 0.0 0.0) quat_identity (vec3 1.0 1.0 1.0) List.empty Jv.jnull) in
    let doc : String := gltf_text node.g [node.index] Jv.jnull in
    let plain : String := doc_of (mesh_cube 0.5) in
    match gltf_read doc {
        Result.err _ => false,
        Result.ok g0 =>
            let g : GltfIn := g0 in
            match gltf_material_texture g 0 {
                Option.none => false,
                Option.some t0 =>
                    let t : GltfTexture := t0 in
                    let uri : String := gltf_texture_uri g (gltf_texture_index t) in
                    uri == "stone.png"
                        && gltf_texture_scale_x t == 2.0 && gltf_texture_scale_y t == 3.0
                        && String.contains doc "KHR_texture_transform"
                        && Bool.not (String.contains plain "\"images\"")
                        && Bool.not (String.contains plain "\"textures\"")
            }
    }

#[test]
def test_not_gltf_is_an_error : Bool :=
    match gltf_read "{\"asset\":{\"version\":\"1.0\"}}" {
        Result.ok _ => false,
        Result.err _ => true
    }
