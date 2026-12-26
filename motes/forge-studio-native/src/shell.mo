// Forge Studio's native shell: the SDL3 window, event routing and painting.
//
// Canopy's `canopy_desktop::run_widgets` is the standard loop, but it has two
// gaps this app cannot work around: its `update` cannot perform IO (opening a
// file is a shell effect), and it never exposes a raw pointer/key event (the
// next cut's viewport needs coordinates to orbit and pick). So this is a small
// local loop over the same public pieces: `shell.to_canopy` for translation,
// `canopy::dispatch_metrics` for widget state, `shell.frame_prims` for themed paint,
// and `shell.paint_font_images` for glyphs (canopy's raster text path is correct at
// this pin). It is deliberately the only file that reaches SDL3; `lib.mo` does not
// re-export it.

use std::list {}
use std::path {Path}
use std::io {IO.read_file_buf}
use init::buf {Buf, Buf.get_u8_own}
use canopy {
    Element, Event, Frame, Primitive, Point, Point.origin, Rect, Size, WidgetStates,
    WidgetStates.record_extents, MouseButton,
    FontId, FontId.of_id,
    layout_frame, layout_frame_state, Frame.prims, Frame.items, scroll_extents,
    Drawn, Drawn.key, Drawn.bounds
}
use canopy::headless {Frame.elements, Frame.rects_of}
use canopy::event {
    Routed, Routed.messages, Routed.widgets, Routed.focus_to, Routed.clipboard,
    dispatch_metrics, pointer_after
}
use canopy_layout {TextMetrics, TextMetrics.font}
use canopy_paint {Color}
use canopy_theme {Theme, Theme.bg}
use canopy_text {Font, metrics}
use canopy_raster {
    Canvas, Canvas.new, Image, Image.of_parts, Image.width, Image.height, Image.pixels,
    ImageStore, ImageStore.empty, ImageStore.add
}
use canopy_desktop::widget_loop {frame_prims}
use canopy_desktop {
    paint_font_images, show, area_of, to_canopy,
    clipboard_event, copy_to_clipboard, the_font,
    draw_once, Once, Once.make, Setup,
    Probe,
    ProbeResult,
    Summary, Summary.ok, Summary.lines, summarise
}
use sdl3 {
    init, close, ticks, wait, last_error,
    Init, Init.ok, SdlError, SdlError.message,
    Window, Window.create, Window.close, Window.width, Window.height,
    start_text_input, stop_text_input
}
use forge_studio_core::importer {studio_document_of_gltf_buf}
use forge_studio_core::document {
    StudioDocument, studio_document_world, studio_document_assets
}
use forge_studio_core::camera {
    StudioOrbit, studio_camera, studio_orbit_default, studio_orbit_same, studio_orbit_drag_speed,
    studio_orbit_zoom_speed, studio_viewport_clear
}
use forge_render {Camera, RenderColor, color_r, color_g, color_b, extract, frame_plan}
use forge_soft {
    soft_render_plan, soft_u8, soft_frame_width, soft_frame_height, soft_frame_pixels
}
use forge_math {f64_clamp}
use lib::model {
    StudioModel, StudioMsg, StudioFx,
    model_initial, model_loaded, model_failed_load, model_exported, model_export_failed, update,
    model_source, model_status, node_count_text, model_doc, model_orbit,
    model_viewport_image, model_set_viewport_image, model_doc_revision
}
use lib::view {studio_theme, view}

// ── Result ───────────────────────────────────────────────────────────

/// The window's logical size. One place, because the smoke probe lays the view
/// out at exactly the size `draw_once` opens its window at.
pub def studio_width : I64 := 1200i64
pub def studio_height : I64 := 800i64

/// The viewport drag mode the loop is in.
pub type StudioNav {
    nav_none,
    nav_orbit,
    nav_pan
}

pub instance Copy StudioNav {
    def copy (n : StudioNav) : Pair StudioNav StudioNav := Pair.pair n n
}

/// One rasterized viewport: the image, the store that holds it, and the handle
/// the view names it by. A fresh `ImageStore` always hands out handle 1.
struct RenderedViewport {
    handle : I64,
    image : Image,
    store : ImageStore
}

pub instance Copy RenderedViewport {
    def copy (v : RenderedViewport) : Pair RenderedViewport RenderedViewport := Pair.pair v v
}

/// What the last viewport raster was keyed on. A chrome-only event that leaves
/// the camera, document and pane size untouched reuses the image and skips the
/// raster entirely.
pub struct ViewportCache {
    valid : Bool,
    handle : I64,
    store : ImageStore,
    w : I64,
    h : I64,
    den : I64,
    rev : I64,
    orbit : StudioOrbit
}

pub instance Copy ViewportCache {
    def copy (c : ViewportCache) : Pair ViewportCache ViewportCache := Pair.pair c c
}

