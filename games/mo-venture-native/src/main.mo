// Mo Venture, native: the game in an SDL3 window.
//
// The web page is an Oak view over the same `App`; this is the desktop twin.
// It is deliberately small: one window, raw SDL events decoded into
// `forge_app::input` codes, and one software-rendered frame per tick
// (`forge_soft::soft_render_plan`) uploaded to the window texture.
//
// The presentation is `sdl3.upload` + `sdl3.present` -- the two calls
// `canopy_desktop::shell::show` is built from. The frame does NOT go through
// Canopy's raster `Image` here: `canopy_raster::raster` names `canopy_text`,
// whose `Bytes` type cannot coexist with the `parsec::Bytes` that
// `forge_online` -> `json` pulls in at this monad pin (PLAN.md G41, the G32
// family). Once the pin moves past `json`'s parsec parser, this host can use
// `canopy_raster::Image`/`canopy_desktop` again.
//
//   MO_VENTURE_FRAMES=120 SDL_VIDEO_DRIVER=offscreen \
//       target/native/mo-venture-native          # a headless frame budget
//   target/native/mo-venture-native              # play
//
// Keyboard: W/A/S/D (or arrows) run, Space jumps (again in the air), Shift
// sprints/dashes, X uses the hero's ability, C swaps heroes, P autopilot,
// 1-9/0 pick a level, Backspace restarts, Enter goes on after the goal.
// Escape closes the window.
//
// The window is created at a fixed logical size (see `game_width`/height);
// resizing it is not wired yet. Mouse camera drag is not wired either: the
// planetoid camera follows Mo by itself.
//
// The frames come from `forge_soft`, the CPU rasterizer, which costs about a
// second per 960x540 frame here: this host is a native correctness check of
// the same App, not yet a playable build (the browser page runs the WebGL
// executor). A GPU or optimized soft path is Phase 8 work.

use std::io {IO.get_env, IO.println}
use std::parse {Parse.i64}
use init::buf {Buf}
use init::shared {Shared}
use forge_core::ecs {World}
use forge_app {
    App, CameraRig, rig_camera, world_camera_rig,
    app_initial_world, app_assets, app_frame_viewed, app_plan, frame_world
}
use forge_app::input {
    Input, input_empty, input_apply, input_end_frame, input_key_down, input_key_up
}
use forge_soft {
    soft_render_plan, soft_frame_width, soft_frame_pixels,
    soft_text, soft_i64_text
}
use sdl3 {
    init, close, ticks, delay, last_error, poll,
    Init, Init.ok, SdlError, SdlError.message,
    Window, Window.create, Window.close, Window.width, Window.height,
    SdlEvent, upload, present
}
use mo_venture {
    Level, skyway, load_models, load_campaign, mo_venture_levels_from, mo_rig, world_level
}

pub def game_width : I64 := 960

pub def game_height : I64 := 540

/// A native key name (`sdl3`'s `key_name_of`) as the code `controls.mo`
/// reads. Unknown keys answer `""` and are ignored.
pub def key_code (name : String) : String :=
    if name == "w" then "KeyW"
    else if name == "a" then "KeyA"
    else if name == "s" then "KeyS"
    else if name == "d" then "KeyD"
    else if name == "x" then "KeyX"
    else if name == "c" then "KeyC"
    else if name == "p" then "KeyP"
    else if name == "1" then "Digit1"
    else if name == "2" then "Digit2"
    else if name == "3" then "Digit3"
    else if name == "4" then "Digit4"
    else if name == "5" then "Digit5"
    else if name == "6" then "Digit6"
    else if name == "7" then "Digit7"
    else if name == "8" then "Digit8"
    else if name == "9" then "Digit9"
    else if name == "0" then "Digit0"
    else if name == "Space" then "Space"
    else if name == "Return" then "Enter"
    else if name == "Backspace" then "Backspace"
    else if name == "Escape" then "Escape"
    else if name == "Shift" then "ShiftLeft"
    else if name == "Left" then "ArrowLeft"
    else if name == "Right" then "ArrowRight"
    else if name == "Up" then "ArrowUp"
    else if name == "Down" then "ArrowDown"
    else ""

