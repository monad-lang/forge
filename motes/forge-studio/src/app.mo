// Forge Studio's web view: an Oak program over a `StudioDocument`.
//
// The document/model/plugin logic is native (`forge_studio_core`); this file
// is only the browser glue: a stable canvas, an orbit/pan/zoom camera, a
// click-to-select ray, the hierarchy/inspector chrome and one plugin panel.
// The sample document is loaded synchronously (it is built by the core), so
// the viewer draws on its first frame; a URL load is a framed fetch.

use std::derive {}
use std::buf {Buf}
use init::copy {Copy}
use init::clone {Clone}
use web_wasm::types {Node, RequestId}
use web_wasm::dom {Dom.query}
use web_wasm::fetch {Fetch.begin, Fetch.poll, Fetch.status, Fetch.get_bytes}
use web_wasm::console {Console.log}
use oak {WebEvent, ListenerFlags, HandlerResult, Subscription}
use oak::typed {Oak.Node}
use oak::elements {
    Html.attr, Html.button, Html.canvas, Html.class_, Html.div, Html.id_, Html.input, Html.li,
    Html.placeholder, Html.span, Html.strong, Html.style, Html.text, Html.type_, Html.ul,
    Html.value_, Html.h1, Html.h2, Html.a, Html.href
}
use oak::events {
    Html.on, Html.on_click, Html.on_click_with, Html.on_input, Html.on_pointerdown,
    Html.on_pointerup, Html.on_pointermove, Html.on_pointerleave, Html.on_wheel
}
use oak::app {Command, Host, OakProgram, Program.with_subs}
use oak {OakCommand}
use oak_wasm::program {Runtime.mount, Runtime.dispatch, Runtime.tick}
use forge_core::ecs {World, empty_world, entity_id}
use forge_math {Vec3, vec3, f64_clamp}
use forge_render {Assets, Camera, FramePlan, camera_screen_ray, color}
use forge_webgl {
    WebGlRenderer, webgl_attach, webgl_submit, webgl_resize, webgl_client_size, Size2,
    size_width, size_height, webgl_set_assets
}
use forge_app {
    App, app_new, app_assets, app_frame_viewed, app_plan, app_set_assets,
    app_set_initial_world, app_set_clear_color, CameraRig, camera_rig, rig_camera,
    AppFrame, frame_world,
    Orbit, orbit_new, orbit_rig, orbit_eye, orbit_distance, world_orbit_opt, world_camera_rig,
    app_add_orbit_nav_camera,
    input_empty, input_apply, input_end_frame, input_key_down, input_key_up,
    input_focus_lost, input_pointer_down, input_pointer_up, input_pointer_move, input_pointer_leave,
    input_wheel, input_wheel_pixels, world_pick
}
use forge_app::input {Input, InputEvent}
use forge_studio_core::document {
    StudioDocument, StudioNode, StudioMesh, StudioMaterial,
    studio_document_assets, studio_document_world,
    studio_document_source, studio_document_warnings, studio_document_meshes,
    studio_document_materials, studio_node_count, studio_rows, studio_node_at,
    studio_node_index, studio_node_name, studio_node_parent, studio_node_depth,
    studio_node_translation, studio_node_scale, studio_node_mesh, studio_node_material,
    studio_node_entity, studio_node_of_entity, studio_extras_text, studio_summary,
    studio_warnings_text, studio_mesh_index, studio_mesh_name, studio_material_index,
    studio_material_name
}
use forge_gltf {gltf_read_buf, world_to_glb, b64_encode}
use forge_gltf::gltf {GltfIn}
use forge_gltf::jv {Jv}
use forge_studio_core::importer {studio_document_of_import}
use forge_studio_core::registry {
    StudioPlugin, StudioRegistry, StudioPanelSlot, StudioPanelSpec, StudioToolSpec,
    studio_registry_enabled, studio_registry_plugins, studio_registry_active,
    studio_registry_panels, studio_registry_tools, studio_registry_missing,
    studio_registry_enable, studio_registry_disable,
    studio_plugin_name, studio_plugin_version, studio_panel_id, studio_panel_title,
    studio_tool_name
}
use forge_studio_core::sample {
    studio_sample_document, studio_sample_registry, studio_scene_info_plugin
}

/// `RequestId` is affine at this pin; the model holds one across frames.
pub instance Copy RequestId {
    def copy (r : RequestId) : Pair RequestId RequestId := Pair.pair r r
}

// ── The model ───────────────────────────────────────────────────────

