// Forge Studio's native view, in Canopy's `Element` vocabulary.
//
// The model is `lib::model`; this file only decides how it looks. The web
// app's fixed CSS grid maps to a fixed three-pane `row`: a tree, a centre
// placeholder for the deferred 3D viewport, and an inspector. Everything that
// is a control is a `canopy_widgets` builder, so the theme paints it and the
// widget router gives it hover/press/focus.
//
// Canopy has no floating popover, so the plugin manager is a card in the
// right-hand pane rather than the web app's absolutely-positioned overlay.

use std::list {}
use canopy {Element, Align, Edges, Length, Size, Color}
use canopy_theme {Theme, Theme.text, Theme.muted, Theme.accent, dark_of}
use canopy_widgets {
    button, card, heading, scroll, text_input_sized
}
use forge_studio_core::document {
    StudioDocument, StudioNode, studio_node_index, studio_node_depth,
    studio_node_mesh, studio_node_material
}
use forge_studio_core::registry {
    StudioPanelSpec, StudioPlugin, studio_plugin_name, studio_panel_id, studio_panel_title
}
use lib::model {
    StudioModel, StudioMsg,
    model_doc, model_status, model_source, model_path, model_selected,
    model_plugins_open, model_error, model_notice, model_viewport_image,
    node_rows, node_row_text, node_name_text, node_entity_text, node_parent_text,
    node_translation_text, node_scale_text, node_count_text, scene_counts_text,
    mesh_label, material_label, extras_text, summary_text, warnings_text,
    active_plugin_names, tool_names, right_panels,
    plugins, plugin_enabled, plugin_line, registry_missing, selected_node, join_words
}

// ── Small pieces ──────────────────────────────────────────────────────

/// The theme this view is built in. The shell paints with the same value, so
/// text and chrome cannot disagree if the theme is changed.
pub def studio_theme (u : Unit) : Theme := dark_of unit

/// An element that occupies no space and draws nothing. Canopy elements are
/// values, so "no plugin card" is a zero-size `canvas` rather than a branch
/// that changes the tree's shape for the router.
def hidden {Msg : Type} : Element Msg :=
    Element.canvas (Length.fixed 0.0) (Length.fixed 0.0)
        (fn (_s : Size) => List.empty)

/// A key/value inspector line: a fixed label column and the value.
def kv {Msg : Type} (k : String) (v : String) (muted : Color) (ink : Color) : Element Msg :=
    Element.row 8.0 Align.align_center [
        Element.container Edges.zero (Length.fixed 96.0) (Length.shrink)
            (Element.text k 13.0 muted),
        Element.text v 13.0 ink
    ]

/// A tree row: indentation and name, marked when selected, and always the same
/// key so a probe or a test can name it (`node-<i>#button`).
def node_row (m : StudioModel) (n : StudioNode) (t : Theme) : Element StudioMsg :=
    let i : I64 := studio_node_index n in
    let raw : String := node_row_text n in
    let label : String := if model_selected m == i then String.concat "> " raw else raw in
    let id : String := String.concat "node-" (I64.to_string i) in
    button t id label 13.0 (Length.fill) (StudioMsg.select i)

// ── The three panes ───────────────────────────────────────────────────

def toolbar (m : StudioModel) (t : Theme) : Element StudioMsg :=
    let ink : Color := Theme.text t in
    let muted : Color := Theme.muted t in
    Element.row 8.0 Align.align_center [
        Element.text "Forge Studio" 18.0 ink,
        Element.text "Path" 12.0 muted,
        text_input_sized t "path" (model_path m) 14.0 (Length.fixed 360.0)
            StudioMsg.path_typed,
        button t "open" "Open" 14.0 (Length.fixed 76.0) StudioMsg.open_path,
        button t "sample" "Sample" 14.0 (Length.fixed 86.0) StudioMsg.load_sample,
        button t "plugins" "Plugins" 14.0 (Length.fixed 90.0)
            StudioMsg.toggle_plugins_menu,
        button t "export" "Export .glb" 14.0 (Length.fixed 110.0) StudioMsg.export_glb,
        Element.text (model_source m) 12.0 muted
    ]