pub def viewport_cache_empty : ViewportCache :=
    { valid := false, handle := 0, store := ImageStore.empty, w := 0, h := 0, den := 1,
      rev := 0, orbit := studio_orbit_default : ViewportCache }

/// What a windowed run ended with: how many frames it presented, and why.
pub struct StudioOutcome {
    frames : I64,
    why : String
}

pub instance Copy StudioOutcome {
    def copy (o : StudioOutcome) : Pair StudioOutcome StudioOutcome := Pair.pair o o
}

pub def StudioOutcome.frames (o : StudioOutcome) : I64 := o.frames
pub def StudioOutcome.why (o : StudioOutcome) : String := o.why

def studio_outcome (frames : I64) (why : String) : StudioOutcome :=
    let o : StudioOutcome := { frames := frames, why := why } in o

pub def outcome_line (o : StudioOutcome) : String :=
    String.concat "forge-studio: "
        (String.concat (I64.to_string (StudioOutcome.frames o))
            (String.concat " frames, stopped by " (StudioOutcome.why o)))

// ── Effects ───────────────────────────────────────────────────────────

/// Read and import the file `path` names (`.gltf` or `.glb`; the importer
/// dispatches on the GLB magic). The model stays usable on failure: the sample
/// is still there and the error is shown in the centre pane.
def load_path (m : StudioModel) (path : String) : IO StudioModel := do {
    let r <- IO.read_file_buf (Path.unsafe path);
    match r {
        Result.err _ =>
            IO.pure (model_failed_load m (String.concat "cannot read " path)),
        Result.ok b =>
            IO.pure (model_loaded m path (studio_document_of_gltf_buf path (Shared.of b)))
    }
}

/// Write exported GLB bytes, then report the result in the model.
def write_glb (m : StudioModel) (path : String) (bytes : List U8) : IO StudioModel := do {
    let r <- IO.write_file_bytes (Path.unsafe path) bytes;
    match r {
        Result.err e => IO.pure (model_export_failed m path e.message),
        Result.ok _ => IO.pure (model_exported m path)
    }
}

def apply_fx (m : StudioModel) (fx : StudioFx) : IO StudioModel :=
    match fx {
        StudioFx.load_path path => load_path m path,
        StudioFx.write_glb path bytes => write_glb m path bytes
    }

/// The model to open with: the sample, or the file a positional argument
/// names. A failed read keeps the sample and shows the error.
pub def initial_model (p : Option String) : IO StudioModel :=
    match p {
        Option.none => IO.pure model_initial,
        Option.some path0 =>
            let path : String := path0 in
            load_path model_initial path
    }

// The measure names the effect list: the model is rebuilt by `apply_fx` at
// every step, so the structural rule stops at position 1.
#[terminating fxs]
def apply_fxs (m : StudioModel) (fxs : List StudioFx) : IO StudioModel :=
    match fxs {
        List.empty => IO.pure m,
        List.cons fx rest => do {
            let m2 <- apply_fx m fx;
            apply_fxs m2 rest
        }
    }

def apply_msg (m : StudioModel) (msg : StudioMsg) : IO StudioModel := do {
    let step : Pair StudioModel (List StudioFx) := update m msg;
    match step {
        Pair.pair m2 fxs => apply_fxs m2 fxs
    }
}

// The measure names the message list: the model is rebuilt by `apply_msg` at
// every step, so the structural rule stops at position 1.
#[terminating msgs]
def fold_msgs (m : StudioModel) (msgs : List StudioMsg) : IO StudioModel :=
    match msgs {
        List.empty => IO.pure m,
        List.cons msg rest => do {
            let m2 <- apply_msg m msg;
            fold_msgs m2 rest
        }
    }

// ── The viewport ──────────────────────────────────────────────────────

def max_i (a : I64) (b : I64) : I64 := if I64.lt a b then b else a

/// The first display-list entry keyed `key`.
#[terminating]
pub def find_rect (key : String) (ds : List Drawn) : Option Rect :=
    match ds {
        List.empty => Option.none,
        List.cons d rest =>
            let k : String := Drawn.key d in
            let r : Rect := Drawn.bounds d in
            if String.beq k key then Option.some r else find_rect key rest
    }

def inside_rect (p : Point) (r : Rect) : Bool :=
    p.x >= r.x && p.x < r.x + r.width && p.y >= r.y && p.y < r.y + r.height