pub struct StudioModel {
    status : String,
    source : String,
    url : String,
    doc : Option StudioDocument,
    registry : StudioRegistry,
    selected : I64,
    app : App,
    rig : CameraRig,
    world : World,
    input : Input,
    renderer : Option WebGlRenderer,
    pending : Option RequestId,
    setting_up : Bool,
    typing : Bool,
    plugins_open : Bool,
    vw : F64,
    vh : F64,
    last_ms : F64,
    error : String,
    notice : String,
    /// The `data:model/gltf-binary;base64,...` link the Export button builds,
    /// or `""` before an export (and after a new document is applied).
    export_href : String
}

pub instance Copy StudioModel {
    def copy (m : StudioModel) : Pair StudioModel StudioModel := Pair.pair m m
}

pub def start_orbit : Orbit := orbit_new (vec3 0.0 0.5 0.0) 0.8 0.35 6.0 0.9

def app_of_document (d : StudioDocument) : App :=
    app_set_clear_color
        (app_set_initial_world
            (app_set_assets
                (app_add_orbit_nav_camera app_new start_orbit)
                (studio_document_assets d))
            (studio_document_world d))
        (color 0.08 0.09 0.12 1.0)

def model_initial : StudioModel :=
    match studio_sample_document {
        Result.err e =>
            { status := "failed", source := "", url := "", doc := Option.none,
              registry := studio_sample_registry, selected := 0 - 1, app := app_new,
              rig := orbit_rig start_orbit, world := empty_world, input := input_empty,
              renderer := Option.none, pending := Option.none, setting_up := false,
              typing := false, plugins_open := false, vw := 1.0, vh := 1.0,
              last_ms := 0.0 - 1.0, error := e, notice := "", export_href := "" : StudioModel },
        Result.ok d0 =>
            let d : StudioDocument := d0 in
            { status := "ready", source := studio_document_source d, url := "",
              doc := Option.some d, registry := studio_sample_registry, selected := 0 - 1,
              app := app_of_document d, rig := orbit_rig start_orbit,
              world := studio_document_world d, input := input_empty,
              renderer := Option.none, pending := Option.none, setting_up := false,
              typing := false, plugins_open := false, vw := 1.0, vh := 1.0,
              last_ms := 0.0 - 1.0, error := "", notice := "", export_href := "" : StudioModel }
    }

/// The tick program's init value: never used, so keep it cheap.
def model_blank : StudioModel :=
    { status := "", source := "", url := "", doc := Option.none,
      registry := studio_sample_registry, selected := 0 - 1, app := app_new,
      rig := orbit_rig start_orbit, world := empty_world, input := input_empty,
      renderer := Option.none, pending := Option.none, setting_up := false,
      typing := false, plugins_open := false, vw := 1.0, vh := 1.0,
      last_ms := 0.0 - 1.0, error := "", notice := "", export_href := "" : StudioModel }

// ── Messages and effects ────────────────────────────────────────────

pub type StudioMsg {
    frame (t : F64),
    ready (r : WebGlRenderer),
    failed (e : String),
    rendered (world : World) (vw : F64) (vh : F64),
    url_typed (u : String),
    load_url,
    load_sample,
    fetch_started (req : RequestId),
    fetched (status : I64) (result : Result String GltfIn),
    export_glb,
    select (i : I64),
    click (x : F64) (y : F64),
    pointer (kind : String) (x : F64) (y : F64) (button : I64),
    wheel (dy : F64) (mode : I64),
    key (code : String) (down : Bool),
    typing (on : Bool),
    blur,
    toggle_plugin (name : String) (on : Bool),
    toggle_plugins_menu,
    noop
}

pub type StudioFx {
    setup (assets : Assets),
    set_assets (r : WebGlRenderer) (assets : Assets),
    step (r : WebGlRenderer) (a : App) (rig : CameraRig) (world : World) (input : Input)
        (dt : F64),
    fetch_begin (url : String),
    fetch_poll (req : RequestId)
}

// ── Small helpers ───────────────────────────────────────────────────

def settled (m : StudioModel) : Pair StudioModel (OakCommand StudioFx StudioMsg) :=
    Pair.pair m Command.none

def view_of (rig : CameraRig) (world : World) (vw : F64) (vh : F64) : Camera :=
    let r : CameraRig := world_camera_rig world rig in
    rig_camera r vw vh

#[terminating]
def spaces (n : I64) : String :=
    if n <= 0 then "" else String.concat "  " (spaces (n - 1))

#[terminating]
def join_words (xs : List String) (acc : String) : String :=
    match xs {
        List.empty => acc,
        List.cons x rest =>
            join_words rest (if String.is_empty acc then x else String.concat acc (String.concat " " x))
    }

#[terminating]
def map_names (ps : List StudioPlugin) (acc : List String) : List String :=
    match ps {
        List.empty => acc,
        List.cons p rest => map_names rest (List.cons (studio_plugin_name p) acc)
    }

