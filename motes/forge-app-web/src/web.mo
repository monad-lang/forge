// forge-app on the web: the browser host, as an OAK program.
//
// This module is web-only (it reaches `web_wasm`, `oak`, `oak_wasm` and
// forge-webgl) and is NOT re-exported from `lib.mo`, so the native test
// binary never links browser externs. A web game uses exactly two modules:
// `forge_app` (build the `App`) and `forge_app::web` (run it). Its bin
// holds the three thunks the web loader calls:
//
//     #[export "c"]
//     def oak_mount : IO Unit := web_mount my_app my_rig coop_hooks
//
//     #[export "c"]
//     def oak_dispatch_event (handler : I64) : IO Unit := web_dispatch handler
//
//     #[export "c"]
//     def oak_tick : IO Unit := web_tick
//
//     def main : IO Unit := IO.pure unit
//
// `oak_tick` takes no app: the mounted model is in oak's state, and passing
// the app would rebuild it (and its level) on every frame (Monad is strict).
//
// Oak owns the page: the view renders the canvas (`#forge`, kept at a stable
// position so its GL context survives), the HUD panels and -- on a touch
// screen -- the on-screen controls, all as `Oak.Node`s. Input arrives as
// messages (window key subscriptions, canvas pointer/wheel handlers, touch
// buttons) and is folded into forge `Input`. Frames arrive on the
// animation-frame subscription; `update` answers each with a
// `Command.after_render` effect that fits the canvas, steps the app and
// submits the plan, so the drawing happens after the patch.
//
// The state between messages is the model (oak keeps it; forge no longer
// uses `Keep`, whose slot oak_wasm owns).
//
// One effect-driven frame:
//   resize the drawing buffer -> the rig's camera for the new aspect ->
//   `app_frame_viewed` -> `app_plan` -> `webgl_submit`.
// A click picks: the cursor's offset in the canvas -> `camera_screen_ray`
// -> `pick_entity` against the last stepped world (what is on screen).

use std::derive {}

use forge_gltf {b64_encode}
use std::parse {Parse.i64}
use init::copy {Copy}
use web_wasm::types {Node}
use web_wasm::dom {Dom.query}
use web_wasm::window {Window.origin, Window.navigate}
use web_wasm::fetch {Fetch.begin, Fetch.begin_with, Fetch.poll, Fetch.status, Fetch.read, Fetch.get_bytes}
use init::shared {Shared}
use std::bytebuf {ByteBuf, ByteBuf.length_own, ByteBuf.to_list_own, ByteBuf.free_own}
use web_wasm::storage {Storage.get, Storage.set}
use web_wasm::types {WebSocket, RequestId}
use web_wasm::websocket {WebSocket.connect, WebSocket.next, WebSocket.send}
use web_wasm::media {Media.matches}
use web_wasm::console {Console.log}
use oak {WebEvent, ListenerFlags, HandlerResult, Subscription}
use oak::typed {Oak.Node}
use oak::elements {
    Html.attr, Html.button, Html.canvas, Html.class_, Html.div, Html.id_, Html.input, Html.kbd,
    Html.placeholder, Html.span, Html.style, Html.style_attr, Html.text, Html.type_, Html.value_,
    Html.h1, Html.h2, Html.strong, Html.a, Html.textarea, Html.details, Html.summary
}
use oak::events {
    Html.on, Html.on_click, Html.on_click_with, Html.on_input, Html.on_pointerdown,
    Html.on_pointerup, Html.on_pointermove, Html.on_pointerleave, Html.on_pointercancel,
    Html.on_submit_prevent, Html.on_wheel
}
use oak::app {Command, Host, OakProgram, Program.with_subs}
use oak {OakCommand}
use oak_wasm::program {Runtime.mount, Runtime.dispatch, Runtime.tick}
use oak_ui::theme {Ui.Theme}
use oak_ui::css {Ui.stylesheet_auto}
use oak_ui::layout {Ui.row}
use forge_core::ecs {World, Entity, entity_id, empty_world}
use forge_math {v3_zero}
use forge_render {Camera, FramePlan, Picked, camera_screen_ray, pick_entity}
use forge_render {Assets}
use forge_online::api {
    path_ws_ticket, path_me, path_providers, path_logout, provider_start_path,
    error_message_decode
}
use forge_online::identity {
    Provider, provider_name, provider_of, provider_label, Whoami, whoami_decode, whoami_identity, whoami_csrf,
    identity_display, providers_info_decode, providers_list, ProvidersInfo, providers_client_name, providers_scope
}
use atproto_oauth::client_metadata {Atp.ClientConfig}
use atproto_oauth::oauth {Atp.Session}
use atproto_web::machine {Atp.State}
use lib::signin {SignIn, sign_in_action, offered_providers, autopilot_allowed}
use lib::online {
    AtpTurn, AtpNext, turn_state, turn_next, online_config, online_begin, online_step, online_finish_if_callback,
    online_busy, online_idle, online_clean_url, Xchg, xchg_idle, xchg_begin, xchg_step, xchg_stage, xchg_request, xchg_note
}
use forge_online::net {NetMsg, WireIntent, net_encode, wire_neutral, wire_intent, coop_protocol, role_host, role_guest}
use web_event::websocket {WsEvent, WsData, WsData.text_of}
use json::json {Json, Json.parse, Json.get_object, Json.object_get, Json.get_str}
use forge_webgl {
    WebGlRenderer, webgl_attach, webgl_submit, webgl_resize, webgl_client_size, Size2,
    size_width, size_height, webgl_set_shadow_cap
}
use forge_app::app {
    App, CameraRig, AppFrame, frame_world, app_initial_world, app_assets, app_set_assets,
    app_frame_viewed, app_plan, app_new, camera_rig, rig_camera
}
use forge_app::orbit {world_camera_rig}
use forge_app::hud {Hud, world_hud, hud_lookup}
use forge_app::stick {stick_radius, knob_of, StickOut, stick_value, stick_out_x, stick_out_y, stick_out_engaged}
use forge_app::pace {Pace, pace, pace_step, pace_dt, pace_acc}
use forge_app::pick {world_pick}
use forge_app::coop {
    CoopRole, Coop, coop_new, coop_role, coop_url, coop_notice, coop_state, coop_guest_intent,
    is_solo, is_host, is_guest, display_code, peer_gone, tick, state_due, intent_due, sent,
    received, with_code, with_url, with_notice, failed, hello, create_msg, join_msg,
    bad_code_notice, end_session, coop_protocol_name, socket_url, state_line,
    CoopHooks, coop_hooks_none, coop_state_text_of, coop_apply_state_text,
    coop_set_guest_intent, coop_clear_guest, coop_intent_of_input, coop_level_names, coop_select_level, coop_export_level, coop_put_level, coop_level_index,
    coop_put_level_glb, coop_put_models, coop_put_index, coop_level_file
}
use forge_app::input {
    Input, InputEvent, input_empty, input_apply, input_end_frame,
    input_key_down, input_key_up, input_pointer_move, input_pointer_down, input_pointer_up,
    input_pointer_leave, input_wheel, input_focus_lost, input_wheel_pixels, input_stick, input_look
}

// `RequestId` names an entry in the browser's fetch table. A poll reads it
// once per frame, and the model holds it across the frames in between, so
// sharing the id is a bit copy. `web_wasm` does not declare this instance at
// the pin.
pub instance Copy RequestId {
    def copy (r : RequestId) : Pair RequestId RequestId := Pair.pair r r
}

// ── Model ───────────────────────────────────────────────────────────

/// Everything the page keeps between messages. `Copy` by identity (it holds
/// persistent values and GL handles; a duplicate shares).
pub struct WebModel {
    app : App,
    rig : CameraRig,
    world : World,
    input : Input,
    last_ms : F64,
    /// GameTime accumulated since the last simulation step (`lib::pace`).
    acc : F64,
    renderer : Option WebGlRenderer,
    status : String,
    picked : I64,
    vw : F64,
    vh : F64,
    touch : Bool,
    setting_up : Bool,
    /// Did the first renderer setup already queue the page's content fetches?
    /// A setup re-run after the model library arrives must not fetch again.
    page_fetched : Bool,
    /// The model library arrived while `setup` was still in flight: when the
    /// renderer answers, drop it and set up again with the new assets (rather
    /// than racing two setups).
    reupload : Bool,
    /// Has the model library fetch settled (arrived or failed)? Play waits for
    /// it so a level never starts with placeholder heroes; a page with no
    /// levels (the demo) starts settled.
    models_settled : Bool,
    /// Play was pressed before the models settled: start as soon as they do
    /// (or as soon as the fetch fails).
    play_waiting : Bool,
    knob_x : F64,
    knob_y : F64,
    held : List String,
    /// The pointer that owns the touch stick; -1 when none.
    stick_id : I64,
    /// The combined oak_ui + forge stylesheet, built once at mount.
    css : String,
    /// Co-op: this page's role and what the peer sent. Solo by default, so a
    /// page that never opens the panel behaves exactly as before.
    coop : Coop,
    /// What only the game can answer (its state frame, its own intent).
    hooks : CoopHooks,
    /// The in-flight ticket request. A browser `fetch` resolves between
    /// frames, so this is a state machine across ticks -- polling it inside
    /// one effect spins and exhausts the wasm heap.
    ticket_req : Option RequestId,
    /// The live socket, once one is open. Held here rather than driven by
    /// `Subscription.websocket`: oak applies subscriptions only at MOUNT, so a
    /// socket a player asks for later has to be opened here and drained per
    /// frame.
    socket : Option WebSocket,
    /// Did the player ask to HOST? Both intents open the same socket, and the
    /// relay needs `create` for one and `join <code>` for the other, so the
    /// choice has to survive the ticket round trip.
    wants_host : Bool,
    /// The touch stick's centre (where the thumb landed, stick-zone pixels)
    /// and its dead-zone hysteresis state (`lib::stick`).
    stick_ox : F64,
    stick_oy : F64,
    stick_on : Bool,
    /// The touch RUN toggle.
    run_on : Bool,
    /// The touch camera drag: the pointer that owns it (-1 none) and where
    /// it last was.
    look_id : I64,
    look_x : F64,
    look_y : F64,
    /// Is a text field focused? Keys then type, they do not play.
    typing : Bool,
    /// `screen_start`, `screen_play` or `screen_menu`.
    screen : I64,
    /// The start screen's chosen level (0-based).
    level_pick : I64,
    /// The account: `me_checking`, `me_signed_in`, `me_signed_out` or
    /// `me_offline` (no broker), the display name and the CSRF token a
    /// sign-out must present.
    me_state : I64,
    me_name : String,
    csrf : String,
    /// The sign-in providers the broker offers (by `provider_name`).
    providers : List String,
    /// In-flight requests by kind ("me", "providers", "logout"), polled one
    /// step per frame like the ticket.
    pending : List (Pair String RequestId),
    /// Level files: the URL and pasted text the start screen's "Load level"
    /// takes, its last message, and the menu's prepared download (a data
    /// URI, built only when asked for: it is the whole level).
    import_url : String,
    import_text : String,
    import_note : String,
    export_href : String,
    /// Shipped level files already asked for (by campaign index). One file
    /// is fetched and parsed when its level is picked, not all at mount: six
    /// parses in one tick grew the wasm heap past 240 MiB before the
    /// collector could run.
    level_asked : List I64,
    /// atproto sign-in (`lib::online`): the login machine, the broker
    /// exchange, the handle form and its message, and the client's name and
    /// scope as `/api/providers` advertises them.
    atp : Atp.State,
    xchg : Xchg,
    atp_form : Bool,
    atp_handle : String,
    atp_note : String,
    atp_name : String,
    atp_scope : String,
    /// The autopilot is offered only on a page served from this machine
    /// (`lib::signin::autopilot_allowed`); elsewhere AUTO is not drawn and
    /// `P` never reaches the game.
    auto_ok : Bool,
    /// The sign card the player closed (its title); cleared when no sign is
    /// near any more, so walking back opens it again.
    sign_closed : String,
    /// Sound: a counter that changes whenever a step produced sound events
    /// (the page's audio bridge watches it), and the two switches (kept in
    /// localStorage).
    audio_seq : I64,
    sound_on : Bool,
    music_on : Bool
}

/// The page's screens.
pub def screen_start : I64 := 0

pub def screen_play : I64 := 1

pub def screen_menu : I64 := 2

/// The account states.
pub def me_checking : I64 := 0

pub def me_signed_in : I64 := 1

pub def me_signed_out : I64 := 2

pub def me_offline : I64 := 3

pub instance Copy WebModel {
    def copy (m : WebModel) : Pair WebModel WebModel := Pair.pair m m
}

def model_new_with (a : App) (rig : CameraRig) (css : String) (hooks : CoopHooks) : WebModel :=
    { app := a, rig := rig, world := app_initial_world a, input := input_empty,
      last_ms := 0.0 - 1.0, acc := 0.0, renderer := Option.none, status := "", picked := 0 - 1,
      vw := 1.0, vh := 1.0, touch := false, setting_up := false, page_fetched := false,
      reupload := false,
      models_settled := List.length (coop_level_names hooks (app_initial_world a)) == 0,
      play_waiting := false, knob_x := 0.0, knob_y := 0.0,
      held := List.empty, stick_id := 0 - 1, css := css, coop := coop_new,
      hooks := hooks, ticket_req := Option.none, socket := Option.none,
      wants_host := false, stick_ox := 0.0, stick_oy := 0.0, stick_on := false, run_on := false,
      look_id := 0 - 1, look_x := 0.0, look_y := 0.0, typing := false,
      // A page whose game names no levels (the engine demo) has nothing to
      // choose: it starts playing, with no sign-in request.
      screen := (if List.length (coop_level_names hooks (app_initial_world a)) > 0 then screen_start else screen_play),
      level_pick := 0, me_state := me_checking, me_name := "", csrf := "",
      providers := List.empty, pending := List.empty,
      import_url := "", import_text := "", import_note := "", export_href := "", level_asked := [0],
      atp := online_idle, xchg := xchg_idle, atp_form := false, atp_handle := "", atp_note := "",
      atp_name := "", atp_scope := "", auto_ok := false, sign_closed := "", audio_seq := 0,
      sound_on := true, music_on := true : WebModel }