/// Render `model`'s document through `camera` at `w` x `h`, register the image
/// in a fresh store, and return it.
def render_viewport (model : StudioModel) (camera : Camera) (w : I64) (h : I64)
    : IO (Option RenderedViewport) :=
    match model_doc model {
        Option.none => IO.pure Option.none,
        Option.some d0 => do {
            let d : StudioDocument := d0;
            let cmds := extract (studio_document_world d) camera studio_viewport_clear;
            let plan := frame_plan (studio_document_assets d) cmds;
            let f <- soft_render_plan (studio_document_assets d) plan w h;
            let img : Image :=
                Image.of_parts (soft_frame_width f) (soft_frame_height f) (soft_frame_pixels f);
            match ImageStore.add ImageStore.empty img {
                Pair.pair handle store =>
                    IO.pure (Option.some
                        ({ handle := handle, image := img, store := store } : RenderedViewport))
            }
        }
    }

/// Viewport messages for one event: pick on left press, rotate/pan on a drag,
/// zoom on the wheel while the pointer is over the pane. `pointer` is the last
/// pointer position the router saw (a wheel event carries no coordinates).
#[terminating]
def nav_msgs (ev : Event) (nav : StudioNav) (last : Point) (pointer : Point)
    (rect : Option Rect) : List StudioMsg :=
    match rect {
        Option.none => List.empty,
        Option.some r0 =>
            let r : Rect := r0 in
            match ev {
                Event.mouse_down button p =>
                    if Bool.not (inside_rect p r) then List.empty
                    else match button {
                        MouseButton.left =>
                            [StudioMsg.pick_viewport (p.x - r.x) (p.y - r.y) r.width r.height],
                        _ => List.empty
                    },
                Event.cursor_moved p =>
                    if Bool.not (inside_rect p r) then List.empty
                    else match nav {
                        StudioNav.nav_orbit =>
                            [StudioMsg.orbit_rotate
                                (0.0 - (p.x - last.x) * studio_orbit_drag_speed)
                                ((p.y - last.y) * studio_orbit_drag_speed)],
                        StudioNav.nav_pan =>
                            [StudioMsg.orbit_pan (p.x - last.x) (p.y - last.y)],
                        StudioNav.nav_none => List.empty
                    },
                Event.wheel _dx dy =>
                    if Bool.not (inside_rect pointer r) then List.empty
                    else [StudioMsg.orbit_zoom
                        (f64_clamp 0.2 5.0 (1.0 + dy * studio_orbit_zoom_speed))],
                _ => List.empty
            }
    }

/// Right press starts an orbit, middle press a pan; release ends either.
def next_nav (ev : Event) (nav : StudioNav) (rect : Option Rect) : StudioNav :=
    match rect {
        Option.none => nav,
        Option.some r0 =>
            let r : Rect := r0 in
            match ev {
                Event.mouse_down button p =>
                    if Bool.not (inside_rect p r) then nav
                    else match button {
                        MouseButton.right => StudioNav.nav_orbit,
                        MouseButton.middle => StudioNav.nav_pan,
                        MouseButton.left => nav
                    },
                Event.mouse_up _button _p => StudioNav.nav_none,
                _ => nav
            }
    }

/// The drag anchor: the event's position for pointer events, otherwise the
/// previous anchor.
def next_last (ev : Event) (last : Point) : Point :=
    match ev {
        Event.cursor_moved p => p,
        Event.mouse_down _button p => p,
        Event.mouse_up _button p => p,
        _ => last
    }

// ── Painting ──────────────────────────────────────────────────────────