def fmt3 (v : Vec3) : String :=
    String.concat (F64.to_string v.x)
        (String.concat " " (String.concat (F64.to_string v.y) (String.concat " " (F64.to_string v.z))))

#[terminating]
def find_mesh (ms : List StudioMesh) (i : I64) : String :=
    match ms {
        List.empty => "",
        List.cons m rest => if studio_mesh_index m == i then studio_mesh_name m else find_mesh rest i
    }

#[terminating]
def find_material (ms : List StudioMaterial) (i : I64) : String :=
    match ms {
        List.empty => "",
        List.cons m rest =>
            if studio_material_index m == i then studio_material_name m else find_material rest i
    }

def mesh_label (d : StudioDocument) (i : I64) : String :=
    if i < 0 then "—"
    else
        let n : String := find_mesh (studio_document_meshes d) i in
        if String.is_empty n then String.concat "mesh " (I64.to_string i) else n

def material_label (d : StudioDocument) (i : I64) : String :=
    if i < 0 then "—"
    else
        let n : String := find_material (studio_document_materials d) i in
        if String.is_empty n then String.concat "material " (I64.to_string i) else n

def selected_orbit (m : StudioModel) : Orbit :=
    match world_orbit_opt m.world {
        Option.some o => o,
        Option.none => start_orbit
    }

// ── Updates ─────────────────────────────────────────────────────────

def with_renderer (m : StudioModel) (r : WebGlRenderer) : StudioModel :=
    { m with renderer := Option.some r, setting_up := false, status := "ready" }

def apply_document (m : StudioModel) (d : StudioDocument) (source : String) : StudioModel :=
    let a : App := app_of_document d in
    let warnings : String := studio_warnings_text d in
    { m with doc := Option.some d, app := a, world := studio_document_world d,
      rig := orbit_rig start_orbit, selected := 0 - 1, status := "ready", source := source,
      pending := Option.none, error := "", notice := warnings, export_href := "" }

def fetched (m : StudioModel) (status : I64) (result : Result String GltfIn)
    : Pair StudioModel (OakCommand StudioFx StudioMsg) :=
    if status < 0
    then settled { m with pending := Option.none, status := "failed",
                   error := "the fetch failed (network error or CORS)" }
    else if status == 200
    then
        match result {
            Result.err e =>
                settled { m with pending := Option.none, status := "failed", error := e },
            Result.ok g =>
                match studio_document_of_import m.url g {
                    Result.err e =>
                        settled { m with pending := Option.none, status := "failed", error := e },
                    Result.ok d0 =>
                        let d : StudioDocument := d0 in
                        let m2 : StudioModel := apply_document m d m.url in
                        match m2.renderer {
                            Option.none => settled m2,
                            Option.some r =>
                                Pair.pair m2
                                    (Command.perform (StudioFx.set_assets r (studio_document_assets d)))
                        }
                }
        }
    else settled { m with pending := Option.none, status := "failed",
                   error := String.concat "HTTP " (I64.to_string status) }

def pick (m : StudioModel) (x : F64) (y : F64) : StudioModel :=
    let cam : Camera := view_of m.rig m.world m.vw m.vh in
    let id : I64 :=
        match camera_screen_ray cam m.vw m.vh x y {
            Option.none => 0 - 1,
            Option.some r => world_pick m.world (app_assets m.app) r
        } in
    if id < 0
    then { m with selected := 0 - 1 }
    else
        match m.doc {
            Option.none => { m with selected := 0 - 1 },
            Option.some d =>
                match studio_node_of_entity d (I64.to_u64 id) {
                    Option.some i => { m with selected := i },
                    Option.none => { m with selected := 0 - 1 }
                }
        }

def pointer_model (m : StudioModel) (kind : String) (x : F64) (y : F64) (button : I64)
    : StudioModel :=
    let ev : InputEvent :=
        if kind == "down" then input_pointer_down button x y
        else if kind == "up" then input_pointer_up button x y
        else if kind == "leave" then input_pointer_leave
        else input_pointer_move x y in
    { m with input := input_apply m.input ev }

/// Focusing the URL field takes the keyboard away from the camera; release
/// every held key and button so a drag that predates the focus stops.
def typing_model (m : StudioModel) (on : Bool) : StudioModel :=
    if on
    then { m with typing := true, input := input_apply m.input input_focus_lost }
    else { m with typing := false }

def key_model (m : StudioModel) (code : String) (down : Bool) : StudioModel :=
    // A key pressed while the URL field has focus belongs to the field, but
    // its `keyup` must still clear the game's held-key state (the press that
    // started a camera move may predate the focus).
    if m.typing && down then m
    else
        let ev : InputEvent := if down then input_key_down code else input_key_up code in
        { m with input := input_apply m.input ev }