def tree (m : StudioModel) (t : Theme) : Element StudioMsg :=
    let rows : List (Element StudioMsg) :=
        List.map (fn (n : StudioNode) => node_row m n t) (node_rows m) in
    let content : Element StudioMsg :=
        match rows {
            List.empty => Element.text "No document loaded." 13.0 (Theme.muted t),
            List.cons head tail => Element.column 2.0 Align.align_start (List.cons head tail)
        } in
    scroll "tree-scroll"
        (Element.container (Edges.all 4.0) (Length.fill) (Length.shrink) content)

def center (m : StudioModel) (t : Theme) : Element StudioMsg :=
    let ink : Color := Theme.text t in
    let muted : Color := Theme.muted t in
    let header : Element StudioMsg :=
        Element.row 10.0 Align.align_center [
            heading "Viewport" ink,
            Element.text (scene_counts_text m) 13.0 muted
        ] in
    let body : Element StudioMsg :=
        match model_doc m {
            Option.none => Element.text "No document loaded." 14.0 muted,
            Option.some _ =>
                // Handle 0 draws canopy's placeholder block for the first
                // layout pass; the shell rasterizes and rebuilds with the real
                // handle before the frame is shown.
                Element.keyed "viewport#image"
                    (Element.image (Length.fill) (Length.fill) (model_viewport_image m))
        } in
    let status : List (Element StudioMsg) :=
        if String.is_empty (model_error m)
        then
            if String.is_empty (model_notice m)
            then List.empty
            else List.cons
                (Element.text (String.concat "Notice: " (model_notice m)) 13.0
                    (Theme.accent t))
                List.empty
        else List.cons
            (Element.text (String.concat "Error: " (model_error m)) 13.0
                (Color.rgb 232i64 120i64 120i64))
            List.empty in
    Element.keyed "viewport#card"
        (Element.container (Edges.all 8.0) (Length.fill) (Length.fill)
            (Element.column 6.0 Align.stretch (List.append [header, body] status)))

def inspector_node (m : StudioModel) (d : StudioDocument) (t : Theme) : Element StudioMsg :=
    let ink : Color := Theme.text t in
    let muted : Color := Theme.muted t in
    match selected_node m {
        Option.none => Element.text "Select a node in the tree." 13.0 muted,
        Option.some n0 =>
            let n : StudioNode := n0 in
            let i : I64 := studio_node_index n in
            let extras : String := extras_text m i in
            let base : List (Element StudioMsg) := [
                heading (node_name_text n) ink,
                kv "glTF index" (I64.to_string i) muted ink,
                kv "entity" (node_entity_text n) muted ink,
                kv "parent" (node_parent_text n) muted ink,
                kv "depth" (I64.to_string (studio_node_depth n)) muted ink,
                kv "translation" (node_translation_text n) muted ink,
                kv "scale" (node_scale_text n) muted ink,
                kv "mesh" (mesh_label d (studio_node_mesh n)) muted ink,
                kv "material" (material_label d (studio_node_material n)) muted ink
            ] in
            if String.is_empty extras
            then Element.column 4.0 Align.align_start base
            else Element.column 4.0 Align.align_start
                (List.append base
                    [ heading "Extras" ink,
                      Element.text extras 12.0 muted ])
    }

def scene_info (m : StudioModel) (t : Theme) : Element StudioMsg :=
    let ink : Color := Theme.text t in
    let muted : Color := Theme.muted t in
    let warnings : String := warnings_text m in
    let wtext : String := if String.is_empty warnings then "none" else warnings in
    let active : String := active_plugin_names m in
    let rows : List (Element StudioMsg) := [
        heading "Scene info" ink,
        kv "summary" (summary_text m) muted ink,
        kv "source" (model_source m) muted ink,
        kv "warnings" wtext muted ink
    ] in
    let rows2 : List (Element StudioMsg) :=
        if String.is_empty active then rows
        else List.append rows
            [ Element.text (String.concat "active: " active) 12.0 muted ] in
    card "scene-info" (Element.column 4.0 Align.align_start rows2)