/// Lay out the view, apply the theme, draw with canopy's registered font,
/// present. The face is parsed once and threaded (`canopy_text::font` rebuilds
/// its tables per call). The window, canvas, metrics, widget state and font
/// arrive as `Shared` handles: a paint reads each of them several times (two
/// layout passes, the glyph paint, the present), and a bare parameter would be
/// used more than once.
def paint_studio (sw : Shared Window) (sc : Shared Canvas) (sm : Shared TextMetrics) (t : Theme)
    (model : StudioModel) (sws : Shared WidgetStates) (sf : Shared Font) (den : I64)
    (cache : ViewportCache) : IO (Pair StudioModel ViewportCache) := do {
    let area : Rect := Shared.read sw (fn w => area_of w);
    // Pass 1: lay the current view out to find the viewport pane. The image
    // element is present even with handle 0 (canopy draws a placeholder), so
    // the rect exists before the first raster.
    let screen0 : Element StudioMsg := view model;
    let f0 : Frame StudioMsg := Shared.read sm (fn m => Shared.read sws (fn widgets =>
        layout_frame_state m widgets screen0 area));
    let rectOpt : Option Rect := find_rect "viewport#image" (Frame.prims f0);
    let chosen <- match rectOpt {
        Option.none => IO.pure (Pair.pair (model_set_viewport_image model 0) viewport_cache_empty),
        Option.some r0 => do {
            let r : Rect := r0;
            let pane_w : I64 := max_i (F64.to_i64 r.width) 1;
            let pane_h : I64 := max_i (F64.to_i64 r.height) 1;
            let rw : I64 := max_i (I64.div pane_w (max_i den 1)) 1;
            let rh : I64 := max_i (I64.div pane_h (max_i den 1)) 1;
            let rev : I64 := model_doc_revision model;
            let orbit : StudioOrbit := model_orbit model;
            if cache.valid && I64.beq cache.w rw && I64.beq cache.h rh && I64.beq cache.den den
                && I64.beq cache.rev rev && studio_orbit_same cache.orbit orbit
            then IO.pure (Pair.pair model cache)
            else do {
                let camera : Camera :=
                    studio_camera orbit (I64.to_f64 pane_w) (I64.to_f64 pane_h);
                let vp <- render_viewport model camera rw rh;
                match vp {
                    Option.none =>
                        IO.pure (Pair.pair (model_set_viewport_image model 0)
                            viewport_cache_empty),
                    Option.some v0 => do {
                        let v : RenderedViewport := v0;
                        let cache2 : ViewportCache :=
                            { valid := true, handle := v.handle, store := v.store,
                              w := rw, h := rh, den := den, rev := rev, orbit := orbit
                              : ViewportCache };
                        IO.pure (Pair.pair (model_set_viewport_image model v.handle) cache2)
                    }
                }
            }
        }
    };
    match chosen {
        Pair.pair model2 cache2 => do {
            // Pass 2: rebuild with the real handle and paint. The geometry is
            // unchanged (the handle is not a size), so the rect is the same.
            // The match binders are rebound through annotated lets: the
            // collector attributes match-arm binders to the constructor's
            // generic field, so `model2`/`cache2` would read as affine even
            // though both types are `Copy`.
            let m2 : StudioModel := model2;
            let vc2 : ViewportCache := cache2;
            let screen : Element StudioMsg := view m2;
            let f : Frame StudioMsg := Shared.read sm (fn m => Shared.read sws (fn widgets =>
                layout_frame_state m widgets screen area));
            let prims : List Primitive := frame_prims (Frame.items f) t;
            let store : ImageStore := if vc2.valid then vc2.store else ImageStore.empty;
            let _ <- Shared.read sc (fn c => Shared.read sm (fn m => Shared.read sf (fn font =>
                paint_font_images c prims store (Theme.bg t)
                    (FontId.of_id (TextMetrics.font m)) font)));
            let _ <- Shared.read sw (fn w => Shared.read sc (fn c => show w c));
            IO.pure (Pair.pair m2 vc2)
        }
    }
}

// ── Event routing ─────────────────────────────────────────────────────

def is_text_field (e : Element StudioMsg) : Bool :=
    match e {
        Element.text_input _ _ _ _ _ => true,
        _ => false
    }

#[terminating]
def field_at (es : List (Element StudioMsg)) (i : I64) : Bool :=
    match es {
        List.empty => false,
        List.cons e rest =>
            if I64.beq i 0i64 then is_text_field e
            else field_at rest (I64.sub i 1i64)
    }

/// Start SDL's text input while a field has focus, stop it otherwise. Without
/// this an IME never shows its composition window and committed text never
/// arrives; printable keys alone are not text input.
def studio_text_input_sync (w : Window) (es : List (Element StudioMsg))
    (focused : I64) : IO Bool :=
    if field_at es focused
    then start_text_input w
    else stop_text_input w

/// A copy/cut chord is translated into the clipboard event only when a text
/// field has focus, exactly as `canopy_desktop::widget_loop` does.
def chord_for (ev : Event) (es : List (Element StudioMsg)) (focused : I64)
    : IO (Option Event) :=
    match ev {
        Event.key_down key mods repeat =>
            if Bool.not repeat && field_at es focused
            then clipboard_event key mods
            else IO.pure Option.none,
        _ => IO.pure Option.none
    }

def moved_focus (r : Routed StudioMsg) (current : I64) : I64 :=
    let asked : I64 := Routed.focus_to r in
    if I64.lt asked 0i64 then current else asked

def studio_time_is_up (quit_after_ms : I64) (started : I64) : Bool :=
    Bool.not (I64.beq quit_after_ms 0i64)
        && I64.gt (I64.sub (ticks unit) started) quit_after_ms

// ── The loop ───────────────────────────────────────────────────────────

def finish (sw : Shared Window) (frames : I64) (why : String) : IO (Result String StudioOutcome) := do {
    Shared.read sw (fn w => Window.close w);
    close unit;
    IO.pure (Result.ok (studio_outcome frames why))
}