def on_frame (m : StudioModel) (t : F64) : Pair StudioModel (OakCommand StudioFx StudioMsg) :=
    let polls : List (OakCommand StudioFx StudioMsg) :=
        match m.pending {
            Option.none => List.empty,
            Option.some req => [Command.after_render (StudioFx.fetch_poll req)]
        } in
    if m.last_ms < 0.0
    then
        match m.renderer {
            Option.none =>
                if m.setting_up
                then Pair.pair { m with last_ms := t } (Command.batch polls)
                else
                    Pair.pair { m with setting_up := true, last_ms := t }
                        (Command.batch (List.append polls
                            [Command.after_render (StudioFx.setup (app_assets m.app))])),
            Option.some r0 =>
                let r : WebGlRenderer := r0 in
                Pair.pair { m with last_ms := t }
                    (Command.batch (List.append polls
                        [Command.after_render (StudioFx.step r m.app m.rig m.world m.input 0.0)]))
        }
    else
        let dt : F64 := f64_clamp 0.0 0.05 ((t - m.last_ms) / 1000.0) in
        match m.renderer {
            Option.none =>
                if m.setting_up
                then Pair.pair { m with last_ms := t } (Command.batch polls)
                else
                    Pair.pair { m with setting_up := true, last_ms := t }
                        (Command.batch (List.append polls
                            [Command.after_render (StudioFx.setup (app_assets m.app))])),
            Option.some r0 =>
                let r : WebGlRenderer := r0 in
                match m.doc {
                    Option.none => Pair.pair { m with last_ms := t } (Command.batch polls),
                    Option.some _ =>
                        Pair.pair { m with last_ms := t }
                            (Command.batch (List.append polls
                                [Command.after_render
                                    (StudioFx.step r m.app m.rig m.world m.input dt)]))
                }
        }

def update (m : StudioModel) (msg : StudioMsg)
    : Pair StudioModel (OakCommand StudioFx StudioMsg) :=
    match msg {
        StudioMsg.frame t => on_frame m t,
        StudioMsg.ready r => settled (with_renderer m r),
        // Keep `setting_up` set: a failed setup must not retry every frame
        // (a missing WebGL context is not going to appear).
        StudioMsg.failed e => settled { m with status := "failed", error := e },
        StudioMsg.rendered world vw vh =>
            settled { m with world := world, vw := vw, vh := vh,
                      input := input_end_frame m.input },
        StudioMsg.url_typed u => settled { m with url := u },
        StudioMsg.load_url =>
            if String.is_empty (String.trim m.url)
            then settled { m with notice := "Type a glTF/GLB URL first." }
            else Pair.pair { m with status := "loading", error := "", notice := "" }
                    (Command.perform (StudioFx.fetch_begin m.url)),
        StudioMsg.load_sample =>
            match studio_sample_document {
                Result.err e => settled { m with status := "failed", error := e },
                Result.ok d0 =>
                    let d : StudioDocument := d0 in
                    let m2 : StudioModel := apply_document m d "built-in sample" in
                    match m2.renderer {
                        Option.none => settled m2,
                        Option.some r => Pair.pair m2
                            (Command.perform (StudioFx.set_assets r (studio_document_assets d)))
                    }
            },
        StudioMsg.fetch_started req => settled { m with pending := Option.some req },
        StudioMsg.fetched status result => fetched m status result,
        StudioMsg.export_glb =>
            match m.doc {
                Option.none => settled { m with notice := "No document to export." },
                Option.some d0 =>
                    let d : StudioDocument := d0 in
                    let bytes : List U8 :=
                        world_to_glb (studio_document_world d) (studio_document_assets d) Jv.jnull in
                    settled { m with export_href :=
                        String.concat "data:model/gltf-binary;base64," (b64_encode bytes) }
            },
        StudioMsg.select i =>
            (match m.doc {
                Option.none => settled m,
                Option.some d =>
                    match studio_node_at d i {
                        Option.some _ => settled { m with selected := i },
                        Option.none => settled m
                    }
            }),
        StudioMsg.click x y => settled (pick m x y),
        StudioMsg.pointer kind x y button => settled (pointer_model m kind x y button),
        StudioMsg.wheel dy mode =>
            settled { m with input := input_apply m.input (input_wheel (input_wheel_pixels dy mode)) },
        StudioMsg.key code down => settled (key_model m code down),
        StudioMsg.typing on => settled (typing_model m on),
        StudioMsg.blur => settled { m with input := input_apply m.input input_focus_lost },
        StudioMsg.toggle_plugin name on =>
            settled { m with registry :=
                if on then studio_registry_enable m.registry name
                else studio_registry_disable m.registry name },
        StudioMsg.toggle_plugins_menu => settled { m with plugins_open := Bool.not m.plugins_open },
        StudioMsg.noop => settled m
    }