/// Drain up to `n` SDL events into the input; `false` once the user asked to
/// close the window.
#[partial]
def pump (input : Input) (n : I64) : IO (Pair Input Bool) :=
    if n <= 0 then IO.pure (Pair.pair input true)
    else do {
        let ev <- poll unit;
        match ev {
            Option.none => IO.pure (Pair.pair input true),
            Option.some e =>
                match e {
                    SdlEvent.quit _win => IO.pure (Pair.pair input false),
                    // `SdlEvent.key` takes the originating `window` first since
                    // the multi-window change at monad `2343fd34`.
                    SdlEvent.key win name down _rep _mods =>
                        let code : String := key_code name in
                        if String.is_empty code
                        then pump input (n - 1)
                        else pump (input_apply input (if down then input_key_down code else input_key_up code)) (n - 1),
                    _ => pump input (n - 1)
                }
        }
    }

/// One frame: step the App, soft-render the plan, upload and present it.
/// `budget` is a frame count (-1: run until the window closes); `fps` draws
/// the frames-per-second counter, over `last_ms` (the smoothed frame time);
/// `prof` prints the per-stage timing line.
#[partial]
def game_loop (sw : Shared Window) (app : App) (rig : CameraRig) (world : World)
    (input : Input) (last : I64) (n : I64) (budget : I64) (fps : Bool)
    (prof : Bool) (last_ms : I64) : IO I64 := do {
    let pumped <- pump input 64;
    match pumped {
        Pair.pair input1 alive =>
            if Bool.not alive then IO.pure 0
            else if budget >= 0 && n >= budget then IO.pure 0
            else do {
                let ic : Input := input1;
                let now : I64 := ticks unit;
                let ms : I64 := I64.sub now last;
                let raw : F64 := I64.to_f64 ms / 1000.0;
                let dt : F64 := if raw > 0.05 then 0.05 else if raw <= 0.0 then 0.016 else raw;
                let wpx : I64 := Shared.read sw (fn (w : Window) => Window.width w);
                let hpx : I64 := Shared.read sw (fn (w : Window) => Window.height w);
                let t0 : I64 := ticks unit;
                let f := app_frame_viewed app world ic dt
                    (fn (w0 : World) =>
                        rig_camera (world_camera_rig w0 rig) (I64.to_f64 wpx) (I64.to_f64 hpx));
                let t1 : I64 := ticks unit;
                let plan := app_plan app f;
                let sf <- soft_render_plan (app_assets app) plan wpx hpx;
                let t2 : I64 := ticks unit;
                let frame_ms : I64 := I64.sub t2 t0;
                let smooth : I64 :=
                    if I64.beq last_ms 0 then frame_ms
                    else I64.div (I64.add (I64.mul last_ms 7) frame_ms) 8;
                let pitch : I64 := I64.mul (soft_frame_width sf) 4;
                let _ <- Shared.read (soft_frame_pixels sf) (fn (pixels0 : Buf U8) => do {
                    let pixels : Buf U8 :=
                        if fps
                        then soft_text pixels0 wpx hpx 8 8 2
                            (fps_line (fps_of smooth)) 255u8 255u8 96u8
                        else pixels0;
                    let _ <- Shared.read sw (fn (w : Window) => upload w pixels pitch);
                    Shared.read sw (fn (w : Window) => present w)
                });
                let t3 : I64 := ticks unit;
                let _ <- if prof
                    then IO.println (profile_line n (I64.sub t1 t0) (I64.sub t2 t1) (I64.sub t3 t2))
                    else IO.pure unit;
                // Sleep only the REMAINDER of the 16 ms budget: an
                // unconditional `delay 16` would cap the loop at 62 FPS no
                // matter how fast a frame is, and a slow frame would pay the
                // delay on top of its own overrun.
                let elapsed : I64 := I64.sub (ticks unit) now;
                let rest : I64 := I64.sub 16 elapsed;
                let _ <- delay (if I64.gt rest 0 then rest else 0);
                game_loop sw app rig (frame_world f) (input_end_frame ic)
                    now (n + 1) budget fps prof smooth
            }
    }
}