/// The mounted model. The stylesheet is static (two fixed themes), so it is
/// built here, once, rather than in `view` on every render.
def model_new (a : App) (rig : CameraRig) (hooks : CoopHooks) : WebModel :=
    model_new_with a rig
        (String.concat (Ui.stylesheet_auto Ui.Theme.light Ui.Theme.dark) forge_css) hooks

/// The tick's program needs an init value it never uses (the mounted model
/// is in oak's state; `Runtime.tick` reads only update/view/subscriptions).
/// Keep it cheap: no app or level construction.
def model_blank : WebModel :=
    model_new_with app_new (camera_rig v3_zero v3_zero 1.0) "" coop_hooks_none

// ── Messages ────────────────────────────────────────────────────────

/// What the page sends itself.
pub type WebMsg {
    frame (t : F64),
    ready (r : WebGlRenderer) (touch : Bool) (auto_ok : Bool),
    failed (e : String),
    stepped (world : World) (vw : F64) (vh : F64),
    key (code : String) (down : Bool),
    pointer (kind : String) (x : F64) (y : F64) (button : I64),
    wheel (dy : F64) (mode : I64),
    /// The touch stick: a press (which takes ownership, by pointer id), a
    /// move from the owning pointer, and its release.
    stick_start (id : I64) (x : F64) (y : F64),
    stick (id : I64) (x : F64) (y : F64),
    stick_release (id : I64),
    touch_key (code : String) (down : Bool),
    release,
    click (x : F64) (y : F64),
    window_blur,
    /// The socket delivered `text` (a `WsEvent` already unwrapped).
    net (text : String),
    /// The socket opened: say hello.
    net_open,
    /// The socket closed or failed, with the reason to show.
    net_closed (reason : String),
    /// The ticket request began (the id the fetch is polled by).
    ticket_started (req : RequestId),
    /// The socket object is ready to store (from the effect).
    socket_opened (w : WebSocket),
    /// The ticket came back: `url` is the socket URL (`""` for a refusal),
    /// and `reason` says why the refusal happened ("" on success).
    coop_ticket (url : String) (reason : String),
    /// The ticket request is still pending: poll it again next frame.
    poll_again,
    /// The player wants to host.
    coop_host,
    /// The player typed in the join field.
    coop_code (code : String),
    /// The player submitted the code they typed.
    coop_join,
    /// The player left deliberately.
    coop_leave,
    /// The RUN toggle.
    run_toggle,
    /// A one-frame key tap (menu buttons: restart, next).
    tap (code : String),
    /// A touch camera drag on the canvas: press, move, release (by pointer).
    look_start (id : I64) (x : F64) (y : F64),
    look_move (id : I64) (x : F64) (y : F64),
    look_end (id : I64),
    /// A text field gained or lost focus.
    typing (on : Bool),
    /// The page went to the background (or came back): let go of everything.
    page_hidden,
    /// The start screen and the menu.
    pick_level (i : I64),
    play,
    /// Menu actions: close the menu and tap a key the game reads next step.
    menu_restart,
    menu_pilot,
    menu_next,
    /// The sign card's OK.
    sign_close (title : String),
    /// The menu's sound and music switches; the stored settings at mount.
    toggle_sound,
    toggle_music,
    audio_prefs (sound : Bool) (music : Bool),
    open_menu,
    close_menu,
    quit_to_start,
    host_from_start,
    join_from_start,
    sign_in (provider : String),
    sign_out,
    /// atproto: the handle field, Continue, and one step of each machine.
    atp_handle_typed (handle : String),
    atp_go,
    atp_turn (turn : AtpTurn),
    xchg_turn (x : Xchg),
    /// Level files: the menu's export, and the start screen's load by URL or
    /// from pasted text.
    export_level,
    import_url_typed (url : String),
    import_text_typed (text : String),
    import_from_url,
    import_from_text,
    /// A request of `kind` started, or finished with `status` and `body`
    /// (status 0: the request failed outright).
    fetch_started (kind : String) (req : RequestId),
    fetched (kind : String) (status : I64) (body : String),
    /// A shipped level file arrived: its bytes (a `.glb`), for the level at
    /// index `i` (the kind is `level:<i>`).
    fetched_bytes (kind : String) (status : I64) (bytes : List U8),
    noop
}

// ── Effects ─────────────────────────────────────────────────────────

/// What the page asks the host to do. Everything IO lives here; `update`
/// and `view` stay pure.
pub type WebFx {
    setup (app : App),
    step (r : WebGlRenderer) (app : App) (rig : CameraRig) (world : World) (input : Input) (dt : F64),
    /// Ask the broker for a single-use socket ticket (`/api/ws-ticket`).
    ticket,
    /// Open the co-op socket at `url`.
    open_socket (url : String),
    /// Send `text` on `w`. A send has nothing to report: a failure shows up as
    /// the socket's own close on the next drain.
    send_text (w : WebSocket) (text : String),
    /// Take one queued frame off `w`.
    pump (w : WebSocket),
    /// One poll of the ticket request `r`.
    poll_ticket (r : RequestId),
    /// Start a same-origin request of `kind` for `path` (`method` 0 GET,
    /// 1 POST), with the CSRF header when `csrf` is not empty.
    fetch_begin (kind : String) (path : String) (method : I64) (csrf : String),
    /// One poll of request `r` of `kind`.
    fetch_poll (kind : String) (r : RequestId),
    /// Leave the page for `path` on this origin (a sign-in redirect).
    navigate (path : String),
    /// Leave the page for an absolute URL (the player's atproto server).
    navigate_url (url : String),
    /// atproto: begin, step and (at mount) finish the login; begin and step
    /// the broker exchange; tidy the address bar after the callback.
    atp_begin (cfg : Atp.ClientConfig) (handle : String),
    atp_step (st : Atp.State),
    atp_finish (cfg : Atp.ClientConfig),
    xchg_begin (session : Atp.Session),
    xchg_step (x : Xchg),
    clean_url,
    /// Keep a setting in localStorage; read the sound settings at mount.
    store_pref (key : String) (value : String),
    load_prefs
}

// ── Touch stick ─────────────────────────────────────────────────────

/// The stick's direction math lives in the native `lib::stick` module (with
/// its own tests); this file keeps the model update and the event glue.

// ── Event helpers ──
//
// A lambda parameter is affine, so a handler that reads two fields of the
// event cannot be a `fn (e : WebEvent) =>` inline: these named defs take the
// event last and are partially applied in the view.

def pointer_msg (kind : String) ({ offset_x, offset_y, button, .. } : WebEvent) : WebMsg :=
    WebMsg.pointer kind offset_x offset_y button

def click_msg ({ offset_x, offset_y, .. } : WebEvent) : WebMsg := WebMsg.click offset_x offset_y

def wheel_msg ({ delta_y, delta_mode, .. } : WebEvent) : WebMsg := WebMsg.wheel delta_y delta_mode

def stick_start_msg ({ offset_x, offset_y, pointer_id, .. } : WebEvent) : WebMsg :=
    WebMsg.stick_start pointer_id offset_x offset_y

def stick_move_msg ({ offset_x, offset_y, pointer_id, .. } : WebEvent) : WebMsg :=
    WebMsg.stick pointer_id offset_x offset_y

def stick_release_msg ({ pointer_id, .. } : WebEvent) : WebMsg :=
    WebMsg.stick_release pointer_id

/// A touch on the canvas turns the camera; a mouse keeps its old meaning
/// (pointer events into `Input`: right-drag, picking).
def canvas_down_msg ({ offset_x, offset_y, button, pointer_id, pointer_type, .. } : WebEvent) : WebMsg :=
    if pointer_type == "touch" then WebMsg.look_start pointer_id offset_x offset_y
    else WebMsg.pointer "down" offset_x offset_y button

def canvas_move_msg ({ offset_x, offset_y, button, pointer_id, pointer_type, .. } : WebEvent) : WebMsg :=
    if pointer_type == "touch" then WebMsg.look_move pointer_id offset_x offset_y
    else WebMsg.pointer "move" offset_x offset_y button

def canvas_up_msg ({ offset_x, offset_y, button, pointer_id, pointer_type, .. } : WebEvent) : WebMsg :=
    if pointer_type == "touch" then WebMsg.look_end pointer_id
    else WebMsg.pointer "up" offset_x offset_y button

def canvas_cancel_hr ({ pointer_id, .. } : WebEvent) : HandlerResult WebMsg :=
    HandlerResult.msg (WebMsg.look_end pointer_id)

/// `Html.on_pointerleave`/`on_pointercancel` take a CONSTANT message, so they
/// cannot see the pointer id; this is the generic-attribute form instead.
def stick_release_hr (e : WebEvent) : HandlerResult WebMsg :=
    HandlerResult.msg (stick_release_msg e)

def key_msg (down : Bool) ({ code, .. } : WebEvent) : WebMsg := WebMsg.key code down

def frame_msg ({ time_stamp, .. } : WebEvent) : WebMsg := WebMsg.frame time_stamp

// ── Update ──────────────────────────────────────────────────────────

def dt_between (last_ms : F64) (now_ms : F64) : F64 :=
    if last_ms < 0.0 then 0.0
    else
        let dt : F64 := (now_ms - last_ms) / 1000.0 in
        if dt < 0.0 then 0.0 else if dt > 0.25 then 0.25 else dt

def held_has (es : List String) (s : String) : Bool :=
    match es {
        List.empty => false,
        List.cons h t => if h == s then true else held_has t s
    }

#[terminating]
def held_add (es : List String) (s : String) : List String :=
    match es {
        List.empty => List.cons s List.empty,
        List.cons h t => if h == s then List.cons h t else List.cons h (held_add t s)
    }

#[terminating]
def held_del (es : List String) (s : String) : List String :=
    match es {
        List.empty => List.empty,
        List.cons h t => if h == s then held_del t s else List.cons h (held_del t s)
    }

def with_input (m : WebModel) (ev : InputEvent) : WebModel :=
    { m with input := input_apply m.input ev }

/// A key going down or up (keyboard or an on-screen button).
def key_model (m : WebModel) (code : String) (down : Bool) : WebModel :=
    let ev : InputEvent := (if down then input_key_down code else input_key_up code) in
    with_input m ev

/// A touch-pad button: the key goes down while it is held, up on release.
def touch_model (m : WebModel) (code : String) (down : Bool) : WebModel :=
    let m1 : WebModel := key_model m code down in
    if down then { m1 with held := held_add m1.held code }
    else { m1 with held := held_del m1.held code }

/// The stick's reading for the thumb at `(x, y)`: the offset from where it
/// landed, through the analog curve and hysteresis (`lib::stick`).
def stick_model (m : WebModel) (x : F64) (y : F64) : WebModel :=
    let dx : F64 := x - m.stick_ox in
    let dy : F64 := y - m.stick_oy in
    let out : StickOut := stick_value dx dy m.stick_on in
    let p : Pair F64 F64 := knob_of dx dy in
    match p {
        Pair.pair kx ky =>
            let m1 : WebModel := with_input m (input_stick (stick_out_x out) (stick_out_y out)) in
            { m1 with knob_x := kx, knob_y := ky, stick_on := stick_out_engaged out }
    }

/// A press takes ownership: the stick follows only this pointer id from now
/// on (a second finger or a mouse hover must not steer), and it is centred
/// where the thumb landed.
def stick_start_model (m : WebModel) (id : I64) (x : F64) (y : F64) : WebModel :=
    stick_model ({ m with stick_id := id, stick_ox := x, stick_oy := y, stick_on := false }) x y

def stick_move_model (m : WebModel) (id : I64) (x : F64) (y : F64) : WebModel :=
    if id == m.stick_id then stick_model m x y else m

def stick_release_model (m : WebModel) : WebModel :=
    let m1 : WebModel := with_input m (input_stick 0.0 0.0) in
    { m1 with knob_x := 0.0, knob_y := 0.0, stick_on := false }

/// Release only the pointer that owns the stick (another finger's up is a
/// no-op).
def stick_release_for (m : WebModel) (id : I64) : WebModel :=
    if id == m.stick_id then
        let m1 : WebModel := stick_release_model m in
        { m1 with stick_id := 0 - 1 }
    else m

/// Release the stick regardless of which pointer owns it (blur, teardown).
def stick_clear (m : WebModel) : WebModel :=
    let m1 : WebModel := stick_release_model m in
    { m1 with stick_id := 0 - 1 }

/// The RUN toggle: a latched key the game reads as sprint.
def run_toggle_model (m : WebModel) : WebModel :=
    let on : Bool := Bool.not m.run_on in
    let m1 : WebModel := key_model m "TouchRun" on in
    { m1 with run_on := on }

/// A camera drag on the canvas, owned by one touch.
def look_start_model (m : WebModel) (id : I64) (x : F64) (y : F64) : WebModel :=
    if m.look_id < 0 then { m with look_id := id, look_x := x, look_y := y } else m

def look_move_model (m : WebModel) (id : I64) (x : F64) (y : F64) : WebModel :=
    if id == m.look_id
    then
        let m1 : WebModel := with_input m (input_look (x - m.look_x) (y - m.look_y)) in
        { m1 with look_x := x, look_y := y }
    else m

def look_end_model (m : WebModel) (id : I64) : WebModel :=
    if id == m.look_id then { m with look_id := 0 - 1 } else m

/// Every held on-screen key released (window blur).
#[terminating]
def release_all (m : WebModel) (held : List String) : WebModel :=
    match held {
        List.empty =>
            let m1 : WebModel := stick_clear m in
            let m2 : WebModel := if m1.run_on then run_toggle_model m1 else m1 in
            { m2 with look_id := 0 - 1 },
        List.cons c rest => release_all (touch_model m c false) rest
    }

def pointer_model (m : WebModel) (kind : String) (x : F64) (y : F64) (button : I64) : WebModel :=
    let ev : InputEvent :=
        (if kind == "down" then input_pointer_down button x y
        else if kind == "up" then input_pointer_up button x y
        else if kind == "leave" then input_pointer_leave
        else input_pointer_move x y) in
    with_input m ev

/// A click: the entity id under canvas point `(x, y)` (the nearest
/// collider when the world has colliders, else the nearest mesh), or -1.
def click_model (m : WebModel) (x : F64) (y : F64) : WebModel :=
    let cam : Camera := view_of m.rig m.world m.vw m.vh in
    let id : I64 :=
        (match camera_screen_ray cam m.vw m.vh x y {
            Option.none => 0 - 1,
            Option.some r => world_pick m.world (app_assets m.app) r
        }) in
    { m with picked := id }