// ── The pure frame effects ──────────────────────────────────────────

def setup_effect (assets : Assets) : IO (Option StudioMsg) := do {
    let canvas <- Dom.query "#studio-view";
    let r <- webgl_attach canvas assets;
    match r {
        Result.err e =>
            match Clone.clone e {
                Pair.pair e_log e_msg => do {
                    let _ <- Console.log (String.concat "forge-studio: " e_log);
                    IO.pure (Option.some (StudioMsg.failed e_msg))
                }
            },
        Result.ok r0 =>
            let r1 : WebGlRenderer := r0 in
            IO.pure (Option.some (StudioMsg.ready r1))
    }
}

def set_assets_effect (r : WebGlRenderer) (assets : Assets) : IO (Option StudioMsg) := do {
    let _ <- webgl_set_assets r assets;
    IO.pure Option.none
}

def step_effect (r : WebGlRenderer) (a : App) (rig : CameraRig) (world : World)
    (input : Input) (dt : F64) : IO (Option StudioMsg) := do {
    let _ <- webgl_resize r;
    let size <- webgl_client_size r;
    let f : AppFrame :=
        app_frame_viewed a world input dt
            (fn (w : World) => view_of rig w (size_width size) (size_height size));
    let plan : FramePlan := app_plan a f;
    let _ <- webgl_submit r plan;
    IO.pure (Option.some (StudioMsg.rendered (frame_world f)
        (size_width size) (size_height size)))
}

def fetch_begin_effect (url : String) : IO (Option StudioMsg) := do {
    let req <- Fetch.begin url 0i64 "";
    IO.pure (Option.some (StudioMsg.fetch_started req))
}

def fetch_poll_effect (req : RequestId) : IO (Option StudioMsg) := do {
    let state <- Fetch.poll req;
    if state == 0i64 then IO.pure Option.none
    else if Bool.not (state == 1i64)
    then IO.pure (Option.some (StudioMsg.fetched (0i64 - 1i64)
        (Result.err "the fetch failed (network error or CORS)")))
    else do {
        let status <- Fetch.status req;
        let got <- Fetch.get_bytes req;
        match got {
            Option.none =>
                IO.pure (Option.some (StudioMsg.fetched status
                    (Result.err "the fetch produced no body"))),
            Option.some bb => do {
                let b <- Buf.of_bytebuf bb;
                IO.pure (Option.some (StudioMsg.fetched status (gltf_read_buf (Shared.of b))))
            }
        }
    }
}

def run_fx (fx : StudioFx) : IO (Option StudioMsg) :=
    match fx {
        StudioFx.setup assets => setup_effect assets,
        StudioFx.set_assets r assets => set_assets_effect r assets,
        StudioFx.step r a rig world input dt => step_effect r a rig world input dt,
        StudioFx.fetch_begin url => fetch_begin_effect url,
        StudioFx.fetch_poll req => fetch_poll_effect req
    }

// ── Event helpers ───────────────────────────────────────────────────

// A touch drag turns the camera, like the game's touch look: the orbit-nav
// camera orbits on the secondary button, so a finger reports that button
// (a tap still selects).
def pointer_msg (kind : String) ({ offset_x, offset_y, button, pointer_type, .. } : WebEvent)
    : StudioMsg :=
    let b : I64 := if pointer_type == "touch" then 2 else button in
    StudioMsg.pointer kind offset_x offset_y b

def click_msg ({ offset_x, offset_y, .. } : WebEvent) : StudioMsg :=
    StudioMsg.click offset_x offset_y

def wheel_msg ({ delta_y, delta_mode, .. } : WebEvent) : StudioMsg :=
    StudioMsg.wheel delta_y delta_mode

// ── View ────────────────────────────────────────────────────────────