def frames_budget : IO I64 := do {
    let env <- IO.get_env "MO_VENTURE_FRAMES";
    match env {
        Option.none => IO.pure (0 - 1),
        Option.some s =>
            match Parse.i64 s {
                Option.some n => IO.pure n,
                Option.none => IO.pure (0 - 1)
            }
    }
}

/// Is `MO_VENTURE_FPS` set? Draws the frames-per-second counter in the
/// top-left corner. `0` (or empty) turns it off, like `MO_VENTURE_PROFILE`.
def fps_enabled : IO Bool := do {
    let env <- IO.get_env "MO_VENTURE_FPS";
    match env {
        Option.none => IO.pure false,
        Option.some s =>
            let v : String := String.trim s in
            IO.pure (Bool.not (String.is_empty v) && Bool.not (v == "0"))
    }
}

/// The per-frame cost split: the App step (`app_frame_viewed`, one whole game
/// tick), the CPU rasterizer (`soft_render_plan`) and the present (`upload` +
/// `present`). Printed under `MO_VENTURE_PROFILE` so a performance run can say
/// which stage dominates instead of guessing.
pub def profile_line (n : I64) (step : I64) (raster : I64) (show : I64) : String :=
    String.concat_list
        ["mo-venture: frame ", I64.to_string n,
            " step=", I64.to_string step, " ms",
            " raster=", I64.to_string raster, " ms",
            " present=", I64.to_string show, " ms"]

/// Is `MO_VENTURE_PROFILE` set? Same `0`-means-off reading as `MO_VENTURE_FPS`.
def profile_enabled : IO Bool := do {
    let env <- IO.get_env "MO_VENTURE_PROFILE";
    match env {
        Option.none => IO.pure false,
        Option.some s =>
            let v : String := String.trim s in
            IO.pure (Bool.not (String.is_empty v) && Bool.not (v == "0"))
    }
}

/// Frames per second from a smoothed per-frame duration. Integer-only, so it
/// agrees with `soft_i64_text` and never prints a fraction.
pub def fps_of (frame_ms : I64) : I64 :=
    let r : I64 := if I64.lt frame_ms 1 then 999 else I64.div 1000 frame_ms in
    r

/// The overlay line: `60 fps`.
pub def fps_line (fps : I64) : String :=
    let s : String := String.concat (soft_i64_text fps) " fps" in
    s

def start_game (sw : Shared Window) : IO I64 := do {
    let models <- load_models;
    let loaded <- load_campaign;
    let ls : List Level :=
        match loaded {
            Result.ok l => l,
            Result.err _ => [skyway]
        };
    let bytes : List U8 :=
        match models {
            Option.some b => b,
            Option.none => List.empty
        };
    let app : App := mo_venture_levels_from bytes ls;
    let rig : CameraRig := mo_rig (world_level (app_initial_world app));
    let budget <- frames_budget;
    let fps <- fps_enabled;
    let prof <- profile_enabled;
    game_loop sw app rig (app_initial_world app) input_empty (ticks unit) 0 budget fps prof 0
}

pub def run_game : IO I64 := do {
    let inited <- init unit;
    if Bool.not (Init.ok inited)
    then do {
        let e <- last_error unit;
        let _ <- IO.println (String.concat "mo-venture-native: SDL_Init failed: " e);
        IO.pure 1
    }
    else do {
        let opened <- Window.create "Mo Venture" game_width game_height;
        match opened {
            Result.err e => do {
                close unit;
                let _ <- IO.println
                    (String.concat "mo-venture-native: SDL_CreateWindow failed: "
                        (SdlError.message e));
                IO.pure 1
            },
            Result.ok w => do {
                let sw : Shared Window := Shared.of w;
                let code <- start_game sw;
                let _ <- Shared.read sw (fn (wc : Window) => Window.close wc);
                close unit;
                IO.pure code
            }
        }
    }
}

def main (args : List String) : IO I64 :=
    let _ : List String := args in
    run_game
