// Forge Studio's native model: the document, selection and plugin state the
// Canopy view renders.
//
// This is the platform-neutral half of the desktop app. It is pure (no
// Canopy, no SDL) so `monad test` can exercise it without a window; the shell
// in `shell.mo` supplies the bytes a path names and folds the resulting
// `StudioFx`. The web app (`motes/forge-studio/src/app.mo`) is the behavioural
// reference: the same fields, the same labels, the same plugin toggle rules.

use std::list {}
use init::copy {Copy}
use forge_core::ecs {entity_id}
use forge_math {Vec3}
use forge_gltf {world_to_glb}
use forge_gltf::jv {Jv}
use forge_studio_core::document {
    StudioDocument, StudioNode, StudioMesh, StudioMaterial,
    studio_document_warnings, studio_document_meshes, studio_document_world,
    studio_document_assets,
    studio_document_materials, studio_node_count, studio_rows, studio_node_at,
    studio_node_index, studio_node_name, studio_node_parent, studio_node_depth,
    studio_node_translation, studio_node_scale, studio_node_mesh, studio_node_material,
    studio_node_entity, studio_node_of_entity, studio_extras_text, studio_summary,
    studio_warnings_text,
    studio_mesh_index, studio_mesh_name, studio_material_index, studio_material_name
}
use forge_studio_core::camera {
    StudioOrbit, studio_orbit_default, studio_orbit_rotate, studio_orbit_pan,
    studio_orbit_zoom, studio_camera, studio_pick
}
use forge_studio_core::registry {
    StudioPlugin, StudioRegistry, StudioPanelSlot, StudioPanelSpec, StudioToolSpec,
    studio_registry_plugins, studio_registry_enabled, studio_registry_active,
    studio_registry_panels, studio_registry_tools, studio_registry_missing,
    studio_registry_enable, studio_registry_disable,
    studio_plugin_name, studio_plugin_version, studio_panel_id, studio_panel_title,
    studio_tool_name
}
use forge_studio_core::sample {
    studio_sample_document, studio_sample_registry
}

// ── The model ────────────────────────────────────────────────────────

/// What the desktop view shows.
///
/// `Copy` for the same reason the web `StudioModel` is: a view reads several
/// fields of the same value, and every field (`Option StudioDocument`,
/// `StudioRegistry`, `String`, `Bool`, `I64`) is `Copy`.
pub struct StudioModel {
    status : String,
    source : String,
    path : String,
    doc : Option StudioDocument,
    registry : StudioRegistry,
    selected : I64,
    plugins_open : Bool,
    error : String,
    notice : String,
    orbit : StudioOrbit,
    viewport_image : I64,
    doc_revision : I64
}

pub instance Copy StudioModel {
    def copy (m : StudioModel) : Pair StudioModel StudioModel := Pair.pair m m
}

/// What the view can ask the app to do.
pub type StudioMsg {
    path_typed (p : String),
    open_path,
    load_sample,
    export_glb,
    select (i : I64),
    toggle_plugin (name : String) (on : Bool),
    toggle_plugins_menu,
    orbit_rotate (dyaw : F64) (dpitch : F64),
    orbit_pan (dx : F64) (dy : F64),
    orbit_zoom (factor : F64),
    pick_viewport (x : F64) (y : F64) (w : F64) (h : F64)
}

/// An effect the shell performs after `update`. The model is pure, so reading
/// a file is an effect and not a step here.
pub type StudioFx {
    load_path (path : String),
    write_glb (path : String) (bytes : List U8)
}

// ── Construction ─────────────────────────────────────────────────────

/// The initial model: the built-in sample, or an error model when the sample
/// itself failed to import.
pub def model_initial : StudioModel :=
    match studio_sample_document {
        Result.err e =>
            { status := "failed", source := "", path := "", doc := Option.none,
              registry := studio_sample_registry, selected := 0 - 1,
              plugins_open := false, error := e, notice := "",
              orbit := studio_orbit_default, viewport_image := 0, doc_revision := 0
              : StudioModel },
        Result.ok d0 =>
            let d : StudioDocument := d0 in
            model_ready d "built-in sample"
    }

/// The sample's model, preserving the plugin choices already made.
pub def model_sample (m : StudioModel) : StudioModel :=
    match studio_sample_document {
        Result.err e => { m with status := "failed", error := e },
        Result.ok d0 =>
            let d : StudioDocument := d0 in
            model_ready_preserving m d "built-in sample"
    }