// ── Co-op ───────────────────────────────────────────────────────────
//
// Every decision (roles, rates, what a frame means) is in `lib::coop`, native
// and tested, and everything about the game is in the game (via `CoopHooks`).
// What is here is only what needs a socket or the page:
//
//   * `coop_host` asks the broker for a ticket, and the ticket's answer opens
//     the socket (a browser fetch resolves between frames, so the request is
//     polled from `on_frame`, never inside one effect);
//   * the socket is opened imperatively and drained one frame per tick,
//     because oak applies subscriptions only at mount;
//   * `stepped_pair` turns "should I send this frame" into a send of the world
//     the step just produced.

def with_renderer (m : WebModel) (r : WebGlRenderer) (touch : Bool) : WebModel :=
    { m with renderer := Option.some r, touch := touch, status := "ok" }

def with_status (m : WebModel) (e : String) : WebModel :=
    { m with status := e }

def with_ticket (m : WebModel) (req : RequestId) : WebModel :=
    { m with ticket_req := Option.some req }

def with_socket (m : WebModel) (w : WebSocket) : WebModel :=
    { m with socket := Option.some w }

/// A model change with nothing to do.
def settled (m : WebModel) : Pair WebModel (OakCommand WebFx WebMsg) :=
    Pair.pair m Command.none

/// A frame just stepped.
///
/// The co-op world changes are applied HERE, after the step, not in
/// `coop_net`: a socket frame and a step's result land in the same batch, and
/// the step's world was captured before the frame arrived, so writing the
/// guest's intent in `coop_net` would be overwritten by the step a moment
/// later. Applying it to the world the step just produced makes the intent
/// survive to drive the NEXT step.
///
/// `input_end_frame` runs first, so a press is reported exactly once.
def stepped_pair (m : WebModel) (world : World) (vw : F64) (vh : F64)
    : Pair WebModel (OakCommand WebFx WebMsg) :=
    let m1 : WebModel :=
        { m with world := world, vw := vw, vh := vh, input := input_end_frame m.input } in
    let m2 : WebModel := { m1 with world := coop_world m1 m1.world } in
    let h : Hud := world_hud m2.world in
    let m3 : WebModel :=
        { m2 with audio_seq := (if String.is_empty (hud_text h "sfx") then m2.audio_seq else m2.audio_seq + 1),
                  sign_closed := (if String.is_empty (hud_text h "sign-title") then "" else m2.sign_closed) } in
    coop_send m3

/// Fold this page's co-op state into the world: a host writes the guest's
/// intent (which displaces the companion's follow AI), a guest copies the
/// host's heroes, and a page with no session drops any intent a previous one
/// left behind.
def coop_world (m : WebModel) (world : World) : World :=
    if is_host (coop_role m.coop)
    then
        match coop_guest_intent m.coop {
            Option.some i => coop_set_guest_intent m.hooks world i,
            Option.none => coop_clear_guest m.hooks world
        }
    else if is_guest (coop_role m.coop)
    then coop_apply_state_text m.hooks world (guest_frame_text m.coop)
    else coop_clear_guest m.hooks world

/// The guest's last state frame as text, so it can be re-applied (the guest's
/// own simulation runs every frame; the host's pose must win).
def guest_frame_text (c : Coop) : String :=
    match coop_state c {
        Option.none => "",
        Option.some s => net_encode (NetMsg.state s)
    }

/// Age the session by one frame and send what this page owes the peer.
def coop_send (m : WebModel) : Pair WebModel (OakCommand WebFx WebMsg) :=
    let aged : WebModel := { m with coop := tick m.coop } in
    if is_solo (coop_role aged.coop)
    then settled aged
    else if state_due aged.coop
    then
        let text : String := coop_state_text_of aged.hooks aged.world in
        let sent_m : WebModel := { aged with coop := sent aged.coop } in
        Pair.pair sent_m (send_cmd sent_m.socket text)
    else if intent_due aged.coop
    then
        let text : String := net_encode (NetMsg.intent (coop_intent_of_input aged.hooks aged.world aged.input)) in
        let sent_m : WebModel := { aged with coop := sent aged.coop } in
        Pair.pair sent_m (send_cmd sent_m.socket text)
    else settled aged

/// Send `text` on `socket`, or nothing when there is no socket (a session that
/// has ended must not keep writing).
def send_cmd (socket : Option WebSocket) (text : String) : OakCommand WebFx WebMsg :=
    match socket {
        Option.none => Command.none,
        Option.some w => Command.perform (WebFx.send_text w text)
    }

/// Is a session already under way (or starting)? A second click on Host or
/// Join must not open a second socket: the relay would seat it as a second
/// connection and the first would keep sending into a room it left. (The
/// branches are spelled out because a `match` in an `else` needs parens.)
def coop_busy (m : WebModel) : Bool :=
    if Bool.not (is_solo (coop_role m.coop))
    then true
    else if has_socket m.socket
    then true
    else if has_ticket m.ticket_req
    then true
    else Bool.not (String.is_empty (coop_url m.coop))

def has_socket (s : Option WebSocket) : Bool :=
    match s {
        Option.none => false,
        Option.some _ => true
    }

def has_ticket (r : Option RequestId) : Bool :=
    match r {
        Option.none => false,
        Option.some _ => true
    }

/// The host: ask the broker for a ticket.
def coop_host (m : WebModel) : Pair WebModel (OakCommand WebFx WebMsg) :=
    if coop_busy m
    then settled m
    else Pair.pair { m with wants_host := true } (Command.perform WebFx.ticket)

/// The join field changed: remember it. (`with_code` is the native, tested
/// half; this only threads it.)
def with_code_typed (m : WebModel) (code : String) : WebModel :=
    { m with coop := with_code m.coop code }

/// The guest submitted the typed code: validate it, then open a socket (asking
/// for a ticket first if there is none).
def coop_join (m : WebModel) : Pair WebModel (OakCommand WebFx WebMsg) :=
    let m2 : WebModel := { m with coop := coop_code_note m.coop } in
    if Bool.not (coop_code_ok m2.coop) then settled m2
    else if coop_busy m2 then settled m2
    else coop_open_for m2

/// Leave deliberately.
def coop_leave (m : WebModel) : Pair WebModel (OakCommand WebFx WebMsg) :=
    let m1 : WebModel :=
        { m with coop := end_session m.coop, socket := Option.none, wants_host := false } in
    let cmd : OakCommand WebFx WebMsg :=
        (match m.socket {
            Option.none => Command.none,
            Option.some w => Command.perform (WebFx.send_text w (net_encode (NetMsg.left "you left the game")))
        }) in
    Pair.pair m1 cmd

/// Open a socket for the code the player typed, asking for a ticket if needed.
def coop_open_for (m : WebModel) : Pair WebModel (OakCommand WebFx WebMsg) :=
    let url : String := coop_url m.coop in
    if String.length url == 0 then Pair.pair m (Command.perform WebFx.ticket)
    else Pair.pair m (Command.perform (WebFx.open_socket url))

/// The code the player typed, validated: an unwell-formed code gets a notice.
def coop_code_ok (c : Coop) : Bool :=
    match join_msg c {
        Option.none => false,
        Option.some _ => true
    }

def coop_code_note (c : Coop) : Coop :=
    if coop_code_ok c then c else with_notice c bad_code_notice

/// The ticket came back: `url` is the socket URL, `""` for a refusal;
/// `reason` is the broker's message (or "" when a fetch failed).
def coop_ticket (m : WebModel) (url : String) (reason : String) : Pair WebModel (OakCommand WebFx WebMsg) :=
    let m1 : WebModel := { m with ticket_req := Option.none } in
    if String.length url == 0
    then
        let why : String :=
            if String.is_empty reason then "the ticket request failed" else reason in
        let m2 : WebModel := { m1 with coop := failed m1.coop (String.concat "could not get a co-op ticket: " why) } in
        settled m2
    else
        let m2 : WebModel := { m1 with coop := with_url m1.coop url } in
        Pair.pair m2 (Command.perform (WebFx.open_socket url))

/// The socket opened: say hello, and then create or join if the player has
/// already asked to. (`host` is "asked for a ticket and not joining"; `guest`
/// is "typed a code".) The relay requires `hello` first, either way.
def coop_open (m : WebModel) : Pair WebModel (OakCommand WebFx WebMsg) :=
    match m.socket {
        Option.none => settled m,
        Option.some w => coop_open_with m w
    }

/// Say hello on the open socket `w`, then `create` (a host) or `join <code>`
/// (a guest). `w` arrives as a typed parameter: a `<-`-free binder cannot be
/// read twice inside one `do`-shaped expression.
def coop_open_with (m : WebModel) (w : WebSocket) : Pair WebModel (OakCommand WebFx WebMsg) :=
    let hello_text : String := hello m.coop "" in
    let opening : OakCommand WebFx WebMsg := Command.perform (WebFx.send_text w hello_text) in
    if m.wants_host
    then do_open_with m opening w create_msg
    else
        match join_msg m.coop {
            Option.none => Pair.pair m opening,
            Option.some join_text => do_open_with m opening w join_text
        }

/// Say hello and then the room message (`create` or `join <code>`).
def do_open_with (m : WebModel) (hello_cmd : OakCommand WebFx WebMsg) (w : WebSocket) (text : String)
    : Pair WebModel (OakCommand WebFx WebMsg) :=
    Pair.pair m (Command.batch [ hello_cmd, Command.perform (WebFx.send_text w text) ])

/// A text frame from the socket: fold it into the session model. The world is
/// touched in `stepped_pair`, after the step (see the comment there).
def coop_net (m : WebModel) (text : String) : Pair WebModel (OakCommand WebFx WebMsg) :=
    settled { m with coop := received m.coop text }

/// The socket went away: back to solo with the reason showing, and the world
/// back to the follow AI.
def coop_closed (m : WebModel) (reason : String) : Pair WebModel (OakCommand WebFx WebMsg) :=
    let why : String := if String.length reason == 0 then "the connection closed" else reason in
    let m1 : WebModel :=
        { m with coop := failed m.coop why, socket := Option.none, ticket_req := Option.none,
          wants_host := false } in
    Pair.pair { m1 with world := coop_clear_guest m1.hooks m1.world } Command.none

/// Everything a frame does after (or instead of) drawing: poll the ticket
/// request if one is in flight, and take one queued socket frame.
///
/// The `batch` runs its commands in order, and `after_render` effects see the
/// patched DOM. One socket frame per frame is enough at the wire's 15-20 Hz
/// and keeps the effect total bounded (a `drain` that answers every queued
/// event can re-enter the fold without ever yielding).
def frame_net_cmds (m : WebModel) : List (OakCommand WebFx WebMsg) :=
    List.append (ticket_cmd m) (pump_cmds m.socket)

/// The ticket poll for this frame, while a request is in flight.
def ticket_cmd (m : WebModel) : List (OakCommand WebFx WebMsg) :=
    match m.ticket_req {
        Option.none => List.empty,
        Option.some req => [ Command.after_render (WebFx.poll_ticket req) ]
    }

def pump_cmds (socket : Option WebSocket) : List (OakCommand WebFx WebMsg) :=
    match socket {
        Option.none => List.empty,
        Option.some w => [ Command.after_render (WebFx.pump w) ]
    }

/// One poll per frame for every request in flight.
#[terminating]
def fetch_poll_cmds (ps : List (Pair String RequestId)) : List (OakCommand WebFx WebMsg) :=
    match ps {
        List.empty => List.empty,
        List.cons p rest =>
            match p {
                Pair.pair kind req => List.cons (Command.after_render (WebFx.fetch_poll kind req)) (fetch_poll_cmds rest)
            }
    }

def on_frame (m : WebModel) (t : F64) : Pair WebModel (OakCommand WebFx WebMsg) :=
    let net : List (OakCommand WebFx WebMsg) :=
        List.append (frame_net_cmds m) (List.append (fetch_poll_cmds m.pending) (online_cmds m)) in
    match m.renderer {
        Option.none =>
            if m.setting_up
            then Pair.pair ({ m with last_ms := t }) (Command.batch net)
            else
                // Queue the page's content fetches once, then wait for the
                // model library before the first setup: the renderer is
                // created with the model meshes already in the App's assets
                // (no second setup, no placeholder first frame). A page with
                // no levels starts settled and sets up immediately.
                let first : Bool := Bool.not m.page_fetched in
                let fetches : List (OakCommand WebFx WebMsg) :=
                    if first then game_page_cmds m else List.empty in
                if Bool.not m.models_settled
                then Pair.pair { m with last_ms := t, page_fetched := true }
                        (Command.batch (List.append net fetches))
                else Pair.pair { m with setting_up := true, last_ms := t, page_fetched := true }
                        (Command.batch (List.append net
                            (List.cons (Command.after_render (WebFx.setup m.app)) fetches))),
        Option.some r =>
            let p : Pace := pace m.acc (dt_between m.last_ms t) (m.last_ms < 0.0) in
            // The start screen and the menu pause the game: no step, no draw
            // (the canvas keeps its last frame), no GPU work.
            if Bool.not (m.screen == screen_play) then Pair.pair { m with last_ms := t, acc := 0.0 } (Command.batch net)
            else if pace_step p
            then
                Pair.pair { m with last_ms := t, acc := pace_acc p }
                    (Command.batch (List.append net
                        [ Command.after_render (WebFx.step r m.app m.rig m.world m.input (pace_dt p)) ]))
            else Pair.pair { m with last_ms := t, acc := pace_acc p } (Command.batch net)
    }

