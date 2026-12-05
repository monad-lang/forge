// Native tests for the Canopy view. `layout_frame` is pure, so the whole
// element tree can be asserted without a window: the keys a shell routes by,
// the pane order, the plugin card's visibility, and the inspector's text.

use std::list {}
use canopy {
    Frame, Primitive, Drawn, Drawn.key, Drawn.bounds,
    layout_frame, Frame.prims, Frame.aligned
}
use canopy_layout {TextMetrics, Rect}
use forge_studio_core::document {StudioNode}
use lib::model {
    StudioModel, StudioMsg, model_initial, update, selected_node, node_name_text
}
use lib::view {view}

def layout_of (m : StudioModel) : Frame StudioMsg :=
    let metrics : TextMetrics := TextMetrics.monospace 8.0 18.0 in
    let area : Rect := { x := 0.0, y := 0.0, width := 1200.0, height := 800.0 } in
    layout_frame metrics (view m) area

#[terminating]
def has_key (key : String) (ds : List Drawn) : Bool :=
    match ds {
        List.empty => false,
        List.cons d rest =>
            if String.beq (Drawn.key d) key then true else has_key key rest
    }

#[terminating]
def rect_of (key : String) (ds : List Drawn) : Option Rect :=
    match ds {
        List.empty => Option.none,
        List.cons d rest =>
            if String.beq (Drawn.key d) key
            then Option.some (Drawn.bounds d)
            else rect_of key rest
    }

#[terminating]
def has_text (s : String) (ds : List Drawn) : Bool :=
    match ds {
        List.empty => false,
        List.cons d rest =>
            match Drawn.prim d {
                Primitive.text_run _ _ _ t _ => if String.beq t s then true else has_text s rest,
                _ => has_text s rest
            }
    }

#[test]
def test_studio_view_has_all_three_rows : Bool :=
    let m : StudioModel := model_initial in
    has_key "node-0#button" (Frame.prims (layout_of m))
        && has_key "node-1#button" (Frame.prims (layout_of m))
        && has_key "node-2#button" (Frame.prims (layout_of m))

#[test]
def test_studio_view_has_the_three_panes : Bool :=
    let m : StudioModel := model_initial in
    has_key "viewport#card" (Frame.prims (layout_of m))
        && has_key "inspector#card" (Frame.prims (layout_of m))
        && has_key "statusbar#card" (Frame.prims (layout_of m))

#[test]
def test_studio_view_is_layout_aligned : Bool :=
    let m : StudioModel := model_initial in
    Frame.aligned (layout_of m)

#[test]
def test_studio_view_plugin_card_starts_hidden : Bool :=
    let m : StudioModel := model_initial in
    Bool.not (has_key "plugins#card" (Frame.prims (layout_of m)))

#[test]
def test_studio_view_plugin_card_after_toggle : Bool :=
    let m : StudioModel := model_initial in
    let m2 : StudioModel :=
        match update m StudioMsg.toggle_plugins_menu {
            Pair.pair next _ => next
        } in
    has_key "plugins#card" (Frame.prims (layout_of m2))

#[test]
def test_studio_view_inspector_shows_the_selected_node : Bool :=
    let m : StudioModel := model_initial in
    let m2 : StudioModel :=
        match update m (StudioMsg.select 2) {
            Pair.pair next _ => next
        } in
    match selected_node m2 {
        Option.none => false,
        Option.some n0 =>
            let n : StudioNode := n0 in
            has_text (node_name_text n) (Frame.prims (layout_of m2))
    }

#[test]
def test_studio_view_panes_are_ordered : Bool :=
    let m : StudioModel := model_initial in
    match rect_of "viewport#card" (Frame.prims (layout_of m)) {
        Option.none => false,
        Option.some v0 =>
            let v : Rect := v0 in
            match rect_of "inspector#card" (Frame.prims (layout_of m)) {
                Option.none => false,
                Option.some i0 =>
                    let i : Rect := i0 in
                    v.x < i.x
            }
    }

#[terminating]
def prim_of (key : String) (ds : List Drawn) : Option Primitive :=
    match ds {
        List.empty => Option.none,
        List.cons d rest =>
            if String.beq (Drawn.key d) key then Option.some (Drawn.prim d) else prim_of key rest
    }

#[test]
def test_studio_view_has_a_keyed_viewport_image : Bool :=
    let m : StudioModel := model_initial in
    match prim_of "viewport#image" (Frame.prims (layout_of m)) {
        Option.none => false,
        Option.some p => match p {
            Primitive.image _ handle => handle == 0,
            _ => false
        }
    }