def model_ready (d : StudioDocument) (source : String) : StudioModel :=
    { status := "ready", source := source, path := "", doc := Option.some d,
      registry := studio_sample_registry, selected := 0 - 1, plugins_open := false,
      error := "", notice := studio_warnings_text d,
      orbit := studio_orbit_default, viewport_image := 0, doc_revision := 0 : StudioModel }

/// A new document keeps the registry and the path field; only the document
/// and selection reset, exactly as the web app's `apply_document` does.
def model_ready_preserving (m : StudioModel) (d : StudioDocument) (source : String)
    : StudioModel :=
    { m with status := "ready", source := source, doc := Option.some d,
             selected := 0 - 1, error := "", notice := studio_warnings_text d,
             doc_revision := m.doc_revision + 1 }

/// Apply a load result. The shell has already read the bytes; this is the
/// pure half, so a bad file changes the model without an effect.
pub def model_loaded (m : StudioModel) (path : String)
    (r : Result String StudioDocument) : StudioModel :=
    match r {
        Result.err e => { m with status := "failed", error := e },
        Result.ok d0 =>
            let d : StudioDocument := d0 in
            { m with path := path, status := "ready", source := path,
                     doc := Option.some d, selected := 0 - 1, error := "",
                     notice := studio_warnings_text d,
                     doc_revision := m.doc_revision + 1 }
    }

/// Report a read/import failure from the shell.
pub def model_failed_load (m : StudioModel) (why : String) : StudioModel :=
    { m with status := "failed", error := why }

/// Where an export writes. `foo.gltf` becomes `foo.glb`, a bare name gets
/// `.glb`, the built-in sample gets `forge-studio-sample.glb`, and an opened
/// `.glb` gets `.export.glb` so the Export button never overwrites the file
/// being viewed (`Path.with_suffix` only appends, giving `foo.gltf.glb`).
pub def glb_output_path (path : String) : String :=
    let p : String := String.trim path in
    let n : I64 := String.length p in
    if String.is_empty p then "forge-studio-sample.glb"
    else if String.ends_with p ".glb"
    then String.concat (String.slice p 0i64 (I64.sub n 4i64)) ".export.glb"
    else if String.ends_with p ".gltf"
    then String.concat (String.slice p 0i64 (I64.sub n 5i64)) ".glb"
    else String.concat p ".glb"

/// Report a successful export in the notice line.
pub def model_exported (m : StudioModel) (path : String) : StudioModel :=
    { m with notice := String.concat "Exported " path, error := "" }

/// Report a failed write in the error line.
pub def model_export_failed (m : StudioModel) (path : String) (why : String) : StudioModel :=
    { m with error := String.concat "cannot write "
        (String.concat path (String.concat ": " why)) }

// ── Update ───────────────────────────────────────────────────────────

def settled (m : StudioModel) : Pair StudioModel (List StudioFx) :=
    Pair.pair m List.empty

/// Fold one message. Pure; the returned effects are the shell's to run.
pub def update (m : StudioModel) (msg : StudioMsg) : Pair StudioModel (List StudioFx) :=
    match msg {
        StudioMsg.path_typed p => settled { m with path := p },
        StudioMsg.open_path =>
            let path : String := String.trim m.path in
            if String.is_empty path
            then settled { m with notice := "Type a .gltf or .glb path first." }
            else Pair.pair
                { m with path := path, error := "", notice := "" }
                (List.cons (StudioFx.load_path path) List.empty),
        StudioMsg.export_glb =>
            match m.doc {
                Option.none => settled { m with notice := "No document to export." },
                Option.some d0 =>
                    let d : StudioDocument := d0 in
                    let out : String := glb_output_path m.path in
                    let bytes : List U8 :=
                        world_to_glb (studio_document_world d) (studio_document_assets d) Jv.jnull in
                    Pair.pair { m with notice := String.concat "Exporting " out }
                        (List.cons (StudioFx.write_glb out bytes) List.empty)
            },
        StudioMsg.load_sample => settled (model_sample m),
        StudioMsg.select i => settled (select_model m i),
        StudioMsg.toggle_plugin name on =>
            settled { m with registry :=
                if on then studio_registry_enable m.registry name
                else studio_registry_disable m.registry name },
        StudioMsg.toggle_plugins_menu =>
            settled { m with plugins_open := Bool.not m.plugins_open },
        StudioMsg.orbit_rotate dyaw dpitch =>
            settled { m with orbit := studio_orbit_rotate m.orbit dyaw dpitch },
        StudioMsg.orbit_pan dx dy =>
            settled { m with orbit := studio_orbit_pan m.orbit dx dy },
        StudioMsg.orbit_zoom factor =>
            settled { m with orbit := studio_orbit_zoom m.orbit factor },
        StudioMsg.pick_viewport x y w h =>
            settled (pick_viewport_model m x y w h)
    }