#[partial]
def loop (sw : Shared Window) (sc : Shared Canvas) (sm : Shared TextMetrics) (t : Theme)
    (model : StudioModel) (sws : Shared WidgetStates) (sf : Shared Font)
    (focused : I64) (pointer : Point) (nav : StudioNav) (last : Point)
    (cache : ViewportCache)
    (frames : I64) (started : I64) (quit_after_ms : I64) (pnw : I64) (pnh : I64)
    : IO (Result String StudioOutcome) := do {
    if studio_time_is_up quit_after_ms started
    then finish sw frames "quit_after_ms"
    else do {
        // Block on events when idle; a pending resize, or a `--quit-after`
        // budget, needs a short timeout so it can be applied on the next quiet
        // iteration. The pending size arrives as two `I64`s rather than a
        // `Pair`: a `Pair` is not `Copy`, and the size is read twice (the
        // timeout, then the idle arm), so one destructuring would not cover
        // both reads.
        let timeout : I64 :=
            if Bool.and (I64.beq pnw 0i64) (I64.beq pnh 0i64)
            then (if I64.beq quit_after_ms 0i64 then 0i64 - 1i64 else 16i64)
            else 16i64;
        let ev <- wait timeout;
        match ev {
            Option.none => do {
                if Bool.and (I64.beq pnw 0i64) (I64.beq pnh 0i64)
                then loop sw sc sm t model sws sf focused pointer nav last cache
                    frames started quit_after_ms pnw pnh
                else do {
                    let cw : I64 := if I64.lt pnw 320i64 then 320i64 else pnw;
                    let ch : I64 := if I64.lt pnh 240i64 then 240i64 else pnh;
                    let _ <- Shared.read sw (fn w => Window.close w);
                    let opened <- Window.create "Forge Studio" cw ch;
                    match opened {
                        Result.err e => do {
                            close unit;
                            IO.pure (Result.err (String.concat
                                "SDL_CreateWindow failed: " (SdlError.message e)))
                        },
                        Result.ok w2 => do {
                            let c2 <- Canvas.new cw ch;
                            let sw2 : Shared Window := Shared.of w2;
                            let sc2 : Shared Canvas := Shared.of c2;
                            let pair2 <- paint_studio sw2 sc2 sm t model sws sf 1i64 cache;
                            match pair2 {
                                Pair.pair model2 cache2 => do {
                                    let m2 : StudioModel := model2;
                                    let vc2 : ViewportCache := cache2;
                                    loop sw2 sc2 sm t m2 sws sf focused pointer
                                        StudioNav.nav_none Point.origin vc2
                                        frames started quit_after_ms 0i64 0i64
                                }
                            }
                        }
                    }
                }
            },
            Option.some sev =>
                match Shared.read sw (fn w => to_canopy w sev) {
                    Option.none =>
                        loop sw sc sm t model sws sf focused pointer nav last cache
                            frames started quit_after_ms pnw pnh,
                    Option.some cev =>
                        handle_ev sw sc sm t model sws sf focused pointer nav last
                            cache frames started quit_after_ms pnw pnh (Shared.of cev)
                }
        }
    }
}

