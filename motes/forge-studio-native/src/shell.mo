// Forge Studio's native shell: the SDL3 window, event routing and painting.
//
// Canopy's `canopy_desktop::run_widgets` is the standard loop, but it has two
// gaps this app cannot work around: its `update` cannot perform IO (opening a
// file is a shell effect), and it never exposes a raw pointer/key event (the
// next cut's viewport needs coordinates to orbit and pick). So this is a small
// local loop over the same public pieces: `shell.to_canopy` for translation,
// `canopy::dispatch` for widget state, `shell.frame_prims` for themed paint, and
// `lib::studio_text` for glyphs (canopy_raster's own text path mirrors every mask). It is
// deliberately the only file that reaches SDL3; `lib.mo` does not re-export it.

use std::list {}
use std::path {Path}
use canopy {
    Element, Event, Frame, Primitive, Point, Point.origin, Rect, WidgetStates,
    layout_frame, Frame.prims,
    Drawn, Drawn.key, Drawn.bounds
}
use canopy::headless {Frame.elements, Frame.rects_of}
use canopy::event {
    Routed, Routed.messages, Routed.widgets, Routed.focus_to, Routed.clipboard,
    dispatch, pointer_after
}
use canopy_layout {TextMetrics}
use canopy_paint {Color}
use canopy_theme {Theme, Theme.bg}
use canopy_text {metrics}
use canopy_raster {Canvas, Canvas.new}
use canopy_desktop {
    frame_of, frame_prims, show, area_of, to_canopy,
    clipboard_event, copy_to_clipboard, the_font,
    draw_once, Once, Once.make, Setup,
    Probe,
    ProbeResult,
    Summary, Summary.ok, Summary.lines, summarise
}
use sdl3 {
    init, close, ticks, wait, last_error,
    Init, Init.ok, SdlError, SdlError.message,
    Window, Window.create, Window.close, Window.width, Window.height
}
use forge_studio_core::importer {studio_document_of_gltf_buf}
use lib::model {
    StudioModel, StudioMsg, StudioFx,
    model_initial, model_loaded, model_failed_load, model_exported, model_export_failed, update,
    model_source, model_status, node_count_text
}
use lib::view {studio_theme, view}
use lib::studio_text {
    StudioTextRenderer, studio_text_renderer_make, studio_text_paint, studio_text_probe
}

// ── Result ───────────────────────────────────────────────────────────

/// The window's logical size. One place, because the smoke probe lays the view
/// out at exactly the size `draw_once` opens its window at.
pub def studio_width : I64 := 1200i64
pub def studio_height : I64 := 800i64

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

#[terminating]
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

#[terminating]
def fold_msgs (m : StudioModel) (msgs : List StudioMsg) : IO StudioModel :=
    match msgs {
        List.empty => IO.pure m,
        List.cons msg rest => do {
            let m2 <- apply_msg m msg;
            fold_msgs m2 rest
        }
    }

// ── Painting ──────────────────────────────────────────────────────────

/// Lay out the view, apply the theme, draw with the corrected text renderer,
/// present. Returns the renderer so its glyph-mask cache survives the frame.
def paint_studio (w : Window) (c : Canvas) (m : TextMetrics) (t : Theme)
    (model : StudioModel) (widgets : WidgetStates) (r : StudioTextRenderer)
    : IO StudioTextRenderer := do {
    let area : Rect := area_of w;
    let screen : Element StudioMsg := view model;
    let f : Frame StudioMsg := layout_frame m screen area;
    let prims : List Primitive :=
        frame_prims (frame_of m screen area) (Frame.prims f) widgets t;
    let r2 <- studio_text_paint r c (Theme.bg t) prims;
    let _ <- show w c;
    IO.pure r2
}

/// The "no pending resize" size; a real request is clamped above zero.
def no_resize : Pair I64 I64 := Pair.pair 0i64 0i64

// ── Event routing ─────────────────────────────────────────────────────

