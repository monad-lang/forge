// The plugin registry: activation, contributions, validation, missing deps.

use lib::{
    StudioPlugin, StudioRegistry, StudioPanelSlot, StudioCapability, StudioToolSpec,
    studio_sample_registry, studio_registry_active, studio_registry_panels,
    studio_registry_tools, studio_registry_tool, studio_registry_disable,
    studio_registry_enable, studio_registry_empty, studio_registry_add,
    studio_registry_missing, studio_scene_info_plugin, studio_plugin
}

#[test]
def test_the_sample_plugin_activates_and_contributes : Bool :=
    let r : StudioRegistry := studio_sample_registry in
    List.length (studio_registry_active r) == 1
        && List.length (studio_registry_panels r StudioPanelSlot.studio_panel_right) == 1
        && List.length (studio_registry_tools r) == 1
        && (match studio_registry_tool r "scene_summary" {
                Option.some _ => true,
                Option.none => false
            })

#[test]
def test_disabling_removes_the_panel_and_tool : Bool :=
    let r : StudioRegistry := studio_registry_disable studio_sample_registry "studio.scene-info" in
    List.length (studio_registry_active r) == 0
        && List.length (studio_registry_panels r StudioPanelSlot.studio_panel_right) == 0
        && List.length (studio_registry_tools r) == 0

#[test]
def test_reenabling_restores_it : Bool :=
    let off : StudioRegistry := studio_registry_disable studio_sample_registry "studio.scene-info" in
    let on : StudioRegistry := studio_registry_enable off "studio.scene-info" in
    List.length (studio_registry_active on) == 1

#[test]
def test_a_duplicate_name_is_refused : Bool :=
    match studio_registry_add studio_sample_registry studio_scene_info_plugin {
        Result.err _ => true,
        Result.ok _ => false
    }

#[test]
def test_an_unmet_require_is_reported : Bool :=
    let caps : List StudioCapability := List.empty in
    let tools : List StudioToolSpec := List.empty in
    let p : StudioPlugin :=
        studio_plugin "studio.extra" "0.1.0" ["studio.nope"] List.empty caps List.empty tools in
    match studio_registry_add (studio_registry_empty ["studio.scene"]) p {
        Result.err _ => false,
        Result.ok r0 =>
            let r : StudioRegistry := studio_registry_enable r0 "studio.extra" in
            List.length (studio_registry_active r) == 0
                && List.length (studio_registry_missing r) == 1
    }