def studio_css : String :=
    String.concat_list [
        "#studio{position:fixed;inset:0;display:grid;grid-template-columns:260px 1fr 300px;grid-template-rows:44px 1fr 26px;background:#14171f;color:#d8dbe2;font:13px/1.45 system-ui,sans-serif}",
        "#studio-toolbar{grid-column:1/4;display:flex;gap:8px;align-items:center;padding:6px 10px;background:#1b1f2a;border-bottom:1px solid #2b3140}",
        "#studio-toolbar strong{margin-right:8px}",
        "#studio-url{flex:1;max-width:520px;background:#0f1219;color:#d8dbe2;border:1px solid #333b4d;border-radius:4px;padding:4px 6px}",
        "#studio button{background:#273044;color:#d8dbe2;border:1px solid #3a465e;border-radius:4px;padding:4px 9px;cursor:pointer}",
        "#studio-tree{grid-column:1;grid-row:2;overflow:auto;border-right:1px solid #2b3140;padding:6px}",
        "#studio-tree ul{list-style:none;margin:0;padding:0}",
        ".studio-row{padding:2px 4px;border-radius:3px;cursor:pointer;white-space:nowrap}",
        ".studio-row:hover{background:#232a38}",
        ".studio-row.selected{background:#2d4b7a}",
        "#viewport{grid-column:2;grid-row:2;position:relative;min-width:0;min-height:0}",
        "#studio-view{display:block;width:100%;height:100%;touch-action:none;outline:none}",
        "#studio-inspector{grid-column:3;grid-row:2;overflow:auto;border-left:1px solid #2b3140;padding:8px}",
        "#studio-inspector h1,#studio-inspector h2{font-size:13px;margin:6px 0}",
        ".studio-kv{display:flex;justify-content:space-between;gap:10px;padding:1px 0;border-bottom:1px solid #1d222d}",
        ".studio-kv span:first-child{color:#8b95a7}",
        "#studio-statusbar{grid-column:1/4;grid-row:3;display:flex;gap:14px;align-items:center;padding:2px 10px;background:#1b1f2a;border-top:1px solid #2b3140;font-size:12px;color:#9aa4b5;overflow:hidden}",
        "#studio-error{position:absolute;left:12px;top:12px;padding:4px 8px;background:#3a1d1d;border:1px solid #6b3030;border-radius:4px;color:#ff9a9a}",
        "#studio-notice{position:absolute;left:12px;top:44px;padding:4px 8px;background:#2a2416;border:1px solid #5c4c22;border-radius:4px;color:#e8c76a}",
        "#studio-loading{position:absolute;left:12px;top:12px;padding:4px 8px;background:#1b1f2a;border:1px solid #2b3140;border-radius:4px}",
        "#studio-plugins{position:fixed;right:12px;top:52px;width:300px;background:#1b1f2a;border:1px solid #2b3140;border-radius:6px;padding:10px;z-index:5}",
        "#studio-plugins ul{list-style:none;margin:4px 0;padding:0}",
        "#studio-plugins li{display:flex;justify-content:space-between;align-items:center;gap:8px;padding:3px 0}",
        "#panel-scene-info{margin-top:10px;padding-top:8px;border-top:1px solid #2b3140}",
        ".studio-hidden{display:none}"
    ]

def kv (k : String) (v : String) : Oak.Node StudioMsg :=
    Html.div [Html.class_ ["studio-kv"]]
        [Html.span List.empty [Html.text k], Html.span List.empty [Html.text v]]

def node_row (m : StudioModel) (n : StudioNode) : Oak.Node StudioMsg :=
    let i : I64 := studio_node_index n in
    let name : String := if String.is_empty (studio_node_name n) then "node" else studio_node_name n in
    let sel : String := if m.selected == i then "studio-row selected" else "studio-row" in
    Html.li [ Html.id_ (String.concat "node-" (I64.to_string i)), Html.class_ [sel],
              Html.attr "data-depth" (I64.to_string (studio_node_depth n)),
              Html.on_click (StudioMsg.select i) ]
        [Html.text (String.concat (spaces (studio_node_depth n)) name)]

def tree_view (m : StudioModel) : Oak.Node StudioMsg :=
    match m.doc {
        Option.none => Html.div [Html.class_ ["studio-hidden"]] List.empty,
        Option.some d => Html.ul List.empty (List.map (fn (n : StudioNode) => node_row m n) (studio_rows d))
    }

def inspector_node (m : StudioModel) (d : StudioDocument) : Oak.Node StudioMsg :=
    if m.selected < 0
    then Html.div List.empty [Html.text "Select a node in the tree or the viewport."]
    else
        match studio_node_at d m.selected {
            Option.none => Html.div List.empty [Html.text "Select a node."],
            Option.some n0 =>
                let n : StudioNode := n0 in
                Html.div List.empty
                    [ Html.h1 List.empty [Html.text (if String.is_empty (studio_node_name n) then "node" else studio_node_name n)],
                      kv "glTF index" (I64.to_string (studio_node_index n)),
                      kv "entity" (U64.to_string (entity_id (studio_node_entity n))),
                      kv "parent" (match studio_node_parent n {
                          Option.some p => I64.to_string p,
                          Option.none => "—"
                      }),
                      kv "depth" (I64.to_string (studio_node_depth n)),
                      kv "translation" (fmt3 (studio_node_translation n)),
                      kv "scale" (fmt3 (studio_node_scale n)),
                      kv "mesh" (mesh_label d (studio_node_mesh n)),
                      kv "material" (material_label d (studio_node_material n)),
                      (if String.is_empty (studio_extras_text d (studio_node_index n))
                       then Html.div [Html.class_ ["studio-hidden"]] List.empty
                       else Html.div List.empty
                           [Html.h2 List.empty [Html.text "Extras"],
                            Html.div List.empty [Html.text (studio_extras_text d (studio_node_index n))]])
                    ]
        }