def update (m : WebModel) (msg : WebMsg) : Pair WebModel (OakCommand WebFx WebMsg) :=
    match msg {
        WebMsg.frame t => on_frame m t,
        WebMsg.ready r touch auto_ok => settled (ready_model m r touch auto_ok),
        WebMsg.failed e => settled (with_status m e),
        WebMsg.stepped world vw vh => stepped_pair m world vw vh,
        WebMsg.key code down => settled (if m.typing || (code == "KeyP" && Bool.not m.auto_ok) then m else key_model m code down),
        WebMsg.pointer kind x y button => settled (pointer_model m kind x y button),
        WebMsg.wheel dy mode => settled (with_input m (input_wheel (input_wheel_pixels dy mode))),
        WebMsg.stick_start id x y => settled (stick_start_model m id x y),
        WebMsg.stick id x y => settled (stick_move_model m id x y),
        WebMsg.stick_release id => settled (stick_release_for m id),
        WebMsg.touch_key code down => settled (if code == "KeyP" && Bool.not m.auto_ok then m else touch_model m code down),
        WebMsg.release => settled (release_all m m.held),
        WebMsg.click x y => settled (click_model m x y),
        WebMsg.window_blur => settled (with_input (release_all m m.held) input_focus_lost),
        WebMsg.net text => coop_net m text,
        WebMsg.net_open => coop_open m,
        WebMsg.net_closed reason => coop_closed m reason,
        WebMsg.ticket_started req => settled (with_ticket m req),
        WebMsg.socket_opened w => settled (with_socket m w),
        WebMsg.coop_ticket url why => coop_ticket m url why,
        WebMsg.poll_again => settled m,
        WebMsg.coop_host => coop_host m,
        WebMsg.coop_code code => settled (with_code_typed m code),
        WebMsg.coop_join => coop_join m,
        WebMsg.coop_leave => coop_leave m,
        WebMsg.run_toggle => settled (run_toggle_model m),
        WebMsg.tap code => settled (key_tap m code),
        WebMsg.look_start id x y => settled (look_start_model m id x y),
        WebMsg.look_move id x y => settled (look_move_model m id x y),
        WebMsg.look_end id => settled (look_end_model m id),
        WebMsg.typing on => settled { m with typing := on },
        WebMsg.page_hidden => settled (with_input (release_all m m.held) input_focus_lost),
        WebMsg.pick_level i => pick_level m i,
        WebMsg.play => settled (start_playing m),
        WebMsg.open_menu => settled (open_menu m),
        WebMsg.close_menu => settled { m with screen := screen_play },
        WebMsg.menu_restart => settled (tap_and_play m "Backspace"),
        WebMsg.menu_next => settled (next_level m),
        WebMsg.sign_close t => settled { m with sign_closed := t },
        WebMsg.toggle_sound =>
            Pair.pair { m with sound_on := Bool.not m.sound_on }
                (Command.perform (WebFx.store_pref "forge.sound" (if m.sound_on then "off" else "on"))),
        WebMsg.toggle_music =>
            Pair.pair { m with music_on := Bool.not m.music_on }
                (Command.perform (WebFx.store_pref "forge.music" (if m.music_on then "off" else "on"))),
        WebMsg.audio_prefs snd mus => settled { m with sound_on := snd, music_on := mus },
        WebMsg.menu_pilot => settled (if m.auto_ok then tap_and_play m "KeyP" else m),
        WebMsg.quit_to_start => quit_to_start m,
        WebMsg.host_from_start => coop_host (start_playing m),
        WebMsg.join_from_start => join_from_start m,
        WebMsg.sign_in p => sign_in m p,
        WebMsg.atp_handle_typed h => settled { m with atp_handle := h },
        WebMsg.atp_go =>
            if String.is_empty m.atp_handle then settled { m with atp_note := "Type your handle, e.g. you.bsky.social" }
            else Pair.pair { m with atp_note := "Contacting your server…" }
                     (Command.perform (WebFx.atp_begin (online_config m.atp_name m.atp_scope) m.atp_handle)),
        WebMsg.atp_turn t => atp_turned m t,
        WebMsg.xchg_turn x => xchg_turned m x,
        WebMsg.sign_out => Pair.pair m (Command.perform (WebFx.fetch_begin "logout" path_logout 1 m.csrf)),
        WebMsg.fetch_started kind req => settled { m with pending := List.cons (Pair.pair kind req) m.pending },
        WebMsg.fetched kind status body => on_fetched (drop_pending m kind) kind status body,
        WebMsg.fetched_bytes kind status bytes => on_fetched_bytes (drop_pending m kind) kind status bytes,
        WebMsg.export_level => settled { m with export_href := export_href_of (coop_export_level m.hooks m.world) },
        WebMsg.import_url_typed u => settled { m with import_url := u },
        WebMsg.import_text_typed t => settled { m with import_text := t },
        WebMsg.import_from_url =>
            if String.is_empty m.import_url then settled { m with import_note := "Type the level's address first." }
            else Pair.pair { m with import_note := "Loading…" } (Command.perform (WebFx.fetch_begin "import" m.import_url 0 "")),
        WebMsg.import_from_text => settled (imported m m.import_text),
        WebMsg.noop => settled m
    }

// ── atproto ─────────────────────────────────────────────────────────

/// One step per frame of whichever sign-in machine is running.
def online_cmds (m : WebModel) : List (OakCommand WebFx WebMsg) :=
    let a : List (OakCommand WebFx WebMsg) := if online_busy m.atp then [Command.after_render (WebFx.atp_step m.atp)] else List.empty in
    let s : I64 := xchg_stage m.xchg in
    if s == 1 || s == 2 then List.cons (Command.after_render (WebFx.xchg_step m.xchg)) a else a

// ── Level files ─────────────────────────────────────────────────────

/// What a game page asks for at mount: who is signed in, and the shipped
/// level files. A page without levels (the demo) asks for nothing.
def game_page_cmds (m : WebModel) : List (OakCommand WebFx WebMsg) :=
    let n : I64 := List.length (coop_level_names m.hooks m.world) in
    if n == 0 then List.empty
    else [ Command.after_render (WebFx.fetch_begin "me" path_me 0 ""),
           Command.after_render (WebFx.fetch_begin "index" "/levels/index.json" 0 ""),
           // The character/object models; a missing file keeps the
           // placeholders the boot level was built with.
           Command.after_render (WebFx.fetch_begin "models" "/models/models.glb" 0 ""),
           level_fetch_cmd m 0,
           Command.after_render (WebFx.atp_finish (online_config "" "")),
           Command.after_render WebFx.load_prefs ]

/// The shipped level `i`'s file: the catalog's name when there is one,
/// else `<i+1>.glb` (the asset tool's naming).
def level_path (m : WebModel) (i : I64) : String :=
    let f : String := coop_level_file m.hooks m.world i in
    let name : String :=
        if String.length f == 0
        then String.concat (I64.to_string (i + 1)) ".glb"
        else f in
    String.concat "/levels/" name

def level_fetch_cmd (m : WebModel) (i : I64) : OakCommand WebFx WebMsg :=
    Command.after_render (WebFx.fetch_begin (String.concat "level:" (I64.to_string i)) (level_path m i) 0 "")

#[terminating]
def asked (xs : List I64) (i : I64) : Bool :=
    match xs {
        List.empty => false,
        List.cons x rest => if x == i then true else asked rest i
    }

/// Pick level `i` on the start screen; its shipped file is fetched the
/// first time.
def pick_level (m : WebModel) (i : I64) : Pair WebModel (OakCommand WebFx WebMsg) :=
    if asked m.level_asked i then settled { m with level_pick := i }
    else Pair.pair { m with level_pick := i, level_asked := List.cons i m.level_asked } (level_fetch_cmd m i)

/// A shipped level arrived: it replaces the built-in one at its index (a
/// missing or broken file keeps the built-in level; the page never breaks
/// over a level file).
def shipped_level (m : WebModel) (kind : String) (status : I64) (body : String) : WebModel :=
    if Bool.not (status == 200) then m
    else
        match Parse.i64 (String.drop 6 kind) {
            Option.none => m,
            Option.some i =>
                match coop_put_level m.hooks m.world i body {
                    Pair.pair w _err => { m with world := w }
                }
        }

/// A shipped level arrived as bytes: it replaces the built-in one at its
/// index (a missing or broken file keeps the built-in level; the page never
/// breaks over a level file).
def shipped_level_bytes (m : WebModel) (kind : String) (status : I64) (bytes : List U8) : WebModel :=
    if Bool.not (status == 200) then m
    else
        match Parse.i64 (String.drop 6 kind) {
            Option.none => m,
            Option.some i =>
                match coop_put_level_glb m.hooks m.world i bytes {
                    Pair.pair w _err => { m with world := w }
                }
        }

/// The shipped roster arrived: the game adopts its names and files. A
/// missing or unreadable index leaves the built-in roster alone.
def shipped_index (m : WebModel) (status : I64) (body : String) : WebModel :=
    if Bool.not (status == 200) then m
    else { m with world := coop_put_index m.hooks m.world body }

/// A level the player loaded: appended to the campaign and picked.
def imported (m : WebModel) (text : String) : WebModel :=
    let n : I64 := List.length (coop_level_names m.hooks m.world) in
    match coop_put_level m.hooks m.world n text {
        Pair.pair w err0 =>
            let err : String := err0 in
            if String.is_empty err
            then { m with world := w, level_pick := n, import_note := "Loaded — it is the last level in the list.", import_text := "" }
            else { m with import_note := String.concat "Could not load that level: " err }
    }

def export_href_of (text : String) : String :=
    if String.is_empty text then ""
    else String.concat "data:model/gltf+json;base64," (b64_encode (String.to_list text))

// ── Screens ─────────────────────────────────────────────────────────

/// A key pressed and released at once: the next step sees the press.
def key_tap (m : WebModel) (code : String) : WebModel := key_model (key_model m code true) code false

def tap_and_play (m : WebModel) (code : String) : WebModel :=
    let m1 : WebModel := key_tap m code in
    { m1 with screen := screen_play }

def ready_model (m : WebModel) (r : WebGlRenderer) (touch : Bool) (auto_ok : Bool) : WebModel :=
    if m.reupload
    then // The model library arrived mid-setup: this renderer has the old
         // assets, so set up once more from the app's new ones.
         { m with renderer := Option.none, setting_up := false, reupload := false, auto_ok := auto_ok }
    else
        let m1 : WebModel := with_renderer m r touch in
        { m1 with auto_ok := auto_ok }

/// The menu's "Next level": the campaign's next one, from its start.
def next_level (m : WebModel) : WebModel :=
    let i : I64 := coop_level_index m.hooks m.world in
    let n : I64 := List.length (coop_level_names m.hooks m.world) in
    if i + 1 < n
    then { m with world := coop_select_level m.hooks m.world (i + 1), screen := screen_play, level_pick := i + 1 }
    else { m with screen := screen_play }

def open_menu (m : WebModel) : WebModel :=
    let m1 : WebModel := release_all m m.held in
    { m1 with screen := screen_menu, export_href := "" }

/// Start the picked level from its start.
def apply_play (m : WebModel) : WebModel :=
    { m with world := coop_select_level m.hooks m.world m.level_pick,
      screen := screen_play, typing := false, play_waiting := false }

/// Play: the chosen level, from its start. Before the model library settles
/// the page waits (so the level never spawns with placeholder heroes) and
/// starts when `shipped_models` marks it settled.
def start_playing (m : WebModel) : WebModel :=
    if m.models_settled then apply_play m
    else { m with play_waiting := true, typing := false }

def models_settled_now (m : WebModel) : WebModel :=
    let m1 : WebModel := { m with models_settled := true } in
    if m1.play_waiting then apply_play m1 else m1

/// Join from the start screen: the host's world will arrive; play shows it.
def join_from_start (m : WebModel) : Pair WebModel (OakCommand WebFx WebMsg) :=
    let joined : Pair WebModel (OakCommand WebFx WebMsg) := coop_join m in
    match joined {
        Pair.pair m10 cmd =>
            let m1 : WebModel := m10 in
            if coop_code_ok m1.coop then Pair.pair { m1 with screen := screen_play, typing := false } cmd
            else Pair.pair m1 cmd
    }

/// Back to the start screen; a co-op session ends.
def quit_to_start (m : WebModel) : Pair WebModel (OakCommand WebFx WebMsg) :=
    let left : Pair WebModel (OakCommand WebFx WebMsg) :=
        if is_solo (coop_role m.coop) then settled m else coop_leave m in
    match left {
        Pair.pair m10 cmd =>
            let m1 : WebModel := m10 in
            let m2 : WebModel := release_all m1 m1.held in
            Pair.pair { m2 with screen := screen_start } cmd
    }

// ── The account ─────────────────────────────────────────────────────

/// A provider's button: atproto opens the handle form (the login runs in
/// this page), dev goes to the broker's dev route (`lib::signin`).
def sign_in (m : WebModel) (p : String) : Pair WebModel (OakCommand WebFx WebMsg) :=
    match sign_in_action p "player" {
        SignIn.sign_in_atproto => settled { m with atp_form := true, atp_note := "" },
        SignIn.sign_in_go path => Pair.pair m (Command.perform (WebFx.navigate path)),
        SignIn.sign_in_none => settled m
    }

/// One login step came back.
def atp_turned (m : WebModel) (t : AtpTurn) : Pair WebModel (OakCommand WebFx WebMsg) :=
    let m1 : WebModel := { m with atp := turn_state t } in
    match turn_next t {
        AtpNext.next_wait => settled m1,
        AtpNext.next_redirect url => Pair.pair { m1 with atp_note := "Opening your server's sign-in page…" } (Command.perform (WebFx.navigate_url url)),
        AtpNext.next_note msg => settled { m1 with atp_note := msg, atp_form := true },
        AtpNext.next_signed_in session =>
            Pair.pair { m1 with atp_note := "Signing in to the game…" } (Command.perform (WebFx.xchg_begin session))
    }

/// One exchange step came back: stage 3 hands its request to the fetch
/// poller (its answer arrives as `fetched "atp-session"`).
def xchg_turned (m : WebModel) (x : Xchg) : Pair WebModel (OakCommand WebFx WebMsg) :=
    if xchg_stage x == 3 then
        (match xchg_request x {
            Option.some req => settled { m with xchg := xchg_idle, pending := List.cons (Pair.pair "atp-session" req) m.pending },
            Option.none => settled { m with xchg := xchg_idle }
        })
    else if xchg_stage x == 9 then settled { m with xchg := xchg_idle, atp_note := xchg_note x, atp_form := true }
    else settled { m with xchg := x }

#[terminating]
def drop_kind (ps : List (Pair String RequestId)) (kind : String) : List (Pair String RequestId) :=
    match ps {
        List.empty => List.empty,
        List.cons p rest =>
            match p {
                Pair.pair k0 r =>
                    let k : String := k0 in
                    if k == kind then drop_kind rest kind else List.cons (Pair.pair k r) (drop_kind rest kind)
            }
    }

def drop_pending (m : WebModel) (kind : String) : WebModel := { m with pending := drop_kind m.pending kind }

/// The broker's `message` for a failed request, else the bare HTTP status.
def error_reason (status : I64) (body : String) : String :=
    let msg : String := error_message_decode body in
    if String.is_empty msg then String.concat "status " (I64.to_string status) else msg