// The event loop is genuine general recursion (it runs until the user quits),
// so `#[partial]` is the honest label for both partners. The window, canvas,
// metrics, widget state, font and the event itself arrive as `Shared` handles:
// each is read several times per turn, and a bare binder would be used more
// than once (wrapping a value spends its single use, so the event is wrapped
// by the caller and matched here inside a read). `close_requested` and
// `resized` are matched here rather than in `loop`, so the event is passed on
// exactly once.
#[partial]
def handle_ev (sw : Shared Window) (sc : Shared Canvas) (sm : Shared TextMetrics) (t : Theme)
    (model : StudioModel) (sws : Shared WidgetStates) (sf : Shared Font)
    (focused : I64) (pointer : Point) (nav : StudioNav) (last : Point)
    (cache : ViewportCache)
    (frames : I64) (started : I64) (quit_after_ms : I64) (pnw : I64) (pnh : I64)
    (sev : Shared Event) : IO (Result String StudioOutcome) :=
    Shared.read sev (fn e => match e {
        Event.close_requested => finish sw frames "close_requested",
        Event.resized sz _ => do {
            let sz2 : Size := sz;
            loop sw sc sm t model sws sf focused pointer nav last cache
                frames started quit_after_ms (F64.to_i64 sz2.width) (F64.to_i64 sz2.height)
        },
        _ => do {
            let area : Rect := Shared.read sw (fn w => area_of w);
            let screen : Element StudioMsg := view model;
            let sscreen : Shared (Element StudioMsg) := Shared.of screen;
            // Layout first, so a scroll region knows how far its content runs; a wheel
            // or drag then clamps against a real maximum instead of zero.
            let ws0 : WidgetStates := Shared.read sws (fn widgets => Shared.read sm (fn m =>
                Shared.read sscreen (fn s =>
                    WidgetStates.record_extents widgets (scroll_extents m s area))));
            let sws0 : Shared WidgetStates := Shared.of ws0;
            let f : Frame StudioMsg := Shared.read sm (fn m => Shared.read sws0 (fn ws =>
                Shared.read sscreen (fn s => layout_frame_state m ws s area)));
            let sf_ : Shared (Frame StudioMsg) := Shared.of f;
            let vpRect : Option Rect := Shared.read sf_ (fn fr =>
                find_rect "viewport#image" (Frame.prims fr));
            let svpRect : Shared (Option Rect) := Shared.of vpRect;
            let vpmsgs : List StudioMsg := Shared.read sev (fn e => Shared.read svpRect (fn r =>
                nav_msgs e nav last pointer r));
            let nav2 : StudioNav := Shared.read sev (fn e => Shared.read svpRect (fn r =>
                next_nav e nav r));
            let last2 : Point := Shared.read sev (fn e => next_last e last);
            let dispatched <- Shared.read sev (fn e => do {
                let chord <- chord_for e (Shared.read sf_ (fn fr => Frame.elements fr)) focused;
                let routed_ev : Event :=
                    match chord {
                        Option.some cev => cev,
                        Option.none => e
                    };
                let srev : Shared Event := Shared.of routed_ev;
                let routed : Routed StudioMsg := Shared.read sm (fn m => Shared.read sf_ (fn fr =>
                    Shared.read sws0 (fn ws => Shared.read srev (fn rev =>
                        dispatch_metrics m (Frame.elements fr) (Frame.rects_of fr) ws
                            focused pointer rev))));
                let pointer2 : Point := Shared.read srev (fn rev => pointer_after pointer rev);
                IO.pure (Pair.pair routed pointer2)
            });
            match dispatched {
                Pair.pair routed pointer2 => do {
                    let srouted : Shared (Routed StudioMsg) := Shared.of routed;
                    copy_to_clipboard (Shared.read srouted (fn r => Routed.clipboard r));
                    let focused2 : I64 := Shared.read srouted (fn r => moved_focus r focused);
                    let _ <- Shared.read sw (fn w => Shared.read sf_ (fn fr =>
                        studio_text_input_sync w (Frame.elements fr) focused2));
                    let sws2 : Shared WidgetStates :=
                        Shared.of (Shared.read srouted (fn r => Routed.widgets r));
                    let model2 <- fold_msgs model
                        (List.append (Shared.read srouted (fn r => Routed.messages r)) vpmsgs);
                    // A drag re-renders the viewport at a third of the pane's
                    // resolution; the release repaints it at full resolution. The CPU
                    // fill is dominated by per-pixel runtime calls, so the pixel count
                    // is the lever.
                    let den : I64 := match nav2 {
                        StudioNav.nav_none => 1i64,
                        _ => 3i64
                    };
                    let pair3 <- paint_studio sw sc sm t model2 sws2 sf den cache;
                    match pair3 {
                        Pair.pair model3 cache2 => do {
                            let m3 : StudioModel := model3;
                            let vc2 : ViewportCache := cache2;
                            loop sw sc sm t m3 sws2 sf focused2 pointer2 nav2 last2 vc2
                                (I64.add frames 1i64) started quit_after_ms pnw pnh
                        }
                    }
                }
            }
        }
    })

// ── Opening the window ────────────────────────────────────────────────

def open_canvas (w : Window) (initial : StudioModel) (quit_after_ms : I64)
    : IO (Result String StudioOutcome) := do {
    let sw : Shared Window := Shared.of w;
    let sm : Shared TextMetrics := Shared.of (metrics unit);
    let t : Theme := studio_theme unit;
    // Logical size, matching the window texture `Window.create` allocates. A
    // density-scaled canvas has a larger row pitch than the texture, so only
    // its top-left logical region reaches the texture and the extra pixels are
    // wasted; true HiDPI needs an sdl3 high-density window and a texture at
    // pixel size. `Window.size` reads both extents in one use of the window.
    let c <- Shared.read sw (fn w => match Window.size w { Pair.pair ww wh => Canvas.new ww wh });
    let sc : Shared Canvas := Shared.of c;
    let sws : Shared WidgetStates := Shared.of WidgetStates.empty;
    let focused : I64 := 0i64 - 1i64;
    let sf : Shared Font := Shared.of (the_font unit);
    let pair0 <- paint_studio sw sc sm t initial sws sf 1i64 viewport_cache_empty;
    let started : I64 := ticks unit;
    match pair0 {
        Pair.pair model0 cache0 =>
            loop sw sc sm t model0 sws sf focused Point.origin StudioNav.nav_none Point.origin
                cache0 1i64 started quit_after_ms 0i64 0i64
    }
}

def open_window (initial : StudioModel) (quit_after_ms : I64)
    : IO (Result String StudioOutcome) := do {
    let opened <- Window.create "Forge Studio" studio_width studio_height;
    match opened {
        Result.err e => do {
            close unit;
            IO.pure (Result.err
                (String.concat "SDL_CreateWindow failed: " (SdlError.message e)))
        },
        Result.ok w => open_canvas w initial quit_after_ms
    }
}

