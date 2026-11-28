// forge-studio: the built-in sample scene and plugin.
//
// The sample is generated with the writer, so the writer and the importer
// are exercised against each other. The web app loads this text directly
// ("Sample"); there is no separate sample file to drift from it.

use std::derive {}
use forge_gltf::gltf {
    GltfOut, gltf_empty, Added, added_gltf, added_index, gltf_add_mesh, gltf_add_material,
    gltf_node, gltf_add_node, gltf_text
}
use forge_gltf::jv {Jv, jv_obj, jv_str, kv}
use forge_math {vec3, quat_identity}
use forge_render {mesh_cube, mesh_box}
use lib::document {StudioDocument}
use lib::importer {studio_document_of_gltf}
use lib::registry {
    StudioCapability, StudioPanelSlot, StudioPanelSpec, StudioToolSpec, StudioPlugin,
    StudioRegistry, studio_panel, studio_tool, studio_plugin, studio_registry_empty,
    studio_registry_add, studio_registry_enable
}

pub def studio_base_services : List String := ["studio.scene", "studio.selection"]

pub def studio_scene_info_plugin : StudioPlugin :=
    studio_plugin "studio.scene-info" "0.1.0"
        ["studio.scene"]
        ["studio.panel.scene-info", "studio.tool.scene-summary"]
        [StudioCapability.studio_read_scene]
        [studio_panel "scene-info" "Scene info" StudioPanelSlot.studio_panel_right 10]
        [studio_tool "scene_summary"
            "Describe the loaded scene: node, mesh and material counts."
            "{\"type\":\"object\",\"properties\":{},\"additionalProperties\":false}"]

pub def studio_sample_registry : StudioRegistry :=
    match studio_registry_add (studio_registry_empty studio_base_services) studio_scene_info_plugin {
        Result.err _ => studio_registry_empty studio_base_services,
        Result.ok r => studio_registry_enable r "studio.scene-info"
    }

def sample_extras : Jv := jv_obj [kv "studio" (jv_str "hello")]

def sample_scene_extras : Jv := jv_obj [kv "name" (jv_str "Hello Studio")]

/// A root empty ("rig") with two cube children, one flat and one unlit,
/// extras on the root and the scene.
pub def studio_sample_gltf : String :=
    let g0 : GltfOut := gltf_empty in
    let m1 : Added := gltf_add_material g0 "teal" 0.15 0.65 0.65 1.0 false 0.4 in
    let m2 : Added := gltf_add_material (added_gltf m1) "gold" 0.95 0.75 0.2 1.0 true 0.6 in
    let cube : Added :=
        gltf_add_mesh (added_gltf m2) "cube" (mesh_cube 0.5) (added_index m1) in
    let box : Added :=
        gltf_add_mesh (added_gltf cube) "box" (mesh_box 0.4 0.4 0.4) (added_index m2) in
    let left : Added :=
        gltf_add_node (added_gltf box)
            (gltf_node "left" (added_index cube) (vec3 (0.0 - 1.0) 0.5 0.0) quat_identity
                (vec3 1.0 1.0 1.0) List.empty Jv.jnull) in
    let right : Added :=
        gltf_add_node (added_gltf left)
            (gltf_node "right" (added_index box) (vec3 1.0 0.5 0.0) quat_identity
                (vec3 1.0 1.0 1.0) List.empty Jv.jnull) in
    let root : Added :=
        gltf_add_node (added_gltf right)
            (gltf_node "rig" (0 - 1) (vec3 0.0 0.0 0.0) quat_identity (vec3 1.0 1.0 1.0)
                [added_index left, added_index right] sample_extras) in
    gltf_text (added_gltf root) [added_index root] sample_scene_extras

pub def studio_sample_document : Result String StudioDocument :=
    studio_document_of_gltf "built-in sample" studio_sample_gltf