/// A finished request. `/api/me`: 200 is a session, 401 is signed out (then
/// the providers are fetched for the sign-in buttons), anything else means
/// no broker answers here (a plain static server): offline, solo only.
def on_fetched (m : WebModel) (kind : String) (status : I64) (body : String) : Pair WebModel (OakCommand WebFx WebMsg) :=
    if kind == "me" then
        (if status == 200 then settled (signed_in m body)
         else if status == 401 then
             Pair.pair { m with me_state := me_signed_out, me_name := "", csrf := "" }
                 (Command.perform (WebFx.fetch_begin "providers" path_providers 0 ""))
         else settled { m with me_state := me_offline })
    else if kind == "providers" then settled (with_providers m body)
    else if kind == "atp-session" then
        (if status == 200
         then Pair.pair (signed_in_atp m body) (Command.perform WebFx.clean_url)
         else settled { m with atp_note := String.concat "The game server did not accept the sign-in: " (error_reason status body), atp_form := true })
    else if kind == "index" then settled (shipped_index m status body)
    else if String.starts_with "level:" kind then settled (shipped_level m kind status body)
    else if kind == "import" then
        (if status == 200 then settled (imported m body)
         else settled { m with import_note := String.concat "Could not fetch that address: " (error_reason status body) })
    else if kind == "logout" then
        Pair.pair { m with me_state := me_signed_out, me_name := "", csrf := "" }
            (Command.perform (WebFx.fetch_begin "providers" path_providers 0 ""))
    else settled m

/// A finished request whose body is bytes (a shipped `.glb`).
/// A model library arrived: the game rebuilds its asset tables around the
/// model meshes. The renderer is dropped and set up again so the new meshes
/// and materials are uploaded; Play (and every later spawn) then uses them.
def shipped_models (m : WebModel) (status : I64) (bytes : List U8) : WebModel :=
    if Bool.not (status == 200) then models_settled_now m
    else
        match coop_put_models m.hooks m.world bytes {
            Pair.pair w assets0 =>
                match assets0 {
                    Option.none => models_settled_now { m with world := w },
                    Option.some assets =>
                        if m.setting_up
                        then models_settled_now { m with world := w, app := app_set_assets m.app assets, reupload := true }
                        else models_settled_now { m with world := w, app := app_set_assets m.app assets,
                                                   renderer := Option.none, setting_up := false }
                }
        }

def on_fetched_bytes (m : WebModel) (kind : String) (status : I64) (bytes : List U8) : Pair WebModel (OakCommand WebFx WebMsg) :=
    if String.starts_with "level:" kind then settled (shipped_level_bytes m kind status bytes)
    else if kind == "models" then settled (shipped_models m status bytes)
    else settled m

def signed_in_atp (m : WebModel) (body : String) : WebModel :=
    let m1 : WebModel := signed_in m body in
    { m1 with atp_form := false, atp_note := "" }

def signed_in (m : WebModel) (body : String) : WebModel :=
    match whoami_decode body {
        Result.ok w =>
            let who : Whoami := w in
            { m with me_state := me_signed_in, me_name := identity_display (whoami_identity who), csrf := whoami_csrf who },
        Result.err _ => { m with me_state := me_offline }
    }

/// The providers worth a button (`lib::signin::offered_providers`), and the
/// atproto client's name and scope.
def with_providers (m : WebModel) (body : String) : WebModel :=
    match providers_info_decode body {
        Result.ok info0 =>
            let info : ProvidersInfo := info0 in
            { m with providers := offered_providers (List.map (fn (p : Provider) => provider_name p) (providers_list info)),
                     atp_name := providers_client_name info, atp_scope := providers_scope info },
        Result.err _ => { m with providers := List.empty }
    }

// ── Subscriptions ───────────────────────────────────────────────────

/// The frame loop, the keys (on `window`, so the canvas need not have
/// focus), and blur. Pointer release is per element: a window-wide
/// `pointerup` would release a held stick when the other thumb lifts.
def subscriptions (_m : WebModel) : List (Subscription WebMsg) :=
    [ Subscription.animation_frame (fn (e : WebEvent) => WebMsg.frame e.time_stamp),
      Subscription.window "keydown" (fn (e : WebEvent) => WebMsg.key e.code true),
      Subscription.window "keyup" (fn (e : WebEvent) => WebMsg.key e.code false),
      Subscription.window "blur" (fn (_e : WebEvent) => WebMsg.window_blur),
      // A phone backgrounds a tab without always blurring it: let go of
      // every key and the stick there too, or one stays held on return.
      Subscription.document "visibilitychange" (fn (_e : WebEvent) => WebMsg.page_hidden),
      Subscription.window "pagehide" (fn (_e : WebEvent) => WebMsg.page_hidden) ]

// ── View ────────────────────────────────────────────────────────────

def hud_text (h : Hud) (k : String) : String :=
    match hud_lookup h k {
        Option.some v => v,
        Option.none => ""
    }

def has_text (s : String) : Bool := Bool.not (String.is_empty s)

/// The goal ended the level: `mo.banner` writes `won` and the game's play
/// systems stop there, so the page shows the finish card instead of the
/// touch controls.
def finished (h : Hud) : Bool := hud_text h "won" == "1"

/// Another level follows this one (`mo.banner` writes `has-next`).
def has_next_level (h : Hud) : Bool := hud_text h "has-next" == "1"

def hero_mark (hero : String) : String := if hero == "Xiaomao Mo" then "\u{1F431} " else "\u{1F437} "

def title_text (h : Hud) : String :=
    let lvl : String := hud_text h "level-name" in
    let hero : String := hud_text h "hero" in
    let head : String := (if has_text lvl
        then String.concat "Mo Venture · " lvl
        else "Mo Venture") in
    if has_text hero then String.concat head (String.concat " · " (String.concat (hero_mark hero) hero))
    else head

def panel_title (h : Hud) : Oak.Node WebMsg :=
    Html.div [Html.id_ "hud-title", Html.class_ ["forge-panel"]]
        [Html.text (title_text h)]

/// One live value: its label, then the value in `#hud-<key>` (what tests
/// and page scripts read, beside what the player sees).
def stat (key : String) (label : String) (value : String) : Oak.Node WebMsg :=
    Html.div [Html.class_ ["forge-stat"]]
        [Html.span [Html.class_ ["forge-label"]] [Html.text label],
         Html.span [Html.id_ (String.concat "hud-" key)] [Html.text value]]

def panel_stats (h : Hud) : Oak.Node WebMsg :=
    let gravity : String := hud_text h "gravity" in
    let extra : List (Oak.Node WebMsg) :=
        if String.is_empty gravity then List.empty else [stat "gravity" "gravity" gravity] in
    Ui.row List.empty [Html.id_ "hud-stats", Html.class_ ["forge-panel"]]
        (List.append
            [stat "sparks" "sparks" (hud_text h "sparks"),
             stat "time" "time" (hud_text h "time"),
             stat "falls" "falls" (hud_text h "falls")]
            extra)

/// The game's message line (empty most of the time) and, beside it, the
/// headless position readout (`#hud-pos`) the smoke test follows Mo by.
def panel_message (h : Hud) : Oak.Node WebMsg :=
    let msg : String := if finished h then "" else hud_text h "message" in
    let cls : List String := if has_text msg then ["forge-panel"] else ["forge-panel", "forge-hidden"] in
    Html.div [Html.id_ "hud-message", Html.class_ cls]
        [Html.text msg,
         Html.span [Html.id_ "hud-pos", Html.class_ ["forge-hidden"]]
             [Html.text (hud_text h "pos")]]

/// A setup failure (no WebGL, a shader error), where a player can see it.
def status_node (m : WebModel) : Oak.Node WebMsg :=
    if m.status == "" || m.status == "ok"
    then Html.span [Html.class_ ["forge-hidden"]] List.empty
    else Html.div [Html.id_ "forge-status", Html.class_ ["forge-panel", "forge-error"]]
             [Html.text (String.concat "forge: " m.status)]

def key_cap (k : String) : Oak.Node WebMsg := Html.kbd [Html.class_ ["forge-key"]] [Html.text k]

def help_panel (auto_ok : Bool) : Oak.Node WebMsg :=
    Html.div [Html.id_ "hud-help", Html.class_ ["forge-panel"]]
        [Html.div List.empty
            [key_cap "W", key_cap "A", key_cap "S", key_cap "D", Html.text " / arrows: run",
             Html.text " · ", key_cap "Space", Html.text ": jump (hold for height, again in the air)",
             Html.text " · ", key_cap "Shift", Html.text ": sprint / air dash"],
         Html.div List.empty
            [Html.text "right-drag, ", key_cap "Q", key_cap "E", Html.text ": camera · wheel: zoom",
             Html.text (if auto_ok then " · P: autopilot · " else " · "), key_cap "1", Html.text "–",
             key_cap "6", Html.text ": level"],
         Html.div List.empty
            [key_cap "X", Html.text ": ability (Xiaozhu slams, Xiaomao spins) · ",
             key_cap "C", Html.text ": swap control · ", key_cap "Backspace", Html.text ": restart · ",
             key_cap "Enter", Html.text ": next level"]]

def tbutton (id : String) (cls : List String) (label : String) (code : String) : Oak.Node WebMsg :=
    Html.button
        [ Html.id_ id, Html.class_ cls, Html.attr "type" "button",
          Html.on "pointerdown" ({ prevent_default := true })
              (fn (_e : WebEvent) => HandlerResult.prevent (WebMsg.touch_key code true)),
          Html.on_pointerup (fn (_e : WebEvent) => WebMsg.touch_key code false),
          Html.on "pointerleave" ListenerFlags.none
              (fn (_e : WebEvent) => HandlerResult.msg (WebMsg.touch_key code false)),
          Html.on "pointercancel" ListenerFlags.none
              (fn (_e : WebEvent) => HandlerResult.msg (WebMsg.touch_key code false)) ]
        [Html.text label]

def px (x : F64) : String := String.concat (F64.to_string x) "px"

/// The knob's offset inside the ring.
def knob_style (m : WebModel) : String :=
    String.concat_list ["transform: translate(", px m.knob_x, ", ", px m.knob_y, ")"]

/// The ring: centred where the thumb landed while held, at rest otherwise
/// (the CSS's `.stick-rest` places it).
def base_style (m : WebModel) : String :=
    if m.stick_id < 0 then ""
    else String.concat_list ["left: ", px (m.stick_ox - stick_radius), "; top: ", px (m.stick_oy - stick_radius)]

/// The stick ZONE: the lower left of the screen. A thumb anywhere in it
/// centres the stick there (`stick_start_model`); the ring and knob are
/// drawn inside and never take the pointer.
def stick_node (m : WebModel) : Oak.Node WebMsg :=
    Html.div
        [ Html.id_ "stick", Html.class_ ["stick-zone"],
          Html.on "pointerdown" ({ prevent_default := true })
              (fn (e : WebEvent) => HandlerResult.prevent (stick_start_msg e)),
          Html.on_pointermove stick_move_msg,
          Html.on_pointerup stick_release_msg,
          Html.on "pointerleave" ListenerFlags.none stick_release_hr,
          Html.on "pointercancel" ListenerFlags.none stick_release_hr ]
        [Html.div [Html.id_ "stick-base", Html.class_ (if m.stick_id < 0 then ["stick", "stick-rest"] else ["stick", "stick-held"]),
                   Html.style_attr (base_style m)]
            [Html.div [Html.id_ "knob", Html.class_ ["knob"], Html.style_attr (knob_style m)] List.empty]]

/// A button that sends `msg` on a tap (not a held key).
def tap_button (id : String) (cls : List String) (label : String) (msg : WebMsg) : Oak.Node WebMsg :=
    Html.button
        [ Html.id_ id, Html.class_ cls, Html.attr "type" "button",
          Html.on "pointerdown" ({ prevent_default := true })
              (fn (_e : WebEvent) => HandlerResult.prevent msg) ]
        [Html.text label]

def touch_ui (m : WebModel) (h : Hud) : Oak.Node WebMsg :=
    Html.div [Html.id_ "touch", Html.class_ ["forge-touch"],
              Html.on "contextmenu" ({ prevent_default := true })
                  (fn (_e : WebEvent) => HandlerResult.prevent WebMsg.noop)]
        [ stick_node m,
          tbutton "t-jump" ["tbtn", "tbtn-jump"] "JUMP" "Space",
          tbutton "t-dash" ["tbtn", "tbtn-dash"] "DASH" "ShiftLeft",
          tbutton "t-ability" ["tbtn", "tbtn-ability"] (ability_label h) "KeyX",
          Html.button
              [ Html.id_ "t-run", Html.class_ (if m.run_on then ["tbtn", "tbtn-run", "tbtn-on"] else ["tbtn", "tbtn-run"]),
                Html.attr "type" "button", Html.attr "aria-pressed" (if m.run_on then "true" else "false"),
                Html.on "pointerdown" ({ prevent_default := true })
                    (fn (_e : WebEvent) => HandlerResult.prevent WebMsg.run_toggle) ]
              [Html.text "RUN"],
          tbutton "t-hero" ["tbtn", "tbtn-small", "tbtn-top-2"] "SWAP" "KeyC",
          (if m.auto_ok then tbutton "t-pilot" ["tbtn", "tbtn-small", "tbtn-top-3"] "AUTO" "KeyP"
           else Html.span [Html.class_ ["forge-hidden"]] List.empty) ]

/// Is star `n` (1..3) earned? `stars` is the HUD's "1".."3" (the prelude has
/// no string-to-int; three values need none).
def star_on (n : I64) (stars : String) : Bool :=
    (n == 1 && (stars == "1" || stars == "2" || stars == "3"))
        || (n == 2 && (stars == "2" || stars == "3"))
        || (n == 3 && stars == "3")

def star_glyph (on : Bool) : Oak.Node WebMsg :=
    Html.span [Html.class_ (if on then ["forge-star", "forge-star-on"] else ["forge-star"])]
        [Html.text (if on then "★" else "☆")]

def finish_stat (key : String) (label : String) (value : String) : Oak.Node WebMsg :=
    Html.div [Html.class_ ["forge-finish-stat"]]
        [Html.span [Html.class_ ["forge-label"]] [Html.text label],
         Html.span [Html.id_ key] [Html.text value]]

