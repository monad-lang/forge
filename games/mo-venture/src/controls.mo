// Mo Venture: the controls. Keys become an `Intent`, relative to the
// camera: W/S (or Up/Down) run along the camera's facing on the ground,
// A/D (or Left/Right) along its right. Space jumps (hold for height);
// Space again in the air jumps once more.
// Shift held on the ground runs faster; pressed in the air, it dashes.
// On a touch screen the stick is ANALOG (a small tilt walks; `forge_app`'s
// `input_stick_*`), RUN is a toggle (the latched `TouchRun` key) and DASH is
// Shift.
// P toggles the autopilot. 1-6 pick a level, Backspace restarts it, and Enter
// goes on to the next level after the goal. C swaps control between Xiaozhu
// the piggy and Xiaomao the kitty; X uses the controlled hero's ability
// (Xiaozhu slams, Xiaomao spins), and Xiaomao climbs a climbable wall
// automatically while pushing into it (`game.mo`, `mo.mo`).

use forge_app {
    input_axis, input_key_held, input_key_pressed, world_input, Orbit, orbit_forward, orbit_right,
    input_stick_x, input_stick_y
}
use forge_app::input {Input}
use forge_math {Vec3, vec3, v3_add, v3_scale}
use lib::mo {Intent, intent, intent_ext}

/// Either key of each pair counts; the sum is clamped to -1..1.
def axis2 (i : Input) (neg : String) (pos : String) (neg2 : String) (pos2 : String) : F64 :=
    let a : F64 := input_axis i neg pos + input_axis i neg2 pos2 in
    if a > 1.0 then 1.0 else if a < 0.0 - 1.0 then 0.0 - 1.0 else a

def shift_held (i : Input) : Bool := input_key_held i "ShiftLeft" || input_key_held i "ShiftRight"

/// The touch RUN toggle: a latched virtual key while it is on.
pub def run_toggle_key : String := "TouchRun"

/// Sprint: Shift held, or the RUN toggle on.
def sprint_held (i : Input) : Bool := shift_held i || input_key_held i run_toggle_key

/// Keys plus the touch stick on one axis, clamped to -1..1.
def clamp1 (a : F64) : F64 := if a > 1.0 then 1.0 else if a < 0.0 - 1.0 then 0.0 - 1.0 else a

def shift_pressed (i : Input) : Bool := input_key_pressed i "ShiftLeft" || input_key_pressed i "ShiftRight"

/// The player's intent from this frame's keys and the camera.
pub def keys_intent (i : Input) (o : Orbit) : Intent :=
    let ax : F64 := clamp1 (axis2 i "KeyA" "KeyD" "ArrowLeft" "ArrowRight" + input_stick_x i) in
    let az : F64 := clamp1 (axis2 i "KeyS" "KeyW" "ArrowDown" "ArrowUp" - input_stick_y i) in
    let m : Vec3 := v3_add (v3_scale (orbit_right o) ax) (v3_scale (orbit_forward o) az) in
    intent_ext
        (intent m.x m.z (input_key_pressed i "Space") (input_key_held i "Space") (shift_pressed i) (sprint_held i))
        (input_key_pressed i "KeyX") (input_key_pressed i "KeyC")

/// Did the player toggle the autopilot this frame?
pub def autopilot_pressed (i : Input) : Bool := input_key_pressed i "KeyP"