def panel_view (m : StudioModel) (p : Pair String StudioPanelSpec) (t : Theme)
    : Element StudioMsg :=
    match p {
        Pair.pair _ spec0 =>
            let spec : StudioPanelSpec := spec0 in
            let id : String := studio_panel_id spec in
            let title : String := studio_panel_title spec in
            if id == "scene-info"
            then scene_info m t
            else card (String.concat "panel-" id) (Element.text title 13.0 (Theme.text t))
    }

def missing_line {Msg : Type} (p : Pair String (List String)) (t : Theme)
    : Element Msg :=
    match p {
        Pair.pair name miss =>
            Element.text
                (String.concat name (String.concat " needs " (join_words miss "")))
                12.0 (Theme.muted t)
    }

def plugin_row (m : StudioModel) (p : StudioPlugin) (t : Theme) : Element StudioMsg :=
    let name : String := studio_plugin_name p in
    let on : Bool := plugin_enabled m name in
    Element.row 8.0 Align.align_center [
        Element.text (plugin_line p) 13.0 (Theme.text t),
        button t (String.concat "plugin-" name) (if on then "Disable" else "Enable")
            13.0 (Length.fixed 90.0)
            (StudioMsg.toggle_plugin name (Bool.not on))
    ]

def plugins_card (m : StudioModel) (t : Theme) : Element StudioMsg :=
    if Bool.not (model_plugins_open m)
    then hidden
    else
        let ink : Color := Theme.text t in
        let rows : List (Element StudioMsg) :=
            List.map (fn (p : StudioPlugin) => plugin_row m p t) (plugins m) in
        let missing : List (Element StudioMsg) :=
            List.map (fn (p : Pair String (List String)) => missing_line p t)
                (registry_missing m) in
        card "plugins"
            (Element.column 4.0 Align.align_start
                (List.append (List.cons (heading "Plugins" ink) rows) missing))

def inspector (m : StudioModel) (t : Theme) : Element StudioMsg :=
    let body : Element StudioMsg :=
        match model_doc m {
            Option.none =>
                card "inspector" (Element.text "No document loaded." 13.0 (Theme.muted t)),
            Option.some d0 =>
                let d : StudioDocument := d0 in
                card "inspector" (inspector_node m d t)
        } in
    let panels : List (Element StudioMsg) :=
        List.map (fn (p : Pair String StudioPanelSpec) => panel_view m p t) (right_panels m) in
    scroll "inspector-scroll"
        (Element.column 8.0 Align.align_start
            (List.append (List.cons body panels) [ plugins_card m t ]))

def status_bar (m : StudioModel) (t : Theme) : Element StudioMsg :=
    let muted : Color := Theme.muted t in
    Element.keyed "statusbar#card"
        (Element.styled "card"
            (Element.container (Edges.all 4.0) (Length.fill) (Length.fill)
                (Element.row 14.0 Align.align_center [
                    Element.text (model_status m) 12.0 muted,
                    Element.text (String.concat "nodes " (node_count_text m)) 12.0 muted,
                    Element.text
                        (String.concat "selected " (I64.to_string (model_selected m)))
                        12.0 muted,
                    Element.text (String.concat "plugins " (active_plugin_names m)) 12.0 muted,
                    Element.text (String.concat "tools " (tool_names m)) 12.0 muted,
                    Element.text (warnings_text m) 12.0 muted
                ])))

// ── The whole view ────────────────────────────────────────────────────

pub def view (m : StudioModel) : Element StudioMsg :=
    let t : Theme := studio_theme unit in
    Element.column 0.0 Align.stretch [
        Element.container Edges.zero (Length.fill) (Length.fixed 52.0)
            (Element.container (Edges.all 6.0) (Length.fill) (Length.fill) (toolbar m t)),
        Element.container Edges.zero (Length.fill) (Length.fill)
            (Element.row 0.0 Align.stretch [
                Element.container (Edges.all 4.0) (Length.fixed 280.0) (Length.fill)
                    (tree m t),
                Element.container (Edges.all 8.0) (Length.fill) (Length.fill)
                    (center m t),
                Element.container (Edges.all 4.0) (Length.fixed 320.0) (Length.fill)
                    (inspector m t)
            ]),
        Element.container Edges.zero (Length.fill) (Length.fixed 30.0)
            (status_bar m t)
    ]