/// The finish card: the goal ended the level. The stars are the goal itself,
/// every spark and no falls; the scores are the HUD's sparks, time and falls.
/// In a co-op session it is the host's page that runs the level, so only the
/// host reaches the goal (`apply_state` replicates heroes, not the run).
def finish_card (h : Hud) : Oak.Node WebMsg :=
    let next : Bool := has_next_level h in
    let stars : String := hud_text h "stars" in
    Html.div [Html.id_ "finish-dialog", Html.class_ ["forge-finish"],
              Html.attr "role" "dialog", Html.attr "aria-label" "Level complete"]
        [ Html.div [Html.class_ ["forge-finish-title"]]
              [Html.text (if next then "Level complete!" else "All levels done!")],
          Html.div [Html.id_ "finish-level", Html.class_ ["forge-finish-level"]]
              [Html.text (String.concat (hud_text h "level-name")
                              (String.concat "  " (hud_text h "level")))],
          Html.div [Html.id_ "finish-stars", Html.class_ ["forge-stars"]]
              [star_glyph (star_on 1 stars), star_glyph (star_on 2 stars), star_glyph (star_on 3 stars)],
          finish_stat "finish-sparks" "Sparks" (hud_text h "sparks"),
          finish_stat "finish-time" "GameTime" (hud_text h "time"),
          finish_stat "finish-falls" "Falls" (hud_text h "falls"),
          Html.div [Html.class_ ["forge-finish-buttons"]]
              (List.cons
                  (if next then coop_button "finish-next" "NEXT ▶" WebMsg.menu_next
                   else Html.span [Html.class_ ["forge-hidden"]] List.empty)
                  [ coop_button "finish-replay" "REPLAY" WebMsg.menu_restart,
                    coop_button "finish-levels" "LEVELS" WebMsg.quit_to_start ]) ]

/// The ☰ button (every device): opens the menu.
def menu_button : Oak.Node WebMsg :=
    tap_button "t-menu" ["tbtn", "tbtn-small", "tbtn-top-1"] "☰" WebMsg.open_menu

def menu_tap (code : String) : WebMsg := WebMsg.tap code

/// The pause menu. Restart and autopilot are key taps the game reads on the
/// next step, which happens as soon as the menu closes.
def menu_screen (m : WebModel) : Oak.Node WebMsg :=
    Html.div [Html.id_ "menu", Html.class_ ["forge-sheet"]]
        [ Html.h2 [Html.class_ ["forge-sheet-title"]] [Html.text "Paused"],
          coop_button "menu-resume" "Resume" WebMsg.close_menu,
          coop_button "menu-restart" "Restart level" WebMsg.menu_restart,
          coop_button "menu-next" "Next level" WebMsg.menu_next,
          (if m.auto_ok then coop_button "menu-pilot" "Autopilot on/off" WebMsg.menu_pilot
           else Html.span [Html.class_ ["forge-hidden"]] List.empty),
          (if String.is_empty m.export_href
           then coop_button "menu-export" "Export level (.gltf)" WebMsg.export_level
           else Html.a [Html.id_ "export-link", Html.class_ ["forge-cbtn"], Html.attr "href" m.export_href,
                        Html.attr "download" "mo-venture-level.gltf"]
                    [Html.text "Download level.gltf"]),
          coop_button "menu-sound" (if m.sound_on then "Sound effects: on" else "Sound effects: off") WebMsg.toggle_sound,
          coop_button "menu-music" (if m.music_on then "Music: on" else "Music: off") WebMsg.toggle_music,
          coop_button "menu-quit" "Quit to start" WebMsg.quit_to_start ]

/// The start screen's "Load a level": a same-origin address, or a pasted
/// `.gltf` document (any glTF scene of boxes plays; see `level_gltf.mo`).
def import_panel (m : WebModel) : Oak.Node WebMsg :=
    Html.details [Html.id_ "import", Html.class_ ["forge-import"]]
        [ Html.summary List.empty [Html.text "Load a level (.gltf)"],
          Html.div [Html.class_ ["forge-row"]]
              [ Html.input [ Html.id_ "import-url", Html.class_ ["forge-cinput", "forge-wide"], Html.attr "type" "text",
                             Html.placeholder "/levels/my-level.gltf", Html.on_input (fn (u : String) => WebMsg.import_url_typed u),
                             Html.on "focus" ListenerFlags.none (fn (_e : WebEvent) => HandlerResult.msg (WebMsg.typing true)),
                             Html.on "blur" ListenerFlags.none (fn (_e : WebEvent) => HandlerResult.msg (WebMsg.typing false)) ],
                coop_button "import-url-go" "Load" WebMsg.import_from_url ],
          Html.textarea [ Html.id_ "import-text", Html.class_ ["forge-textarea"], Html.placeholder "…or paste a .gltf document here",
                          Html.on_input (fn (t : String) => WebMsg.import_text_typed t),
                          Html.on "focus" ListenerFlags.none (fn (_e : WebEvent) => HandlerResult.msg (WebMsg.typing true)),
                          Html.on "blur" ListenerFlags.none (fn (_e : WebEvent) => HandlerResult.msg (WebMsg.typing false)) ] List.empty,
          coop_button "import-text-go" "Load pasted level" WebMsg.import_from_text,
          (if String.is_empty m.import_note then Html.span [Html.class_ ["forge-hidden"]] List.empty
           else Html.div [Html.id_ "import-note", Html.class_ ["forge-notice"]] [Html.text m.import_note]) ]

// ── The start screen ────────────────────────────────────────────────

def account_node (m : WebModel) : Oak.Node WebMsg :=
    if m.me_state == me_signed_in then
        Html.div [Html.id_ "account", Html.class_ ["forge-account"]]
            [ Html.span List.empty [Html.text "Signed in as "],
              Html.strong [Html.id_ "account-name"] [Html.text m.me_name],
              coop_button "sign-out" "Sign out" WebMsg.sign_out ]
    else if m.me_state == me_signed_out && m.atp_form then atp_form_node m
    else if m.me_state == me_signed_out then
        Html.div [Html.id_ "account", Html.class_ ["forge-account"]]
            (List.cons (Html.span List.empty [Html.text "Sign in to play together: "])
                (List.map (fn (p : String) => provider_button p) m.providers))
    else if m.me_state == me_offline then
        Html.div [Html.id_ "account", Html.class_ ["forge-account", "forge-label"]]
            [Html.text "Offline — sign-in and co-op need the game server. Solo play works."]
    else Html.div [Html.id_ "account", Html.class_ ["forge-account", "forge-label"]] [Html.text "Checking sign-in…"]

/// The atproto handle form: the login itself runs in this page and on the
/// player's own server (`lib::online`).
def atp_form_node (m : WebModel) : Oak.Node WebMsg :=
    Html.div [Html.id_ "account", Html.class_ ["forge-account"]]
        [ Html.input [ Html.id_ "atp-handle", Html.class_ ["forge-cinput", "forge-wide"], Html.attr "type" "text",
                       Html.attr "autocapitalize" "off", Html.attr "autocomplete" "username", Html.attr "spellcheck" "false",
                       Html.placeholder "you.bsky.social", Html.on_input (fn (h : String) => WebMsg.atp_handle_typed h),
                       Html.on "focus" ListenerFlags.none (fn (_e : WebEvent) => HandlerResult.msg (WebMsg.typing true)),
                       Html.on "blur" ListenerFlags.none (fn (_e : WebEvent) => HandlerResult.msg (WebMsg.typing false)) ],
          coop_button "atp-go" "Continue" WebMsg.atp_go,
          (if String.is_empty m.atp_note then Html.span [Html.class_ ["forge-hidden"]] List.empty
           else Html.div [Html.id_ "atp-note", Html.class_ ["forge-notice"]] [Html.text m.atp_note]) ]

def provider_button (p : String) : Oak.Node WebMsg :=
    coop_button (String.concat "sign-in-" p) (provider_title p) (WebMsg.sign_in p)

def provider_title (p : String) : String :=
    match provider_of p {
        Result.ok pr => provider_label pr,
        Result.err _ => p
    }

#[terminating]
def level_cards (names : List String) (pick : I64) (i : I64) : List (Oak.Node WebMsg) :=
    match names {
        List.empty => List.empty,
        List.cons n rest =>
            List.cons
                (Html.button
                    [ Html.id_ (String.concat "level-" (I64.to_string i)),
                      Html.class_ (if i == pick then ["forge-level", "forge-level-on"] else ["forge-level"]),
                      Html.attr "type" "button", Html.on_click (WebMsg.pick_level i) ]
                    [ Html.span [Html.class_ ["forge-level-n"]] [Html.text (I64.to_string (i + 1))],
                      Html.span List.empty [Html.text n] ])
                (level_cards rest pick (i + 1))
    }

/// The start screen's co-op block: Host (the chosen level), or a code to
/// join. Both need a session at the broker, so they are disabled (with the
/// reason) when nobody is signed in.
def start_coop (m : WebModel) : Oak.Node WebMsg :=
    let can : Bool := m.me_state == me_signed_in in
    let notice : String := coop_notice m.coop in
    Html.div [Html.id_ "coop", Html.class_ ["forge-start-coop"]]
        [ Html.div [Html.class_ ["forge-coop-title"]] [Html.text "Play together"],
          Html.div [Html.class_ ["forge-row"]]
              [ Html.button [Html.id_ "coop-host", Html.class_ ["forge-cbtn"], Html.attr "type" "button",
                             Html.on_click WebMsg.host_from_start]
                    [Html.text "Host this level"],
                coop_join_field,
                Html.button [Html.id_ "coop-join", Html.class_ ["forge-cbtn"], Html.attr "type" "button",
                             Html.on_click WebMsg.join_from_start]
                    [Html.text "Join"] ],
          (if can then Html.span [Html.class_ ["forge-hidden"]] List.empty
           else Html.div [Html.class_ ["forge-label"]] [Html.text "Sign in first to host or join."]),
          (if String.is_empty notice
           then Html.span [Html.id_ "coop-notice", Html.class_ ["forge-hidden"]] List.empty
           else Html.div [Html.id_ "coop-notice", Html.class_ ["forge-notice"]] [Html.text notice]) ]

def start_help (touch : Bool) : Oak.Node WebMsg :=
    if touch
    then Html.div [Html.class_ ["forge-label", "forge-start-help"]]
             [Html.text "Left thumb: walk (tilt further to go faster) · RUN toggles running · JUMP twice for a double jump · DASH in the air · drag the scene to turn the camera · SWAP changes hero"]
    else Html.div [Html.class_ ["forge-label", "forge-start-help"]]
             [Html.text "WASD/arrows: move · Space: jump · Shift: sprint / air dash · X: ability · C: swap · right-drag, Q/E: camera · ☰: menu"]

def start_screen (m : WebModel) : Oak.Node WebMsg :=
    Html.div [Html.id_ "start", Html.class_ ["forge-sheet", "forge-start"]]
        [ Html.h1 [Html.class_ ["forge-start-title"]] [Html.text "Mo Venture"],
          account_node m,
          Html.div [Html.id_ "levels", Html.class_ ["forge-levels"]]
              (level_cards (coop_level_names m.hooks m.world) m.level_pick 0),
          Html.button [Html.id_ "start-play", Html.class_ ["forge-play"], Html.attr "type" "button",
                       Html.on_click WebMsg.play]
              [Html.text "Play"],
          start_coop m,
          import_panel m,
          start_help m.touch ]

// ── The co-op panel ─────────────────────────────────────────────────
//
// Solo: Host, and a field to join. Hosting: the code to read out, and Leave.
// Both: a line naming the peer, and the relay's last notice.

def coop_button (id : String) (label : String) (msg : WebMsg) : Oak.Node WebMsg :=
    Html.button
        [ Html.id_ id, Html.class_ ["forge-cbtn"], Html.attr "type" "button",
          Html.on_click msg ]
        [Html.text label]

/// The joining field: an ordinary text input (no key subscription of its own;
/// the window keydown handler does not care, and the room code is short).
def coop_join_field : Oak.Node WebMsg :=
    Html.input
        [ Html.id_ "coop-input", Html.class_ ["forge-cinput"], Html.attr "type" "text",
          Html.attr "maxlength" "4", Html.attr "autocomplete" "off",
          Html.attr "autocapitalize" "off", Html.attr "spellcheck" "false",
          Html.placeholder "code", Html.on_input (fn (code : String) => WebMsg.coop_code code),
          Html.on "focus" ListenerFlags.none (fn (_e : WebEvent) => HandlerResult.msg (WebMsg.typing true)),
          Html.on "blur" ListenerFlags.none (fn (_e : WebEvent) => HandlerResult.msg (WebMsg.typing false)) ]

def coop_panel (m : WebModel) : Oak.Node WebMsg :=
    let code : String := display_code m.coop in
    let notice : String := coop_notice m.coop in
    let peer : String := state_line m.coop in
    let has_code : Bool := Bool.not (String.is_empty code) in
    Html.div [Html.id_ "coop", Html.class_ ["forge-panel", "forge-coop"]]
        [ Html.div [Html.id_ "coop-title", Html.class_ ["forge-coop-title"]]
              [Html.text (if is_solo (coop_role m.coop) then "co-op" else "co-op · connected")],
          (if has_code
           then Html.div List.empty
                    [Html.span [Html.class_ ["forge-label"]] [Html.text "code "],
                     Html.span [Html.id_ "coop-code", Html.class_ ["forge-code"]] [Html.text code]]
           else Html.span [Html.id_ "coop-code", Html.class_ ["forge-hidden"]] List.empty),
          (if is_solo (coop_role m.coop)
           then Html.div List.empty [ coop_button "coop-host" "Host" WebMsg.coop_host ]
           else Html.div List.empty [ coop_button "coop-leave" "Leave" WebMsg.coop_leave ]),
          Html.div List.empty [ coop_join_field, coop_button "coop-join" "Join" WebMsg.coop_join ],
          (if String.is_empty notice
           then Html.span [Html.id_ "coop-notice", Html.class_ ["forge-hidden"]] List.empty
           else Html.div [Html.id_ "coop-notice", Html.class_ ["forge-notice"]] [Html.text notice]),
          Html.div [Html.id_ "coop-peer", Html.class_ ["forge-label"]] [Html.text peer] ]

/// The ability button says what `X` does for the controlled hero.
def ability_label (h : Hud) : String :=
    if hud_text h "hero" == "Xiaomao Mo" then "SPIN" else "SLAM"