def is_text_field (e : Element StudioMsg) : Bool :=
    match e {
        Element.text_input _ _ _ => true,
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

def finish (w : Window) (frames : I64) (why : String) : IO (Result String StudioOutcome) := do {
    Window.close w;
    close unit;
    IO.pure (Result.ok (studio_outcome frames why))
}

#[terminating]
def loop (w : Window) (c : Canvas) (m : TextMetrics) (t : Theme)
    (model : StudioModel) (widgets : WidgetStates) (r : StudioTextRenderer)
    (focused : I64) (pointer : Point)
    (frames : I64) (started : I64) (quit_after_ms : I64) (pending : Pair I64 I64)
    : IO (Result String StudioOutcome) := do {
    if studio_time_is_up quit_after_ms started
    then finish w frames "quit_after_ms"
    else do {
        let ev <- wait 16i64;
        match ev {
            Option.none =>
                match pending {
                    Pair.pair nw nh =>
                        if Bool.and (I64.beq nw 0i64) (I64.beq nh 0i64)
                        then loop w c m t model widgets r focused pointer
                            frames started quit_after_ms no_resize
                        else do {
                            let cw : I64 := if I64.lt nw 320i64 then 320i64 else nw;
                            let ch : I64 := if I64.lt nh 240i64 then 240i64 else nh;
                            Window.close w;
                            let opened <- Window.create "Forge Studio" cw ch;
                            match opened {
                                Result.err e => do {
                                    close unit;
                                    IO.pure (Result.err (String.concat
                                        "SDL_CreateWindow failed: " (SdlError.message e)))
                                },
                                Result.ok w2 => do {
                                    let c2 <- Canvas.new cw ch;
                                    let r2 <- paint_studio w2 c2 m t model widgets r;
                                    loop w2 c2 m t model widgets r2 focused pointer
                                        frames started quit_after_ms no_resize
                                }
                            }
                        }
                },
            Option.some sev =>
                match to_canopy w sev {
                    Option.none =>
                        loop w c m t model widgets r focused pointer
                            frames started quit_after_ms pending,
                    Option.some cev =>
                        match cev {
                            Event.close_requested => finish w frames "close_requested",
                            Event.resized sz _ =>
                                loop w c m t model widgets r focused pointer
                                    frames started quit_after_ms
                                    (Pair.pair (F64.to_i64 sz.width) (F64.to_i64 sz.height)),
                            _ => handle_ev w c m t model widgets r focused pointer
                                frames started quit_after_ms pending cev
                        }
                }
        }
    }
}

/// `canopy::event::dispatch`, bound through a typed function value.
///
/// A bare `dispatch` in this program is ambiguous: `canopy_desktop`'s
/// `desktop.mo` declares a private `dispatch (w : Window) ...`, and the
/// whole-program name resolution can pick it for the bare name (PLAN.md's
/// G19/G25 family). The annotation here forces the routing signature, so the
/// call cannot resolve to the window-opening one.
def route_dispatch (es : List (Element StudioMsg)) (rs : List Rect)
    (ws : WidgetStates) (focused : I64) (at : Point) (ev : Event) : Routed StudioMsg :=
    let f : (List (Element StudioMsg) -> List Rect -> WidgetStates -> I64 -> Point -> Event -> Routed StudioMsg) := dispatch in
    f es rs ws focused at ev

#[terminating]
def handle_ev (w : Window) (c : Canvas) (m : TextMetrics) (t : Theme)
    (model : StudioModel) (widgets : WidgetStates) (r : StudioTextRenderer)
    (focused : I64) (pointer : Point)
    (frames : I64) (started : I64) (quit_after_ms : I64) (pending : Pair I64 I64)
    (ev : Event) : IO (Result String StudioOutcome) := do {
    let f : Frame StudioMsg := layout_frame m (view model) (area_of w);
    let chord <- chord_for ev (Frame.elements f) focused;
    let routed_ev : Event :=
        match chord {
            Option.some cev => cev,
            Option.none => ev
        };
    let routed : Routed StudioMsg :=
        route_dispatch (Frame.elements f) (Frame.rects_of f) widgets focused pointer routed_ev;
    copy_to_clipboard (Routed.clipboard routed);
    let focused2 : I64 := moved_focus routed focused;
    let widgets2 : WidgetStates := Routed.widgets routed;
    let model2 <- fold_msgs model (Routed.messages routed);
    let pointer2 : Point := pointer_after pointer routed_ev;
    let r2 <- paint_studio w c m t model2 widgets2 r;
    loop w c m t model2 widgets2 r2 focused2 pointer2 (I64.add frames 1i64) started
        quit_after_ms pending
}

// ── Opening the window ────────────────────────────────────────────────

def open_canvas (w : Window) (initial : StudioModel) (quit_after_ms : I64)
    : IO (Result String StudioOutcome) := do {
    let m : TextMetrics := metrics unit;
    let t : Theme := studio_theme unit;
    // Logical size, matching the window texture `Window.create` allocates. A
    // density-scaled canvas has a larger row pitch than the texture, so only
    // its top-left logical region reaches the texture and the extra pixels are
    // wasted; true HiDPI needs an sdl3 high-density window and a texture at
    // pixel size.
    let c <- Canvas.new (Window.width w) (Window.height w);
    let widgets : WidgetStates := WidgetStates.empty;
    let focused : I64 := 0i64 - 1i64;
    let r : StudioTextRenderer := studio_text_renderer_make (Shared.of (the_font unit));
    let r2 <- paint_studio w c m t initial widgets r;
    let started : I64 := ticks unit;
    loop w c m t initial widgets r2 focused Point.origin 1i64 started quit_after_ms no_resize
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
            let ok : Bool := Summary.ok (Shared.get h);
            let lines : List String := Summary.lines (Shared.get h);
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
    found (row : Option Rect) (insp : Option Rect) (status : Option Rect)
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
def find_three (ds : List Drawn) (k1 : String) (k2 : String) (k3 : String)
    (acc : Found) : Found :=
    match ds {
        List.empty => acc,
        List.cons d rest =>
            let key : String := Drawn.key d in
            let r : Rect := Drawn.bounds d in
            match acc {
                Found.found rowOpt inspOpt statusOpt =>
                    find_three rest k1 k2 k3
                        (Found.found
                            (first_of key k1 r rowOpt)
                            (first_of key k2 r inspOpt)
                            (first_of key k3 r statusOpt))
            }
    }

/// Lay the sample view out at the window's default size and assert the panes
/// painted. This is the gate `monad script native-smoke` runs; it needs no
/// display because `draw_once` is driven under `SDL_VIDEO_DRIVER=offscreen`.
pub def smoke (initial : StudioModel) : IO I64 := do {
    let m : TextMetrics := metrics unit;
    let t : Theme := studio_theme unit;
    let status : String := model_status initial;
    let _ <- IO.println (String.concat_list
        ["forge-studio: smoke source=", model_source initial,
            " status=", status, " nodes=", node_count_text initial]);
    if Bool.not (String.beq status "ready")
    then fail_smoke (String.concat "the initial document did not load: " status)
    else do {
        let upright <- studio_text_probe (Shared.of (the_font unit)) 48.0;
        let _ <- IO.println (if upright
            then "forge-studio: text orientation upright"
            else "forge-studio: text orientation MIRRORED");
        if Bool.not upright
        then fail_smoke "the glyph mask is mirrored"
        else do {
            let screen : Element StudioMsg := view initial;
            let area : Rect := { x := 0.0, y := 0.0,
                width := I64.to_f64 studio_width, height := I64.to_f64 studio_height };
            let f : Frame StudioMsg := layout_frame m screen area;
            let ds : List Drawn := Frame.prims f;
            let found : Found :=
                find_three ds "node-0#button" "inspector#card" "statusbar#card"
                    (Found.found Option.none Option.none Option.none);
            match found {
                Found.found rowOpt inspOpt statusOpt =>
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
                                            smoke_probe m t initial row insp status_rect
                                    }
                            }
                    }
            }
        }
    }
}