/// Open the Studio window and route until the user closes it.
pub def run_studio (initial : StudioModel) (quit_after_ms : I64)
    : IO (Result String StudioOutcome) := do {
    let inited <- init unit;
    match Init.ok inited {
        false => do {
            let e <- last_error unit;
            IO.pure (Result.err (String.concat "SDL_Init failed: " e))
        },
        true => open_window initial quit_after_ms
    }
}

// ── The offscreen pixel gate ────────────────────────────────────────────

#[terminating]
def print_lines (ls : List String) : IO Unit :=
    match ls {
        List.empty => IO.pure unit,
        List.cons l rest => do {
            IO.println l;
            print_lines rest
        }
    }

def fail_smoke (why : String) : IO I64 := do {
    IO.println (String.concat "forge-studio: smoke failed: " why);
    IO.pure 1i64
}

/// The four samples. `draw_once` paints the RAW display list (there is no
/// theme pass in `canopy_desktop::probe`), so a card or button contributes only
/// its text here -- the expected background for these rects is the page
/// background, and ink inside one means glyphs actually landed.
def probes_of (row : Rect) (insp : Rect) (status : Rect) (bg : Color) : List Probe := [
    Probe.ink_in (F64.to_i64 row.x) (F64.to_i64 row.y)
        (F64.to_i64 row.width) (F64.to_i64 row.height) bg "the first tree row drew ink",
    Probe.ink_in (F64.to_i64 insp.x) (F64.to_i64 insp.y)
        (F64.to_i64 insp.width) (F64.to_i64 insp.height) bg "the inspector drew ink",
    Probe.ink_in (F64.to_i64 status.x) (F64.to_i64 status.y)
        (F64.to_i64 status.width) (F64.to_i64 status.height) bg "the status bar drew ink",
    Probe.at (I64.sub studio_width 50i64) 60i64 bg "the top-right corner is clear"
]

def setup_of (m : TextMetrics) (bg : Color) : Setup :=
    let s : Setup := {
        title := "Forge Studio",
        width := studio_width,
        height := studio_height,
        metrics := m,
        background := bg
    } in s

def smoke_probe (m : TextMetrics) (t : Theme) (initial : StudioModel) (row : Rect) (insp : Rect) (r3 : Rect) : IO I64 := do {
    let bg : Color := Theme.bg t;
    let screen : Element StudioMsg := view initial;
    let setup : Setup := setup_of m bg;
    let result <- draw_once (Once.make setup screen (probes_of row insp r3 bg));
    match result {
        ProbeResult.no_window => fail_smoke "no window for the pixel probe",
        ProbeResult.sampled ss => do {
            let summary : Summary := summarise ss;
            let h := Shared.of summary;
            let ok : Bool := Shared.read h (fn s => Summary.ok s);
            let lines : List String := Shared.read h (fn s => Summary.lines s);
            print_lines lines;
            if ok then do {
                IO.println "forge-studio: pixels OK";
                IO.pure 0i64
            } else IO.pure 1i64
        }
    }
}

/// The three display-list keys the smoke probe needs, found in ONE walk (a
/// `List` is affine, so three `find_key` calls cannot share `ds`).
pub type Found {
    found (row : Option Rect) (insp : Option Rect) (status : Option Rect) (vp : Option Rect)
}

pub instance Copy Found {
    def copy (f : Found) : Pair Found Found := Pair.pair f f
}

def first_of (key : String) (want : String) (r : Rect) (current : Option Rect) : Option Rect :=
    match current {
        Option.some x => Option.some x,
        Option.none => if String.beq key want then Option.some r else Option.none
    }

#[terminating]
def find_four (ds : List Drawn) (k1 : String) (k2 : String) (k3 : String) (k4 : String)
    (acc : Found) : Found :=
    match ds {
        List.empty => acc,
        List.cons d rest =>
            let key : String := Drawn.key d in
            let r : Rect := Drawn.bounds d in
            match acc {
                Found.found rowOpt inspOpt statusOpt vpOpt =>
                    find_four rest k1 k2 k3 k4
                        (Found.found
                            (first_of key k1 r rowOpt)
                            (first_of key k2 r inspOpt)
                            (first_of key k3 r statusOpt)
                            (first_of key k4 r vpOpt))
            }
    }