/// The node under the pane-local pixel, if the ray hits a drawable entity.
def pick_viewport_model (m : StudioModel) (x : F64) (y : F64) (w : F64) (h : F64)
    : StudioModel :=
    match m.doc {
        Option.none => m,
        Option.some d0 =>
            let d : StudioDocument := d0 in
            let cam := studio_camera m.orbit w h in
            let e : I64 :=
                studio_pick (studio_document_world d) (studio_document_assets d) cam w h x y in
            if e < 0
            then m
            else match studio_node_of_entity d (I64.to_u64 e) {
                Option.none => m,
                Option.some i => { m with selected := i }
            }
    }

def select_model (m : StudioModel) (i : I64) : StudioModel :=
    match m.doc {
        Option.none => m,
        Option.some d0 =>
            let d : StudioDocument := d0 in
            match studio_node_at d i {
                Option.some _ => { m with selected := i },
                Option.none => m
            }
    }

// ── Accessors ─────────────────────────────────────────────────────────

pub def model_status (m : StudioModel) : String := m.status
pub def model_source (m : StudioModel) : String := m.source
pub def model_path (m : StudioModel) : String := m.path
pub def model_doc (m : StudioModel) : Option StudioDocument := m.doc
pub def model_registry (m : StudioModel) : StudioRegistry := m.registry
pub def model_selected (m : StudioModel) : I64 := m.selected
pub def model_plugins_open (m : StudioModel) : Bool := m.plugins_open
pub def model_error (m : StudioModel) : String := m.error
pub def model_notice (m : StudioModel) : String := m.notice
pub def model_orbit (m : StudioModel) : StudioOrbit := m.orbit
pub def model_viewport_image (m : StudioModel) : I64 := m.viewport_image

/// Bumped whenever the document changes, so the shell can key its rendered
/// viewport image without comparing the document.
pub def model_doc_revision (m : StudioModel) : I64 := m.doc_revision

/// The shell sets this after it registers the rendered viewport in an
/// `ImageStore`. Pure, so the view stays testable without a window.
pub def model_set_viewport_image (m : StudioModel) (handle : I64) : StudioModel :=
    { m with viewport_image := handle }

// ── Text shaping ─────────────────────────────────────────────────────

/// Indentation for a node at `n` levels deep. The counter counts down, but an
/// `I64` step is not a structural subterm, so `#[partial]` is the honest label.
#[partial]
pub def spaces (n : I64) : String :=
    if n <= 0 then "" else String.concat "  " (spaces (n - 1))

/// `xs` joined by one space; `acc` carries the prefix so the list is walked
/// once.
#[terminating]
pub def join_words (xs : List String) (acc : String) : String :=
    match xs {
        List.empty => acc,
        List.cons x rest =>
            join_words rest
                (if String.is_empty acc then x
                 else String.concat acc (String.concat " " x))
    }

#[terminating]
def map_names (ps : List StudioPlugin) (acc : List String) : List String :=
    match ps {
        List.empty => acc,
        List.cons p rest => map_names rest (List.cons (studio_plugin_name p) acc)
    }

/// `x y z` with each component printed by `F64.to_string`.
pub def fmt3 (v : Vec3) : String :=
    String.concat (F64.to_string v.x)
        (String.concat " "
            (String.concat (F64.to_string v.y) (String.concat " " (F64.to_string v.z))))

#[terminating]
def find_mesh (ms : List StudioMesh) (i : I64) : String :=
    match ms {
        List.empty => "",
        List.cons m rest =>
            if studio_mesh_index m == i then studio_mesh_name m else find_mesh rest i
    }

#[terminating]
def find_material (ms : List StudioMaterial) (i : I64) : String :=
    match ms {
        List.empty => "",
        List.cons m rest =>
            if studio_material_index m == i then studio_material_name m
            else find_material rest i
    }