def scene_info_panel (m : StudioModel) (d : StudioDocument) : Oak.Node StudioMsg :=
    let tools : String := join_words (List.map (fn (p : StudioPlugin) => studio_plugin_name p) (studio_registry_active m.registry)) "" in
    Html.div [Html.id_ "panel-scene-info", Html.class_ ["forge-panel"]]
        [ Html.h2 List.empty [Html.text "Scene info"],
          kv "summary" (studio_summary d),
          kv "source" m.source,
          kv "warnings" (if List.length (studio_document_warnings d) == 0 then "none" else studio_warnings_text d),
          (if String.is_empty tools
           then Html.span [Html.class_ ["studio-hidden"]] List.empty
           else Html.div List.empty [Html.text (String.concat "active: " tools)]) ]

def panel_view (m : StudioModel) (d : StudioDocument) (p : Pair String StudioPanelSpec)
    : Oak.Node StudioMsg :=
    match p {
        Pair.pair _name spec0 =>
            let spec : StudioPanelSpec := spec0 in
            if studio_panel_id spec == "scene-info"
            then scene_info_panel m d
            else Html.div [Html.id_ (String.concat "panel-" (studio_panel_id spec))]
                     [Html.text (studio_panel_title spec)]
    }

def plugin_panels (m : StudioModel) : Oak.Node StudioMsg :=
    match m.doc {
        Option.none => Html.div [Html.class_ ["studio-hidden"]] List.empty,
        Option.some d =>
            Html.div List.empty
                (List.map (fn (p : Pair String StudioPanelSpec) => panel_view m d p)
                    (studio_registry_panels m.registry StudioPanelSlot.studio_panel_right))
    }

def plugin_row (m : StudioModel) (p : StudioPlugin) : Oak.Node StudioMsg :=
    let name : String := studio_plugin_name p in
    let on : Bool := studio_registry_enabled m.registry name in
    Html.li List.empty
        [ Html.span List.empty [Html.text (String.concat name (String.concat " " (studio_plugin_version p)))],
          Html.button [Html.id_ (String.concat "plugin-toggle-" name),
                       Html.on_click (StudioMsg.toggle_plugin name (Bool.not on))]
              [Html.text (if on then "Disable" else "Enable")] ]

def plugins_popover (m : StudioModel) : Oak.Node StudioMsg :=
    if Bool.not m.plugins_open
    then Html.div [Html.class_ ["studio-hidden"]] List.empty
    else
        let missing : List (Pair String (List String)) := studio_registry_missing m.registry in
        Html.div [Html.id_ "studio-plugins"]
            (List.append
                [Html.h2 List.empty [Html.text "Plugins"],
                 Html.ul List.empty
                    (List.map (fn (p : StudioPlugin) => plugin_row m p)
                        (studio_registry_plugins m.registry))]
                (List.map (fn (p : Pair String (List String)) =>
                    match p {
                        Pair.pair name miss =>
                            Html.div List.empty [Html.text (String.concat name
                                (String.concat " needs " (join_words miss "")))]
                    }) missing))

def toolbar (m : StudioModel) : Oak.Node StudioMsg :=
    Html.div [Html.id_ "studio-toolbar"]
        [ Html.strong List.empty [Html.text "Forge Studio"],
          Html.input [ Html.id_ "studio-url", Html.type_ "text",
                       Html.placeholder "glTF/GLB URL (e.g. /level.gltf)",
                       Html.value_ m.url,
                       Html.on_input (fn (u : String) => StudioMsg.url_typed u),
                       Html.on "focus" ListenerFlags.none (fn (_e : WebEvent) => HandlerResult.msg (StudioMsg.typing true)),
                       Html.on "blur" ListenerFlags.none (fn (_e : WebEvent) => HandlerResult.msg (StudioMsg.typing false)) ],
          Html.button [Html.id_ "studio-load", Html.on_click StudioMsg.load_url] [Html.text "Load"],
          Html.button [Html.id_ "studio-sample", Html.on_click StudioMsg.load_sample] [Html.text "Sample"],
          Html.button [Html.id_ "studio-plugins-toggle", Html.on_click StudioMsg.toggle_plugins_menu] [Html.text "Plugins"],
          Html.button [Html.id_ "studio-export", Html.on_click StudioMsg.export_glb] [Html.text "Export .glb"],
          (if String.is_empty m.export_href
           then Html.span [Html.class_ ["studio-hidden"]] List.empty
           else Html.a [ Html.id_ "studio-export-link", Html.href m.export_href,
                         Html.attr "download" "forge-studio.glb" ]
                [Html.text "Download .glb"]),
          Html.span List.empty [Html.text (if String.is_empty m.source then "" else m.source)] ]

