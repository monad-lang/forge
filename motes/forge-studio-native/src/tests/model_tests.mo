// Native tests for the desktop Studio model. No Canopy, no SDL: this is the
// half `monad test` can exercise without a window (the shell is covered by
// `monad script native-smoke`'s pixel probe).

use std::list {}
use forge_math {Vec3, Vec4, vec4, mat4_mul_vec4, f64_abs}
use forge_render {Camera, camera_view_projection}
use forge_studio_core::document {
    StudioDocument, StudioNode, studio_node_at, studio_node_count,
    studio_document_world, studio_document_assets, studio_node_translation
}
use forge_studio_core::camera {
    studio_camera, studio_orbit_yaw, studio_orbit_distance
}
use forge_studio_core::importer {studio_document_of_gltf}
use forge_studio_core::sample {studio_sample_gltf}
use lib::model {
    StudioModel, StudioMsg, StudioFx, model_initial, model_loaded, update,
    model_doc, model_selected, model_status, model_notice, model_error,
    model_path, model_plugins_open, right_panels, active_plugin_names,
    node_rows, selected_node, spaces, node_row_text, summary_text,
    glb_output_path, model_exported, model_export_failed, model_orbit,
    model_viewport_image, model_set_viewport_image
}

def fx_count (p : Pair StudioModel (List StudioFx)) : I64 :=
    match p {
        Pair.pair _ fxs => List.length fxs
    }

def model_of (p : Pair StudioModel (List StudioFx)) : StudioModel :=
    match p {
        Pair.pair m _ => m
    }

#[test]
def test_studio_sample_has_three_nodes : Bool :=
    let m : StudioModel := model_initial in
    match model_doc m {
        Option.none => false,
        Option.some d0 =>
            let d : StudioDocument := d0 in
            studio_node_count d == 3
    }

#[test]
def test_studio_sample_starts_unselected : Bool :=
    let m : StudioModel := model_initial in
    model_selected m == (0 - 1)

#[test]
def test_studio_select_in_range : Bool :=
    let m : StudioModel := model_initial in
    let m2 : StudioModel := model_of (update m (StudioMsg.select 1)) in
    model_selected m2 == 1

#[test]
def test_studio_select_out_of_range_is_ignored : Bool :=
    let m : StudioModel := model_initial in
    let m1 : StudioModel := model_of (update m (StudioMsg.select 1)) in
    let m2 : StudioModel := model_of (update m1 (StudioMsg.select 99)) in
    model_selected m2 == 1

#[test]
def test_studio_plugin_disable_removes_the_panel : Bool :=
    let m : StudioModel := model_initial in
    let m2 : StudioModel :=
        model_of (update m (StudioMsg.toggle_plugin "studio.scene-info" false)) in
    List.length (right_panels m2) == 0 && String.is_empty (active_plugin_names m2)

#[test]
def test_studio_plugin_enable_restores_the_panel : Bool :=
    let m : StudioModel := model_initial in
    let m1 : StudioModel :=
        model_of (update m (StudioMsg.toggle_plugin "studio.scene-info" false)) in
    let m2 : StudioModel :=
        model_of (update m1 (StudioMsg.toggle_plugin "studio.scene-info" true)) in
    List.length (right_panels m2) == 1

#[test]
def test_studio_plugins_menu_toggles : Bool :=
    let m : StudioModel := model_initial in
    let m1 : StudioModel := model_of (update m StudioMsg.toggle_plugins_menu) in
    model_plugins_open m1 && Bool.not (model_plugins_open m)

#[test]
def test_studio_empty_path_is_a_notice_with_no_effect : Bool :=
    let m : StudioModel := model_initial in
    let step := update m StudioMsg.open_path in
    let m2 : StudioModel := model_of step in
    String.is_empty (model_notice m2) == false && fx_count step == 0

#[test]
def test_studio_open_path_queues_one_effect : Bool :=
    let m : StudioModel := model_initial in
    let m1 : StudioModel := model_of (update m (StudioMsg.path_typed "scene.gltf")) in
    let step := update m1 StudioMsg.open_path in
    let m2 : StudioModel := model_of step in
    model_path m2 == "scene.gltf" && model_status m2 == "ready" && fx_count step == 1

#[test]
def test_studio_open_path_trims_whitespace : Bool :=
    let m0 : StudioModel := model_initial in
    let m1 : StudioModel := model_of (update m0 (StudioMsg.path_typed "  scene.gltf  ")) in
    let step := update m1 StudioMsg.open_path in
    let m2 : StudioModel := model_of step in
    model_path m2 == "scene.gltf" && fx_count step == 1