pub def mesh_label (d : StudioDocument) (i : I64) : String :=
    if i < 0 then "—"
    else
        let n : String := find_mesh (studio_document_meshes d) i in
        if String.is_empty n then String.concat "mesh " (I64.to_string i) else n

pub def material_label (d : StudioDocument) (i : I64) : String :=
    if i < 0 then "—"
    else
        let n : String := find_material (studio_document_materials d) i in
        if String.is_empty n then String.concat "material " (I64.to_string i) else n

/// A node's display name, with the web view's "node" fallback.
pub def node_name_text (n : StudioNode) : String :=
    if String.is_empty (studio_node_name n) then "node" else studio_node_name n

/// The tree row: indentation and name.
pub def node_row_text (n : StudioNode) : String :=
    String.concat (spaces (studio_node_depth n)) (node_name_text n)

pub def node_entity_text (n : StudioNode) : String :=
    U64.to_string (entity_id (studio_node_entity n))

pub def node_parent_text (n : StudioNode) : String :=
    match studio_node_parent n {
        Option.some p => I64.to_string p,
        Option.none => "—"
    }

pub def node_translation_text (n : StudioNode) : String :=
    fmt3 (studio_node_translation n)

pub def node_scale_text (n : StudioNode) : String :=
    fmt3 (studio_node_scale n)

// ── The inspector / status strings the view needs ─────────────────────

pub def summary_text (m : StudioModel) : String :=
    match m.doc {
        Option.none => "",
        Option.some d0 =>
            let d : StudioDocument := d0 in
            studio_summary d
    }

pub def warnings_text (m : StudioModel) : String :=
    match m.doc {
        Option.none => "",
        Option.some d0 =>
            let d : StudioDocument := d0 in
            studio_warnings_text d
    }

pub def node_count_text (m : StudioModel) : String :=
    match m.doc {
        Option.none => "0",
        Option.some d0 =>
            let d : StudioDocument := d0 in
            I64.to_string (studio_node_count d)
    }

/// One line for the centre pane's placeholder: what the document holds.
pub def scene_counts_text (m : StudioModel) : String :=
    match m.doc {
        Option.none => "No document loaded.",
        Option.some d0 =>
            let d : StudioDocument := d0 in
            String.concat_list [
                "Nodes ", I64.to_string (studio_node_count d),
                " · meshes ", I64.to_string (List.length (studio_document_meshes d)),
                " · materials ", I64.to_string (List.length (studio_document_materials d))
            ]
    }

pub def extras_text (m : StudioModel) (i : I64) : String :=
    match m.doc {
        Option.none => "",
        Option.some d0 =>
            let d : StudioDocument := d0 in
            studio_extras_text d i
    }

pub def active_plugin_names (m : StudioModel) : String :=
    join_words (map_names (studio_registry_active m.registry) List.empty) ""

pub def tool_names (m : StudioModel) : String :=
    join_words
        (List.map (fn (t : StudioToolSpec) => studio_tool_name t)
            (studio_registry_tools m.registry))
        ""

/// The right-slot panels, in registry order.
pub def right_panels (m : StudioModel) : List (Pair String StudioPanelSpec) :=
    studio_registry_panels m.registry StudioPanelSlot.studio_panel_right

pub def panel_id (p : Pair String StudioPanelSpec) : String :=
    match p {
        Pair.pair _ spec => studio_panel_id spec
    }

pub def panel_title (p : Pair String StudioPanelSpec) : String :=
    match p {
        Pair.pair _ spec => studio_panel_title spec
    }

pub def plugins (m : StudioModel) : List StudioPlugin :=
    studio_registry_plugins m.registry

pub def plugin_enabled (m : StudioModel) (name : String) : Bool :=
    studio_registry_enabled m.registry name

pub def plugin_line (p : StudioPlugin) : String :=
    String.concat (studio_plugin_name p)
        (String.concat " " (studio_plugin_version p))

pub def registry_missing (m : StudioModel) : List (Pair String (List String)) :=
    studio_registry_missing m.registry

pub def node_rows (m : StudioModel) : List StudioNode :=
    match m.doc {
        Option.none => List.empty,
        Option.some d0 =>
            let d : StudioDocument := d0 in
            studio_rows d
    }

pub def selected_node (m : StudioModel) : Option StudioNode :=
    match m.doc {
        Option.none => Option.none,
        Option.some d0 =>
            let d : StudioDocument := d0 in
            if m.selected < 0 then Option.none else studio_node_at d m.selected
    }