def viewport (m : StudioModel) : Oak.Node StudioMsg :=
    Html.div [Html.id_ "viewport"]
        [ Html.canvas [ Html.id_ "studio-view", Html.attr "tabindex" "0",
              Html.on_pointerdown (pointer_msg "down"),
              Html.on_pointerup (pointer_msg "up"),
              Html.on_pointermove (pointer_msg "move"),
              Html.on_pointerleave (StudioMsg.pointer "leave" 0.0 0.0 0),
              Html.on_click_with click_msg,
              Html.on "contextmenu" ({ prevent_default := true })
                  (fn (_e : WebEvent) => HandlerResult.prevent StudioMsg.noop),
              Html.on "wheel" ({ prevent_default := true })
                  (fn (e : WebEvent) => HandlerResult.prevent (wheel_msg e)) ] List.empty,
          (if m.status == "loading"
           then Html.div [Html.id_ "studio-loading"] [Html.text "Loading…"]
           else Html.div [Html.class_ ["studio-hidden"]] List.empty),
          (if String.is_empty m.error
           then Html.div [Html.class_ ["studio-hidden"]] List.empty
           else Html.div [Html.id_ "studio-error"] [Html.text m.error]),
          (if String.is_empty m.notice
           then Html.div [Html.class_ ["studio-hidden"]] List.empty
           else Html.div [Html.id_ "studio-notice"] [Html.text m.notice]) ]

def statusbar (m : StudioModel) : Oak.Node StudioMsg :=
    let o : Orbit := selected_orbit m in
    let count : String :=
        match m.doc {
            Option.none => "0",
            Option.some d => I64.to_string (studio_node_count d)
        } in
    let warnings : String :=
        match m.doc {
            Option.none => "",
            Option.some d => studio_warnings_text d
        } in
    let active_names : String :=
        join_words (map_names (studio_registry_active m.registry) List.empty) "" in
    let tool_list : String :=
        join_words (List.map (fn (t : StudioToolSpec) => studio_tool_name t)
            (studio_registry_tools m.registry)) "" in
    Html.div [Html.id_ "studio-statusbar"]
        [ Html.span [Html.id_ "studio-status"] [Html.text m.status],
          Html.span [Html.id_ "studio-node-count"] [Html.text count],
          Html.span [Html.id_ "studio-selected"] [Html.text (I64.to_string m.selected)],
          Html.span [Html.id_ "studio-camera", Html.attr "data-eye" (fmt3 (orbit_eye o)),
                     Html.attr "data-distance" (F64.to_string (orbit_distance o))] List.empty,
          Html.span [Html.id_ "studio-active-plugins"] [Html.text active_names],
          Html.span [Html.id_ "studio-tools"] [Html.text tool_list],
          Html.span [Html.id_ "studio-warnings"] [Html.text warnings] ]

def view (m : StudioModel) : Oak.Node StudioMsg :=
    Html.div [Html.id_ "studio"]
        [ Html.style List.empty studio_css,
          toolbar m,
          Html.div [Html.id_ "studio-tree"] [tree_view m],
          viewport m,
          Html.div [Html.id_ "studio-inspector"]
              [ (match m.doc {
                    Option.none => Html.div List.empty [Html.text "Loading the sample…"],
                    Option.some d => inspector_node m d
                }),
                plugin_panels m ],
          statusbar m,
          plugins_popover m ]

def subscriptions (_m : StudioModel) : List (Subscription StudioMsg) :=
    [ Subscription.animation_frame (fn (e : WebEvent) => StudioMsg.frame e.time_stamp),
      Subscription.window "keydown" (fn (e : WebEvent) => StudioMsg.key e.code true),
      Subscription.window "keyup" (fn (e : WebEvent) => StudioMsg.key e.code false),
      Subscription.window "blur" (fn (_e : WebEvent) => StudioMsg.blur) ]

def studio_host : Host IO StudioFx StudioMsg := Host.host run_fx

pub def studio_program : OakProgram StudioModel StudioMsg StudioFx :=
    Program.with_subs model_initial update view subscriptions

def studio_tick_program : OakProgram StudioModel StudioMsg StudioFx :=
    Program.with_subs model_blank update view subscriptions

pub def studio_mount : IO Unit := Runtime.mount studio_program

pub def studio_dispatch (handler : I64) : IO Unit := Runtime.dispatch handler

pub def studio_tick : IO Unit := Runtime.tick studio_tick_program studio_host