/// Pixels that differ from the viewport clear colour, in the rasterized image.
/// Tail-recursive with an accumulator: a non-tail `acc + count_ink ...` over a
/// full pane overflows the stack. The index counts up toward `n`, so
/// `#[partial]` is the honest label.
#[partial]
def count_ink (px : Shared (Buf U8)) (i : I64) (n : I64)
    (r : I64) (g : I64) (b : I64) (acc : I64) : I64 :=
    if I64.gt i (n - 1)
    then acc
    else
        let at : I64 := i * 4 in
        let rr : I64 := Shared.read px (fn buf =>
            match Buf.get_u8_own buf at { Pair.pair v _ => U8.to_i64 v }) in
        let gg : I64 := Shared.read px (fn buf =>
            match Buf.get_u8_own buf (at + 1) { Pair.pair v _ => U8.to_i64 v }) in
        let bb : I64 := Shared.read px (fn buf =>
            match Buf.get_u8_own buf (at + 2) { Pair.pair v _ => U8.to_i64 v }) in
        let same : Bool :=
            Bool.and (I64.beq rr r) (Bool.and (I64.beq gg g) (I64.beq bb b)) in
        let next : I64 := if same then acc else I64.add acc 1i64 in
        count_ink px (i + 1) n r g b next

/// Rasterize the sample viewport through the same path the window uses and
/// assert geometry landed. This is the viewport half of the gate; the four
/// SDL probes below cover the chrome.
def viewport_smoke (model : StudioModel) (r : Rect) : IO I64 := do {
    let pane_w : I64 := max_i (F64.to_i64 r.width) 1;
    let pane_h : I64 := max_i (F64.to_i64 r.height) 1;
    let camera : Camera :=
        studio_camera (model_orbit model) (I64.to_f64 pane_w) (I64.to_f64 pane_h);
    let t0 <- IO.epoch_time_nano;
    let vp <- render_viewport model camera pane_w pane_h;
    let t1 <- IO.epoch_time_nano;
    let ms : I64 := I64.div (I64.sub t1 t0) 1000000i64;
    match vp {
        Option.none => fail_smoke "the viewport did not render",
        Option.some v0 => do {
            let v : RenderedViewport := v0;
            let w : I64 := Image.width v.image;
            let h : I64 := Image.height v.image;
            let ink : I64 := count_ink (Image.pixels v.image) 0 (w * h)
                (U8.to_i64 (soft_u8 (color_r studio_viewport_clear)))
                (U8.to_i64 (soft_u8 (color_g studio_viewport_clear)))
                (U8.to_i64 (soft_u8 (color_b studio_viewport_clear))) 0i64;
            let _ <- IO.println (String.concat_list
                ["forge-studio: viewport ", I64.to_string w, "x", I64.to_string h,
                    ", ink=", I64.to_string ink, ", ", I64.to_string ms, " ms"]);
            if I64.lt ink 50i64
            then fail_smoke "the viewport rendered no geometry"
            else IO.pure 0i64
        }
    }
}

/// Lay the sample view out at the window's default size and assert the panes
/// painted. This is the gate `monad script native-smoke` runs; it needs no
/// display because `draw_once` is driven under `SDL_VIDEO_DRIVER=offscreen`.
pub def smoke (initial : StudioModel) : IO I64 := do {
    let sm : Shared TextMetrics := Shared.of (metrics unit);
    let t : Theme := studio_theme unit;
    let status : String := model_status initial;
    let _ <- IO.println (String.concat_list
        ["forge-studio: smoke source=", model_source initial,
            " status=", status, " nodes=", node_count_text initial]);
    if Bool.not (String.beq status "ready")
    then fail_smoke (String.concat "the initial document did not load: " status)
    else do {
            let screen : Element StudioMsg := view initial;
            let area : Rect := { x := 0.0, y := 0.0,
                width := I64.to_f64 studio_width, height := I64.to_f64 studio_height };
            let f : Frame StudioMsg := Shared.read sm (fn m => layout_frame m screen area);
            let ds : List Drawn := Frame.prims f;
            let found : Found :=
                find_four ds "node-0#button" "inspector#card" "statusbar#card" "viewport#image"
                    (Found.found Option.none Option.none Option.none Option.none);
            match found {
                Found.found rowOpt inspOpt statusOpt vpOpt =>
                    match rowOpt {
                        Option.none => fail_smoke "the tree row key node-0#button was not laid out",
                        Option.some row0 =>
                            let row : Rect := row0 in
                            match inspOpt {
                                Option.none => fail_smoke "the inspector card key was not laid out",
                                Option.some insp0 =>
                                    let insp : Rect := insp0 in
                                    match statusOpt {
                                        Option.none => fail_smoke "the status bar key was not laid out",
                                        Option.some status0 =>
                                            let status_rect : Rect := status0 in
                                            match vpOpt {
                                                Option.none =>
                                                    fail_smoke "the viewport image key was not laid out",
                                                Option.some vp0 => do {
                                                    let vp : Rect := vp0;
                                                    let code <- viewport_smoke initial vp;
                                                    if I64.beq code 0i64
                                                    then Shared.read sm (fn m =>
                                                        smoke_probe m t initial row insp status_rect)
                                                    else IO.pure code
                                                }
                                            }
                                    }
                            }
                    }
            }
    }
}