def canvas_node : Oak.Node WebMsg :=
    Html.canvas
        [ Html.id_ "forge", Html.class_ ["forge-canvas"],
          Html.attr "tabindex" "0",
          Html.on_pointerdown canvas_down_msg,
          Html.on_pointerup canvas_up_msg,
          Html.on_pointermove canvas_move_msg,
          Html.on_pointerleave (WebMsg.pointer "leave" 0.0 0.0 0),
          Html.on "pointercancel" ListenerFlags.none canvas_cancel_hr,
          Html.on_click_with click_msg,
          Html.on "contextmenu" ({ prevent_default := true })
              (fn (_e : WebEvent) => HandlerResult.prevent WebMsg.noop),
          Html.on "wheel" ({ prevent_default := true })
              (fn (e : WebEvent) => HandlerResult.prevent (wheel_msg e)) ]
        List.empty

/// The page. `#forge` keeps its position across renders (no keys, one
/// canvas), so its GL context survives every patch.
def view (m : WebModel) : Oak.Node WebMsg :=
    let h : Hud := world_hud m.world in
    Html.div [Html.id_ "app", Html.class_ ["forge-app"]]
        [ Html.style List.empty m.css,
          canvas_node,
          panel_title h,
          panel_stats h,
          panel_message h,
          status_node m,
          Html.span [Html.id_ "picked", Html.class_ ["forge-hidden"]]
              [Html.text (I64.to_string m.picked)],
          audio_node m h,
          (if m.screen == screen_start then start_screen m
           else if m.screen == screen_menu then menu_screen m
           else play_overlay m h) ]

/// The audio bridge's input (`web/index.html` plays it): this step's sound
/// events, a counter that changes whenever there are new ones, the music
/// for the current screen and the two switches. Hidden.
def audio_node (m : WebModel) (h : Hud) : Oak.Node WebMsg :=
    let music : String := if m.screen == screen_start then "menu" else hud_text h "music" in
    Html.span [ Html.id_ "forge-audio", Html.class_ ["forge-hidden"],
                Html.attr "data-seq" (I64.to_string m.audio_seq),
                Html.attr "data-sfx" (hud_text h "sfx"),
                Html.attr "data-music" music,
                Html.attr "data-paused" (if m.screen == screen_play then "0" else "1"),
                Html.attr "data-sound" (if m.sound_on then "1" else "0"),
                Html.attr "data-music-on" (if m.music_on then "1" else "0") ] List.empty

/// A tutorial sign's card: open while the player is near a sign whose card
/// they have not closed. It does not block play.
def sign_card (m : WebModel) (h : Hud) : Oak.Node WebMsg :=
    let title : String := hud_text h "sign-title" in
    if String.is_empty title || title == m.sign_closed
    then Html.span [Html.id_ "sign-dialog", Html.class_ ["forge-hidden"]] List.empty
    else Html.div [Html.id_ "sign-dialog", Html.class_ ["forge-sign"], Html.attr "role" "dialog", Html.attr "aria-label" title]
             [ Html.div [Html.class_ ["forge-sign-title"]] [Html.text title],
               Html.div [Html.class_ ["forge-sign-body"]] [Html.text (hud_text h "sign-body")],
               tap_button "sign-ok" ["forge-cbtn", "forge-sign-ok"] "OK" (WebMsg.sign_close title) ]

/// What is over the game while playing: the finish card once the goal has
/// ended the level, or the menu button, a tutorial sign, the co-op panel and
/// the touch controls (or the key help). The co-op panel stays up after the
/// finish too, so the host can still leave the session.
def play_overlay (m : WebModel) (h : Hud) : Oak.Node WebMsg :=
    let done : Bool := finished h in
    Html.div [Html.id_ "play", Html.class_ ["forge-play-layer"]]
        [ (if done then finish_card h else Html.span [Html.class_ ["forge-hidden"]] List.empty),
          (if done then Html.span [Html.class_ ["forge-hidden"]] List.empty else menu_button),
          (if done then Html.span [Html.class_ ["forge-hidden"]] List.empty else sign_card m h),
          // In a session, or just after one (its notice says why it ended).
          (if is_solo (coop_role m.coop) && String.is_empty (coop_notice m.coop)
           then Html.span [Html.class_ ["forge-hidden"]] List.empty else coop_panel m),
          (if done then Html.span [Html.class_ ["forge-hidden"]] List.empty
           else if m.touch then touch_ui m h else help_panel m.auto_ok) ]

/// forge's own layout: the canvas fills the viewport, the HUD sits over it,
/// and the touch controls sit at the bottom corners. The oak_ui stylesheet
/// (cached in `WebModel.css` at mount) themes the panels; these rules only
/// place them.
def forge_css : String :=
    String.concat_list
        [
          "html, body { height: 100%; margin: 0; overflow: hidden; background: #8ec5f0; overscroll-behavior: none; touch-action: none; -webkit-user-select: none; user-select: none; -webkit-touch-callout: none; }\n",
          "#app { height: 100%; }\n",
          // dvh: a phone's toolbar does not cut the scene off (100vh is the
          // height WITHOUT the toolbar).
          ".forge-canvas { position: fixed; inset: 0; width: 100vw; height: 100vh; height: 100dvh; display: block; touch-action: none; outline: none; -webkit-tap-highlight-color: transparent; }\n",
          ".forge-panel { position: fixed; background: rgba(12, 24, 48, .55); color: #fff; border-radius: 10px; padding: .45rem .7rem; font-size: 14px; line-height: 1.6; pointer-events: none; z-index: 1; }\n",
          "#hud-title { top: calc(.6rem + env(safe-area-inset-top)); left: calc(4.2rem + env(safe-area-inset-left)); font-weight: 700; letter-spacing: .04em; max-width: calc(50vw - 4rem); white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }\n",
          "#hud-stats { top: calc(.6rem + env(safe-area-inset-top)); right: calc(.6rem + env(safe-area-inset-right)); gap: 1rem; }\n",
          ".forge-stat { display: flex; gap: .35rem; align-items: baseline; }\n",
          ".forge-label { opacity: .75; }\n",
          "#hud-message { top: calc(3.6rem + env(safe-area-inset-top)); left: 50%; transform: translateX(-50%); font-weight: 600; white-space: nowrap; }\n",
          "#hud-help { left: .8rem; bottom: .8rem; font-size: 13px; max-width: 64ch; }\n",
          ".forge-key, #hud-help kbd { font: 12px ui-monospace, monospace; padding: 0 .32em; border: 1px solid #9ab; border-radius: 4px; margin-right: .15em; }\n",
          ".forge-hidden { display: none; }\n",
          // The stick zone: the lower-left of the screen; the ring floats to
          // where the thumb lands.
          ".stick-zone { position: fixed; left: 0; bottom: 0; width: 50vw; height: 60vh; touch-action: none; z-index: 2; }\n",
          ".stick { pointer-events: none; position: absolute; width: 120px; height: 120px; border-radius: 50%; background: rgba(10, 20, 40, .28); border: 2px solid rgba(255, 255, 255, .35); }\n",
          ".stick-rest { left: calc(1.2rem + env(safe-area-inset-left)); bottom: calc(1.2rem + env(safe-area-inset-bottom)); opacity: .55; }\n",
          ".stick-held { opacity: 1; }\n",
          ".knob { pointer-events: none; position: absolute; left: 50%; top: 50%; width: 56px; height: 56px; margin: -28px 0 0 -28px; border-radius: 50%; background: rgba(255, 255, 255, .55); }\n",
          ".tbtn { position: fixed; z-index: 3; border-radius: 50%; border: 2px solid rgba(255, 255, 255, .5); background: rgba(10, 20, 40, .38); color: #fff; font: 700 15px system-ui, sans-serif; touch-action: none; padding: 0; }\n",
          ".tbtn-on { background: rgba(255, 196, 64, .75); color: #1b1b1b; border-color: #fff; }\n",
          "#touch, #touch *, .tbtn { user-select: none; -webkit-user-select: none; -webkit-touch-callout: none; -webkit-tap-highlight-color: transparent; }\n",
          // The right thumb's cluster: JUMP biggest at the corner, DASH,
          // ability and RUN in an arc around it; never over the stick zone.
          ".tbtn-jump { right: calc(1.2rem + env(safe-area-inset-right)); bottom: calc(1.4rem + env(safe-area-inset-bottom)); width: 92px; height: 92px; font-size: 17px; }\n",
          ".tbtn-dash { right: calc(7.6rem + env(safe-area-inset-right)); bottom: calc(1rem + env(safe-area-inset-bottom)); width: 66px; height: 66px; }\n",
          ".tbtn-ability { right: calc(6.6rem + env(safe-area-inset-right)); bottom: calc(6.4rem + env(safe-area-inset-bottom)); width: 62px; height: 62px; }\n",
          ".tbtn-run { right: calc(1.6rem + env(safe-area-inset-right)); bottom: calc(8.2rem + env(safe-area-inset-bottom)); width: 62px; height: 62px; }\n",
          ".tbtn-small { top: calc(.5rem + env(safe-area-inset-top)); width: 52px; height: 52px; font-size: 13px; border-radius: 14px; }\n",
          ".tbtn-top-1 { left: calc(.6rem + env(safe-area-inset-left)); font-size: 22px; }\n",
          ".tbtn-top-2 { right: calc(.6rem + env(safe-area-inset-right)); top: calc(3.6rem + env(safe-area-inset-top)); }\n",
          ".tbtn-top-3 { right: calc(4.2rem + env(safe-area-inset-right)); top: calc(3.6rem + env(safe-area-inset-top)); }\n",
          // Narrow portrait phones: a smaller cluster, the stats on their own row.
          "@media (max-width: 420px) { .tbtn-jump { width: 80px; height: 80px; } .tbtn-dash { right: 6.6rem; width: 58px; height: 58px; } .tbtn-ability { right: 5.6rem; bottom: 5.6rem; width: 56px; height: 56px; } .tbtn-run { bottom: 7.2rem; width: 56px; height: 56px; } .forge-panel { font-size: 13px; } #hud-stats { gap: .6rem; } }\n",
          "#coop { right: calc(.8rem + env(safe-area-inset-right)); bottom: calc(.8rem + env(safe-area-inset-bottom)); pointer-events: auto; display: flex; flex-direction: column; gap: .3rem; align-items: flex-end; }\n",
          ".forge-touch ~ #coop, #play #coop { top: calc(7rem + env(safe-area-inset-top)); bottom: auto; }\n",
          ".forge-coop-title { font-weight: 700; letter-spacing: .04em; opacity: .85; }\n",
          ".forge-code { font: 700 16px ui-monospace, monospace; letter-spacing: .18em; text-transform: uppercase; }\n",
          ".forge-cbtn { border-radius: 8px; border: 1px solid rgba(255, 255, 255, .5); background: rgba(255, 255, 255, .14); color: #fff; font: inherit; padding: .45rem .9rem; min-height: 44px; cursor: pointer; }\n",
          ".forge-cinput { width: 6rem; min-height: 44px; box-sizing: border-box; border-radius: 8px; border: 1px solid rgba(255, 255, 255, .5); background: rgba(0, 0, 0, .25); color: #fff; font: 700 16px ui-monospace, monospace; letter-spacing: .18em; text-transform: uppercase; padding: .15rem .5rem; user-select: text; -webkit-user-select: text; }\n",
          ".forge-notice { color: #ffd9a0; max-width: 32ch; }\n",
          // The start screen and the menu: a sheet over the (paused) scene.
          ".forge-sheet { position: fixed; inset: 0; z-index: 4; overflow-y: auto; -webkit-overflow-scrolling: touch; touch-action: pan-y; box-sizing: border-box; padding: calc(1rem + env(safe-area-inset-top)) calc(1rem + env(safe-area-inset-right)) calc(1rem + env(safe-area-inset-bottom)) calc(1rem + env(safe-area-inset-left)); background: linear-gradient(rgba(10, 30, 70, .78), rgba(10, 30, 70, .9)); color: #fff; font: 15px system-ui, sans-serif; display: flex; flex-direction: column; gap: .9rem; align-items: center; }\n",
          ".forge-sheet > * { width: 100%; max-width: 34rem; }\n",
          ".forge-start-title { margin: .4rem 0 0; font-size: 2.2rem; text-align: center; letter-spacing: .04em; }\n",
          ".forge-sheet-title { margin: 1rem 0 .2rem; text-align: center; }\n",
          ".forge-account { display: flex; flex-wrap: wrap; gap: .5rem; align-items: center; justify-content: center; }\n",
          ".forge-levels { display: grid; grid-template-columns: repeat(auto-fill, minmax(9.5rem, 1fr)); gap: .5rem; }\n",
          ".forge-level { display: flex; gap: .6rem; align-items: center; min-height: 52px; border-radius: 12px; border: 2px solid rgba(255, 255, 255, .25); background: rgba(255, 255, 255, .08); color: #fff; font: 600 15px system-ui, sans-serif; padding: .4rem .7rem; text-align: left; cursor: pointer; }\n",
          ".forge-level-on { border-color: #ffd36b; background: rgba(255, 211, 107, .2); }\n",
          ".forge-level-n { font: 700 18px ui-monospace, monospace; opacity: .8; }\n",
          ".forge-play { min-height: 60px; border-radius: 14px; border: none; background: #ffc840; color: #1b1b1b; font: 800 22px system-ui, sans-serif; letter-spacing: .05em; cursor: pointer; }\n",
          ".forge-start-coop { display: flex; flex-direction: column; gap: .5rem; position: static; }\n",
          ".forge-row { display: flex; flex-wrap: wrap; gap: .5rem; align-items: center; }\n",
          ".forge-start-help { font-size: 13px; text-align: center; line-height: 1.5; }\n",
          ".forge-sign { position: fixed; z-index: 3; left: 50%; transform: translateX(-50%); bottom: calc(10.5rem + env(safe-area-inset-bottom)); width: min(30rem, calc(100vw - 2rem)); box-sizing: border-box; background: rgba(250, 244, 226, .96); color: #2b2418; border-radius: 14px; padding: .8rem 1rem; box-shadow: 0 6px 24px rgba(0, 0, 0, .35); font: 15px/1.45 system-ui, sans-serif; display: flex; flex-direction: column; gap: .4rem; }\n",
          ".forge-sign-title { font-weight: 800; font-size: 17px; }\n",
          ".forge-sign-ok { align-self: flex-end; background: #3b6fd8; border-color: #3b6fd8; min-width: 5rem; }\n",
          "@media (hover: hover) and (pointer: fine) { .forge-sign { bottom: auto; top: calc(5rem + env(safe-area-inset-top)); left: auto; right: 1rem; transform: none; } }\n",
          // The finish card: the goal ended the level. Over the touch
          // controls (their z-index is 3) and the sheets (4), centred, and
          // scrollable if a short phone cannot fit it.
          ".forge-finish { position: fixed; z-index: 6; left: 50%; top: 50%; transform: translate(-50%, -50%); width: min(24rem, calc(100vw - 2rem)); box-sizing: border-box; max-height: calc(100dvh - 2rem); overflow-y: auto; background: rgba(14, 24, 50, .95); color: #fff; border-radius: 16px; padding: 1.1rem 1.2rem; box-shadow: 0 12px 48px rgba(0, 0, 0, .55); font: 15px/1.45 system-ui, sans-serif; display: flex; flex-direction: column; gap: .5rem; }\n",
          ".forge-finish-title { font-size: 1.45rem; font-weight: 800; text-align: center; }\n",
          ".forge-finish-level { text-align: center; opacity: .8; }\n",
          ".forge-stars { text-align: center; font-size: 2.1rem; line-height: 1.1; letter-spacing: .18em; color: rgba(255, 255, 255, .3); }\n",
          ".forge-star-on { color: #ffd36b; }\n",
          ".forge-finish-stat { display: flex; justify-content: space-between; gap: 1rem; }\n",
          ".forge-finish-buttons { display: flex; flex-wrap: wrap; gap: .5rem; margin-top: .2rem; }\n",
          ".forge-finish-buttons .forge-cbtn { flex: 1; min-width: 6.5rem; font-weight: 700; }\n",
          "#finish-next { background: #ffc840; border-color: #ffc840; color: #1b1b1b; }\n",
          "@media (max-width: 420px) { .forge-finish { width: calc(100vw - 1.6rem); padding: .9rem 1rem; } .forge-stars { font-size: 1.8rem; } }\n",
          "#menu .forge-cbtn { width: 100%; max-width: 20rem; font-size: 17px; box-sizing: border-box; text-align: center; text-decoration: none; }\n",
          ".forge-import summary { cursor: pointer; opacity: .85; min-height: 32px; }\n",
          ".forge-import > * { margin-top: .5rem; }\n",
          ".forge-wide { flex: 1; min-width: 10rem; letter-spacing: normal; text-transform: none; font-weight: 400; }\n",
          ".forge-textarea { width: 100%; box-sizing: border-box; min-height: 5rem; border-radius: 8px; border: 1px solid rgba(255, 255, 255, .5); background: rgba(0, 0, 0, .25); color: #fff; font: 12px ui-monospace, monospace; user-select: text; -webkit-user-select: text; }\n",
          "@media (orientation: landscape) and (max-height: 500px) { .forge-start-title { font-size: 1.5rem; margin: 0; } .forge-sheet { gap: .5rem; } .stick-zone { height: 80vh; } }\n",
          "" ]