#[test]
def test_studio_bad_gltf_becomes_an_error : Bool :=
    let m : StudioModel := model_initial in
    let r : Result String StudioDocument := studio_document_of_gltf "bad" "not json" in
    let m2 : StudioModel := model_loaded m "bad" r in
    model_status m2 == "failed" && String.is_empty (model_error m2) == false

#[test]
def test_studio_sample_text_reimports : Bool :=
    let m : StudioModel := model_initial in
    let r : Result String StudioDocument :=
        studio_document_of_gltf "sample" studio_sample_gltf in
    let m2 : StudioModel := model_loaded m "sample" r in
    model_status m2 == "ready" && model_path m2 == "sample" && model_selected m2 == (0 - 1)

#[test]
def test_studio_rows_match_the_document : Bool :=
    let m : StudioModel := model_initial in
    List.length (node_rows m) == 3

#[test]
def test_studio_selected_node_is_the_matching_row : Bool :=
    let m : StudioModel := model_initial in
    let m2 : StudioModel := model_of (update m (StudioMsg.select 2)) in
    match (model_doc m2) {
        Option.none => false,
        Option.some d0 =>
            let d : StudioDocument := d0 in
            match studio_node_at d 2 {
                Option.none => false,
                Option.some n0 =>
                    let n : StudioNode := n0 in
                    match selected_node m2 {
                        Option.none => false,
                        Option.some s0 =>
                            let s : StudioNode := s0 in
                            node_row_text s == node_row_text n
                    }
            }
    }

#[test]
def test_studio_indentation_is_two_spaces_per_level : Bool :=
    spaces 0 == "" && spaces 1 == "  " && spaces 2 == "    "

#[test]
def test_studio_summary_is_non_empty : Bool :=
    let m : StudioModel := model_initial in
    String.is_empty (summary_text m) == false

#[test]
def test_studio_glb_output_paths : Bool :=
    glb_output_path "levels/1.gltf" == "levels/1.glb"
        && glb_output_path "levels/1.glb" == "levels/1.export.glb"
        && glb_output_path "scene" == "scene.glb"
        && glb_output_path "" == "forge-studio-sample.glb"

#[test]
def test_studio_export_queues_one_effect : Bool :=
    let m : StudioModel := model_initial in
    let step := update m StudioMsg.export_glb in
    fx_count step == 1 && String.is_empty (model_notice (model_of step)) == false

#[test]
def test_studio_export_reports_success : Bool :=
    let m : StudioModel := model_initial in
    let m2 : StudioModel := model_exported m "scene.glb" in
    model_error m2 == "" && String.is_empty (model_notice m2) == false

#[test]
def test_studio_export_reports_failure : Bool :=
    let m : StudioModel := model_initial in
    let m2 : StudioModel := model_export_failed m "scene.glb" "denied" in
    String.is_empty (model_error m2) == false

#[test]
def test_studio_orbit_messages_move_the_camera : Bool :=
    let m : StudioModel := model_initial in
    let rotated : StudioModel := model_of (update m (StudioMsg.orbit_rotate 0.5 0.0)) in
    let zoomed : StudioModel := model_of (update rotated (StudioMsg.orbit_zoom 0.5)) in
    f64_abs (studio_orbit_yaw (model_orbit rotated) - 1.3) < 0.0001
        && studio_orbit_distance (model_orbit zoomed) < studio_orbit_distance (model_orbit rotated)

#[test]
def test_studio_viewport_image_is_settable : Bool :=
    let m : StudioModel := model_initial in
    model_viewport_image m == 0 && model_viewport_image (model_set_viewport_image m 1) == 1

#[test]
def test_studio_viewport_pick_selects_the_left_cube : Bool :=
    let m : StudioModel := model_initial in
    match model_doc m {
        Option.none => false,
        Option.some d0 =>
            let d : StudioDocument := d0 in
            match studio_node_at d 0 {
                Option.none => false,
                Option.some n0 =>
                    let n : StudioNode := n0 in
                    let cam : Camera := studio_camera (model_orbit m) 200.0 100.0 in
                    let p : Vec3 := studio_node_translation n in
                    let clip : Vec4 :=
                        mat4_mul_vec4 (camera_view_projection cam) (vec4 p.x p.y p.z 1.0) in
                    let sx : F64 := (clip.x / clip.w * 0.5 + 0.5) * 200.0 in
                    let sy : F64 := (0.5 - clip.y / clip.w * 0.5) * 100.0 in
                    let m2 : StudioModel :=
                        model_of (update m (StudioMsg.pick_viewport sx sy 200.0 100.0)) in
                    model_selected m2 == 0
            }
    }