// ── Effects ─────────────────────────────────────────────────────────

/// Bring up WebGL on the view's canvas and learn whether this is a touch
/// screen.
def setup_effect (a : App) : IO (Option WebMsg) := do {
    let assets : Assets := app_assets a;
    let canvas <- Dom.query "#forge";
    let created <- webgl_attach canvas assets;
    match created {
        Result.err e => do {
            let text : String := String.concat "forge: " e;
            let _ <- Console.log text;
            return (Option.some (WebMsg.failed text))
        },
        Result.ok r0 => do {
            let r : WebGlRenderer := r0;
            let coarse <- Media.matches "(pointer: coarse)";
            let any <- Media.matches "(any-pointer: coarse)";
            // A phone's GPU budget: a quarter of the shadow-map texels.
            let _ <- if coarse || any then webgl_set_shadow_cap r 1024 else IO.pure unit;
            let origin <- Window.origin;
            return (Option.some (WebMsg.ready r (coarse || any) (autopilot_allowed origin)))
        },
    }
}

/// The rig to view `world` with: the one a system published there (an orbit
/// camera), else the fallback.
def rig_for (rig : CameraRig) (world : World) : CameraRig := world_camera_rig world rig

def view_of (rig : CameraRig) (world : World) (vw : F64) (vh : F64) : Camera :=
    let r : CameraRig := rig_for rig world in
    rig_camera r vw vh

/// One frame: fit, step the app with this frame's input, submit the plan.
def step_effect (r : WebGlRenderer) (a : App) (rig : CameraRig) (world : World) (input : Input)
    (dt : F64) : IO (Option WebMsg) := do {
    let _ <- webgl_resize r;
    let size <- webgl_client_size r;
    let f : AppFrame := app_frame_viewed a world input dt (fn (w : World) => view_of rig w (size_width size) (size_height size));
    let plan : FramePlan := app_plan a f;
    let _ <- webgl_submit r plan;
    return (Option.some (WebMsg.stepped (frame_world f) (size_width size) (size_height size)))
}

// ── The co-op effects ───────────────────────────────────────────────
//
// A browser fetch resolves between frames and a socket completes in the
// background, so none of these waits: each starts (or polls, or reads) one
// step and returns.

/// Ask the broker for a socket ticket.
def ticket_effect : IO (Option WebMsg) := do {
    let origin <- Window.origin;
    let url : String := String.concat origin path_ws_ticket;
    let req <- Fetch.begin url 0i64 "";
    IO.pure (Option.some (WebMsg.ticket_started req))
}

/// `{"path":"/api/ws/<ticket>"}` -> `ws://origin/api/ws/<ticket>`. Anything
/// else answers `""`, which the model shows as a refusal.
def ticket_url (origin : String) (body : String) : String :=
    match Json.parse body {
        Result.err _ => "",
        Result.ok j0 =>
            let j : Json := j0 in
            match Json.get_object j {
                Result.err _ => "",
                Result.ok o =>
                    match Json.object_get "path" o {
                        Option.none => "",
                        Option.some v =>
                            match Json.get_str v {
                                Result.err _ => "",
                                Result.ok path => socket_url origin path
                            }
                    }
            }
    }

/// One poll of the ticket request: still pending means come back next frame.
def poll_ticket_effect (req : RequestId) : IO (Option WebMsg) := do {
    let state <- Fetch.poll req;
    if state == 0i64 then IO.pure (Option.some (WebMsg.poll_again))
    else if Bool.not (state == 1i64) then IO.pure (Option.some (WebMsg.coop_ticket "" "the ticket request failed"))
    else do {
        let status <- Fetch.status req;
        let body <- Fetch.read req 4096i64;
        if Bool.not (status == 200i64)
        then IO.pure (Option.some (WebMsg.coop_ticket "" (error_reason status body)))
        else do {
            let origin <- Window.origin;
            IO.pure (Option.some (WebMsg.coop_ticket (ticket_url origin body) ""))
        }
    }
}

/// Open the socket. It completes in the background, so this only stores the
/// handle; the `opened` event arrives through the per-frame drain.
def socket_effect (url : String) : IO (Option WebMsg) := do {
    let w <- WebSocket.connect url [coop_protocol_name];
    IO.pure (Option.some (WebMsg.socket_opened w))
}

def send_text_effect (w : WebSocket) (text : String) : IO (Option WebMsg) := do {
    let _ <- WebSocket.send w (WsData.text text);
    IO.pure Option.none
}

/// A socket event as the message that folds it in.
def ws_msg (ev : WsEvent) : WebMsg :=
    match ev {
        WsEvent.opened _protocol => WebMsg.net_open,
        WsEvent.message d => WebMsg.net (WsData.text_of d),
        WsEvent.closed _code reason _clean => WebMsg.net_closed reason,
        WsEvent.failed => WebMsg.net_closed "could not reach the co-op server"
    }

/// Take ONE queued event off the socket. One per frame, not a drain loop: an
/// effect that answers every queued event can re-enter the fold without ever
/// yielding (and a socket opened before a burst of frames has a long queue).
def pump_effect (w : WebSocket) : IO (Option WebMsg) := do {
    let ev <- WebSocket.next w;
    match ev {
        Option.none => IO.pure Option.none,
        Option.some e => IO.pure (Option.some (ws_msg e))
    }
}

def run_fx (fx : WebFx) : IO (Option WebMsg) :=
    match fx {
        WebFx.setup a => setup_effect a,
        WebFx.step r a rig world input dt => step_effect r a rig world input dt,
        WebFx.ticket => ticket_effect,
        WebFx.poll_ticket req => poll_ticket_effect req,
        WebFx.open_socket url => socket_effect url,
        WebFx.send_text w text => send_text_effect w text,
        WebFx.pump w => pump_effect w,
        WebFx.fetch_begin kind path method csrf => fetch_begin_effect kind path method csrf,
        WebFx.fetch_poll kind req => fetch_poll_effect kind req,
        WebFx.navigate path => navigate_effect path,
        WebFx.navigate_url url => do { let _ <- Window.navigate url; IO.pure Option.none },
        WebFx.atp_begin cfg handle => do { let t <- online_begin cfg handle; IO.pure (Option.some (WebMsg.atp_turn t)) },
        WebFx.atp_step st => do { let t <- online_step st; IO.pure (Option.some (WebMsg.atp_turn t)) },
        WebFx.atp_finish cfg => atp_finish_effect cfg,
        WebFx.xchg_begin session => do { let x <- xchg_begin session; IO.pure (Option.some (WebMsg.xchg_turn x)) },
        WebFx.xchg_step x => do { let x2 <- xchg_step x; IO.pure (Option.some (WebMsg.xchg_turn x2)) },
        WebFx.clean_url => do { let _ <- online_clean_url; IO.pure Option.none },
        WebFx.store_pref k v => do { let _ <- Storage.set k v; IO.pure Option.none },
        WebFx.load_prefs => load_prefs_effect
    }

def pref_on (o : Option String) : Bool :=
    match o {
        Option.some v => Bool.not (v == "off"),
        Option.none => true
    }

def load_prefs_effect : IO (Option WebMsg) := do {
    let snd <- Storage.get "forge.sound";
    let mus <- Storage.get "forge.music";
    IO.pure (Option.some (WebMsg.audio_prefs (pref_on snd) (pref_on mus)))
}

def atp_finish_effect (cfg : Atp.ClientConfig) : IO (Option WebMsg) := do {
    let r <- online_finish_if_callback cfg;
    match r {
        Option.none => IO.pure Option.none,
        Option.some t => IO.pure (Option.some (WebMsg.atp_turn t)),
    }
}

def fetch_begin_effect (kind : String) (path : String) (method : I64) (csrf : String) : IO (Option WebMsg) := do {
    let origin <- Window.origin;
    let headers : List (Pair String String) := (if String.is_empty csrf then List.empty else [Pair.pair "x-csrf-token" csrf]);
    let url : String := (if String.starts_with "http://" path || String.starts_with "https://" path then path else String.concat origin path);
    let req <- Fetch.begin_with url method "" headers;
    IO.pure (Option.some (WebMsg.fetch_started kind req))
}

/// A fetched body as bytes (the buffer is linear; this is its only read).
def bytebuf_list (bb : ByteBuf) : List U8 :=
    match ByteBuf.length_own bb {
        Pair.pair n b =>
            match ByteBuf.to_list_own b (U64.to_i64 n) {
                Pair.pair xs b2 => let _ := ByteBuf.free_own b2 in xs
            }
    }

/// One poll: pending answers nothing (the next frame polls again). A
/// `level:<i>` request is read as bytes (a `.glb`); everything else is text.
/// Is `kind` fetched as raw bytes rather than text? The level files and the
/// model library are `.glb`.
def bytes_fetch (kind : String) : Bool :=
    String.starts_with "level:" kind || kind == "models"

def fetch_poll_effect (kind : String) (req : RequestId) : IO (Option WebMsg) := do {
    let state <- Fetch.poll req;
    if state == 0i64 then IO.pure Option.none
    else if Bool.not (state == 1i64) then
        (if bytes_fetch kind
         then IO.pure (Option.some (WebMsg.fetched_bytes kind 0 List.empty))
         else IO.pure (Option.some (WebMsg.fetched kind 0 "")))
    else do {
        let status <- Fetch.status req;
        if bytes_fetch kind then do {
            let got <- Fetch.get_bytes (Shared.of req);
            match got {
                Option.none => IO.pure (Option.some (WebMsg.fetched_bytes kind 0 List.empty)),
                Option.some bb => IO.pure (Option.some (WebMsg.fetched_bytes kind status (bytebuf_list bb)))
            }
        }
        else do {
            let body <- Fetch.read req 65536i64;
            IO.pure (Option.some (WebMsg.fetched kind status body))
        }
    }
}

def navigate_effect (path : String) : IO (Option WebMsg) := do {
    let origin <- Window.origin;
    let _ <- Window.navigate (String.concat origin path);
    IO.pure Option.none
}

def web_host : Host IO WebFx WebMsg := Host.host run_fx

// ── The program and the exports ─────────────────────────────────────

/// The page as an Oak program over `a` and `rig` (mount only).
pub def web_program (a : App) (rig : CameraRig) (hooks : CoopHooks) : OakProgram WebModel WebMsg WebFx :=
    Program.with_subs (model_new a rig hooks) update view subscriptions

/// The program a tick needs. `Runtime.tick` reads only update/view/
/// subscriptions from it; the mounted model is in oak's state, so `init` is
/// never used after `Runtime.mount`. A blank, cheap model keeps the app and
/// the level out of the per-frame path.
pub def web_program_blank : OakProgram WebModel WebMsg WebFx :=
    Program.with_subs model_blank update view subscriptions

/// The `oak_mount` body. The hooks are the game's half of co-op (its state
/// frame, its own intent); the demo passes `coop_hooks_none`.
pub def web_mount (a : App) (rig : CameraRig) (hooks : CoopHooks) : IO Unit :=
    Runtime.mount (web_program a rig hooks)

/// The `oak_dispatch_event` body.
pub def web_dispatch (handler : I64) : IO Unit := Runtime.dispatch handler

/// The `oak_tick` body. Takes no app: the arguments would be evaluated on
/// every tick (Monad is strict), rebuilding the app and its level for a
/// value `Runtime.tick` discards.
pub def web_tick : IO Unit := Runtime.tick web_program_blank web_host
