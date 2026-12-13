// forge-app: an orbit camera driven by `Input`. Native and tested; the web
// host only reads the `CameraRig` it publishes.
//
// The camera circles `target` at `distance`, at angle `yaw` about +y (0 puts
// the eye on +z, looking down -z) and `pitch` above the horizon. A game adds
// it with `app_add_orbit_camera app orbit`; each frame the system:
//   - rotates by a secondary- or middle-button drag (`orbit_drag_speed`
//     radians per pixel) and by Q/E (yaw) and R/F (pitch) at
//     `orbit_key_speed` radians per second;
//   - zooms by the wheel (each wheel pixel scales the distance by
//     `orbit_zoom_speed`), clamped to `[min_distance, max_distance]`;
//   - stores the new `Orbit` and its `CameraRig` as world resources
//     (`"forge.orbit"`, `"forge.camera_rig"`).
// The primary button is left alone, so a left click still picks.
//
// A host renders with `world_camera_rig` when one is present (forge_app::web
// does), and a system can steer by the camera with `orbit_forward` /
// `orbit_right` (the demo's WASD does).

use std::derive {}
use init::copy {Copy}
use init::id {Id}
use forge_core::ecs {World, Entity, Spawned, spawn, empty_world, insert_component, get_component_named}
use forge_core::query {query_entities}
use forge_core::world_m {WorldM}
use forge_math {
    Vec3, vec3, v3_add, v3_scale, v3_sub, v3_neg, v3_length, v3_normalize, v3_cross,
    v3_dot, Quat, quat_from_axis_angle, quat_rotate,
    f64_sin, f64_cos, f64_clamp, f64_abs, f64_max
}
use forge_schedule {update_s, world_time, time_delta}
use lib::app {App, CameraRig, camera_rig, camera_rig_with_up, camera_rig_up, app_add_system}
use lib::input {
    Input, input_empty, input_apply, input_apply_all, input_end_frame, world_input, world_set_input,
    input_axis, input_button_held, input_delta_x, input_delta_y, input_wheel_delta, input_look_dx, input_look_dy,
    input_key_down, input_pointer_move, input_pointer_down, input_wheel,
    button_secondary, input_button_middle, button_primary
}

/// Radians per pixel of drag.
pub def orbit_drag_speed : F64 := 0.008

/// Radians per second while Q/E or R/F is held.
pub def orbit_key_speed : F64 := 1.8

/// Distance scale per wheel pixel (100 px of wheel: 15% farther).
pub def orbit_zoom_speed : F64 := 0.0015

/// The pitch limit, just short of straight up/down (where `up` degenerates).
pub def orbit_max_pitch : F64 := 1.45

/// Where the camera is, as angles around a target. `Copy`.
pub struct Orbit {
    target : Vec3,
    up : Vec3,
    yaw : F64,
    pitch : F64,
    distance : F64,
    fovy : F64,
    min_distance : F64,
    max_distance : F64,
    /// When set, the camera's tangent basis is this heading instead of the
    /// world-reference `orbit_basis`. A follow camera re-anchors on the
    /// player's facing each frame, so its heading never jumps at a basis
    /// boundary.
    anchor : Option Vec3
}

pub instance Copy Orbit {
    def copy (o : Orbit) : Pair Orbit Orbit := Pair.pair o o
}

def safe_up (u : Vec3) : Vec3 :=
    let l : F64 := v3_length u in
    if l < 0.000001 then vec3 0.0 1.0 0.0 else v3_scale u (1.0 / l)

/// Two unit tangents around `up`: `(right, forward)`. For `up = +y` this is
/// `((1,0,0), (0,0,1))`, the flat campaign's ground plane.
pub def orbit_basis (up0 : Vec3) : Pair Vec3 Vec3 :=
    let up : Vec3 := safe_up up0 in
    let ref : Vec3 := if f64_abs up.z >= 0.9 then vec3 1.0 0.0 0.0 else vec3 0.0 0.0 1.0 in
    let f : Vec3 := v3_sub ref (v3_scale up (v3_dot ref up)) in
    let fl : F64 := v3_length f in
    let forward : Vec3 := if fl < 0.000001 then vec3 0.0 0.0 1.0 else v3_scale f (1.0 / fl) in
    let right : Vec3 := v3_cross up forward in
    Pair.pair right forward

def orbit_mk (target : Vec3) (up : Vec3) (yaw : F64) (pitch : F64) (distance : F64) (fovy : F64)
    (lo : F64) (hi : F64) (anchor : Option Vec3) : Orbit :=
    { target := target, up := safe_up up, yaw := yaw, pitch := pitch, distance := distance,
      fovy := fovy, min_distance := lo, max_distance := hi, anchor := anchor
      : Orbit }

/// An orbit around `target`; zoom is limited to 1.5..50 units.
pub def orbit_new (target : Vec3) (yaw : F64) (pitch : F64) (distance : F64) (fovy : F64) : Orbit :=
    orbit_new_up target (vec3 0.0 1.0 0.0) yaw pitch distance fovy

/// An orbit whose `up` is the local surface normal (planetoids).
pub def orbit_new_up (target : Vec3) (up : Vec3) (yaw : F64) (pitch : F64) (distance : F64)
    (fovy : F64) : Orbit :=
    orbit_mk target up yaw (f64_clamp (0.0 - orbit_max_pitch) orbit_max_pitch pitch)
        (f64_clamp 1.5 50.0 distance) fovy 1.5 50.0 Option.none

/// `v` projected onto the tangent plane of `up` (a unit vector); a facing
/// parallel to `up` falls back to a world-reference tangent.
pub def orbit_tangent (up0 : Vec3) (v : Vec3) : Vec3 :=
    let up : Vec3 := safe_up up0 in
    let t : Vec3 := v3_sub v (v3_scale up (v3_dot v up)) in
    let l : F64 := v3_length t in
    if l > 0.000001 then v3_scale t (1.0 / l)
    else
        let ref : Vec3 := if f64_abs up.z >= 0.9 then vec3 1.0 0.0 0.0 else vec3 0.0 0.0 1.0 in
        let f : Vec3 := v3_sub ref (v3_scale up (v3_dot ref up)) in
        let fl : F64 := v3_length f in
        if fl > 0.000001 then v3_scale f (1.0 / fl) else vec3 0.0 0.0 (0.0 - 1.0)

/// An orbit that trails a subject facing `facing`: the eye sits behind it,
/// so `orbit_forward` matches `facing` (a `yaw` of 0).
pub def orbit_new_follow (target : Vec3) (up : Vec3) (facing : Vec3) (pitch : F64)
    (distance : F64) (fovy : F64) : Orbit :=
    let o : Orbit :=
        orbit_mk target up 0.0 (f64_clamp (0.0 - orbit_max_pitch) orbit_max_pitch pitch)
            (f64_clamp 1.5 60.0 distance) fovy 1.5 60.0 Option.none in
    orbit_with_anchor o facing

/// The same orbit anchored on `facing` (its tangent basis).
pub def orbit_with_anchor (o : Orbit) (facing : Vec3) : Orbit :=
    orbit_mk o.target o.up o.yaw o.pitch o.distance o.fovy o.min_distance o.max_distance
        (Option.some (orbit_tangent o.up facing))

pub def orbit_clear_anchor (o : Orbit) : Orbit :=
    orbit_mk o.target o.up o.yaw o.pitch o.distance o.fovy o.min_distance o.max_distance Option.none

pub def orbit_with_limits (o : Orbit) (lo : F64) (hi : F64) : Orbit :=
    orbit_mk o.target o.up o.yaw o.pitch (f64_clamp lo hi o.distance) o.fovy lo hi o.anchor

/// The same orbit with a new local up.
pub def orbit_with_up (o : Orbit) (up : Vec3) : Orbit :=
    orbit_mk o.target up o.yaw o.pitch o.distance o.fovy o.min_distance o.max_distance o.anchor

pub def orbit_target (o : Orbit) : Vec3 := o.target

pub def orbit_up (o : Orbit) : Vec3 := o.up

pub def orbit_yaw (o : Orbit) : F64 := o.yaw

pub def orbit_pitch (o : Orbit) : F64 := o.pitch

pub def orbit_distance (o : Orbit) : F64 := o.distance

pub def orbit_fovy (o : Orbit) : F64 := o.fovy

/// `(right, eye-direction)` for this orbit: the anchor's tangent when one is
/// set, else the world-reference basis.
def orbit_pair (o : Orbit) : Pair Vec3 Vec3 :=
    let up : Vec3 := safe_up o.up in
    match o.anchor {
        Option.none => orbit_basis up,
        Option.some a =>
            let f : Vec3 := v3_neg (orbit_tangent up a) in
            Pair.pair (v3_cross up f) f
    }

/// The camera position: `distance` along the yawed forward tangent and
/// `pitch` above the tangent plane.
pub def orbit_eye (o : Orbit) : Vec3 :=
    let up : Vec3 := safe_up o.up in
    let q : Quat := quat_from_axis_angle up o.yaw in
    match orbit_pair o {
        Pair.pair _ f0 =>
            let f : Vec3 := quat_rotate q f0 in
            let cp : F64 := f64_cos o.pitch in
            let sp : F64 := f64_sin o.pitch in
            v3_add o.target
                (v3_add (v3_scale f (cp * o.distance)) (v3_scale up (sp * o.distance)))
    }

/// The camera's facing on the local ground plane (unit, tangent to `up`).
pub def orbit_forward (o : Orbit) : Vec3 :=
    let up : Vec3 := safe_up o.up in
    let q : Quat := quat_from_axis_angle up o.yaw in
    match orbit_pair o {
        Pair.pair _ f0 => v3_neg (quat_rotate q f0)
    }

/// The camera's right on the local ground plane (unit, tangent to `up`).
pub def orbit_right (o : Orbit) : Vec3 :=
    let up : Vec3 := safe_up o.up in
    let q : Quat := quat_from_axis_angle up o.yaw in
    match orbit_pair o {
        Pair.pair r0 _ => quat_rotate q r0
    }

pub def orbit_rig (o : Orbit) : CameraRig :=
    camera_rig_with_up (orbit_eye o) o.target (safe_up o.up) o.fovy

/// How much more a touch drag turns the camera than a mouse drag.
pub def orbit_touch_gain : F64 := 1.4

/// One frame of control: drag/keys rotate, the wheel zooms.
pub def orbit_update (o : Orbit) (i : Input) (dt : F64) : Orbit :=
    let dragging : Bool := input_button_held i button_secondary || input_button_held i input_button_middle in
    // A touch drag on the canvas (`input_look`) turns the camera like a
    // secondary-button drag; a thumb moves less than a mouse, hence the gain.
    let drag_x : F64 := (if dragging then input_delta_x i else 0.0) + input_look_dx i * orbit_touch_gain in
    let drag_y : F64 := (if dragging then input_delta_y i else 0.0) + input_look_dy i * orbit_touch_gain in
    let yaw : F64 :=
        o.yaw - drag_x * orbit_drag_speed + input_axis i "KeyQ" "KeyE" * orbit_key_speed * dt in
    let pitch : F64 :=
        f64_clamp (0.0 - orbit_max_pitch) orbit_max_pitch
            (o.pitch + drag_y * orbit_drag_speed + input_axis i "KeyF" "KeyR" * orbit_key_speed * dt) in
    let scale : F64 := f64_clamp 0.2 5.0 (1.0 + input_wheel_delta i * orbit_zoom_speed) in
    let distance : F64 := f64_clamp o.min_distance o.max_distance (o.distance * scale) in
    orbit_mk o.target o.up yaw pitch distance o.fovy o.min_distance o.max_distance o.anchor

/// Pan speed: target units per drag pixel per world unit of distance.
pub def orbit_pan_speed : F64 := 0.0015

/// Move the orbit's target in the camera's screen plane: `dx`/`dy` are a
/// drag in pixels. The eye follows the target, so the scene slides with the
/// pointer.
pub def orbit_pan (o : Orbit) (dx : F64) (dy : F64) : Orbit :=
    let eye : Vec3 := orbit_eye o in
    let fwd : Vec3 := v3_normalize (v3_sub o.target eye) in
    let right : Vec3 := v3_normalize (v3_cross fwd (safe_up o.up)) in
    let up : Vec3 := v3_normalize (v3_cross right fwd) in
    let k : F64 := o.distance * orbit_pan_speed in
    let delta : Vec3 :=
        v3_add (v3_scale right (0.0 - dx * k)) (v3_scale up (dy * k)) in
    orbit_set_target o (v3_add o.target delta)

/// The orbit with its distance scaled by this frame's wheel.
pub def orbit_zoom (o : Orbit) (i : Input) : Orbit :=
    let scale : F64 := f64_clamp 0.2 5.0 (1.0 + input_wheel_delta i * orbit_zoom_speed) in
    orbit_mk o.target o.up o.yaw o.pitch
        (f64_clamp o.min_distance o.max_distance (o.distance * scale)) o.fovy
        o.min_distance o.max_distance o.anchor

/// Editor navigation: secondary drag (or touch look) rotates, middle drag
/// pans the target, the wheel zooms, Q/E and R/F rotate. The primary button
/// stays free for picking.
pub def orbit_nav_update (o : Orbit) (i : Input) (dt : F64) : Orbit :=
    if input_button_held i input_button_middle
    then orbit_pan (orbit_zoom o i) (input_delta_x i) (input_delta_y i)
    else orbit_update o i dt

pub def orbit_nav_step (initial : Orbit) (world : World) : World :=
    publish world
        (orbit_nav_update (orbit_or world initial) (world_input world)
            (time_delta (world_time world)))

pub def orbit_nav_system (initial : Orbit) : WorldM Id Unit := WorldM.modify (orbit_nav_step initial)

/// `app_add_orbit_camera` with editor navigation (middle-drag pans).
pub def app_add_orbit_nav_camera (a : App) (initial : Orbit) : App :=
    app_add_system a "forge.orbit" update_s (orbit_nav_system initial)

/// The same orbit around a new target.
pub def orbit_set_target (o : Orbit) (target : Vec3) : Orbit :=
    orbit_mk target o.up o.yaw o.pitch o.distance o.fovy o.min_distance o.max_distance o.anchor

/// The same orbit with a new yaw and pitch (pitch clamped).
pub def orbit_set_angles (o : Orbit) (yaw : F64) (pitch : F64) : Orbit :=
    orbit_mk o.target o.up yaw (f64_clamp (0.0 - orbit_max_pitch) orbit_max_pitch pitch) o.distance o.fovy
        o.min_distance o.max_distance o.anchor

/// Ease the drag yaw offset back toward the anchor (a camera that trails the
/// player's facing once they move).
pub def orbit_ease_yaw (o : Orbit) (rate : F64) (dt : F64) : Orbit :=
    let a : F64 := follow_alpha rate dt in
    orbit_set_angles o (o.yaw * (1.0 - a)) (orbit_pitch o)

/// The fraction of the remaining gap a follower closes in `dt` at `rate`
/// (per second): `rate*dt / (1 + rate*dt)`, an exponential-like ease that
/// stays in [0, 1) for any frame time.
pub def follow_alpha (rate : F64) (dt : F64) : F64 :=
    let k : F64 := rate * dt in
    if k <= 0.0 then 0.0 else k / (1.0 + k)

/// Move the target toward `goal`: a camera that trails a moving subject.
pub def orbit_follow (o : Orbit) (goal : Vec3) (dt : F64) (rate : F64) : Orbit :=
    let a : F64 := follow_alpha rate dt in
    orbit_set_target o (v3_add o.target (v3_scale (v3_sub goal o.target) a))

// ── World resources ─────────────────────────────────────────────────

pub def orbit_name : String := "forge.orbit"

pub def camera_rig_name : String := "forge.camera_rig"

def as_orbit (v : Any) : Orbit :=
    match v { Any.any x => let o : Orbit := x in o }

def as_rig (v : Any) : CameraRig :=
    match v { Any.any x => let r : CameraRig := x in r }

def holder (world : World) (name : String) : Option Entity :=
    List.first (query_entities world [name] [])

/// Install or replace the singleton resource `name`.
def set_resource (world : World) (name : String) (v : Any) : World :=
    match holder world name {
        Option.some e => insert_component world e name v,
        Option.none => spawned_world (spawn world [Pair.pair name v])
    }

def spawned_world (s : Spawned) : World := s.world

def resource (world : World) (name : String) : Option Any :=
    match holder world name {
        Option.none => Option.none,
        Option.some e => get_component_named world e name
    }

pub def world_orbit_opt (world : World) : Option Orbit :=
    match resource world orbit_name {
        Option.some v => Option.some (as_orbit v),
        Option.none => Option.none
    }

pub def world_set_orbit (world : World) (o : Orbit) : World :=
    set_resource world orbit_name (Any.any o)

/// The camera a host should render with this frame, if a system set one.
pub def world_camera_rig_opt (world : World) : Option CameraRig :=
    match resource world camera_rig_name {
        Option.some v => Option.some (as_rig v),
        Option.none => Option.none
    }

pub def world_set_camera_rig (world : World) (r : CameraRig) : World :=
    set_resource world camera_rig_name (Any.any r)

/// The world's camera rig, else `fallback`.
pub def world_camera_rig (world : World) (fallback : CameraRig) : CameraRig :=
    match world_camera_rig_opt world {
        Option.some r => r,
        Option.none => fallback
    }

// ── The system ──────────────────────────────────────────────────────

def orbit_or (world : World) (initial : Orbit) : Orbit :=
    match world_orbit_opt world {
        Option.some o => o,
        Option.none => initial
    }

def publish (world : World) (o : Orbit) : World :=
    world_set_camera_rig (world_set_orbit world o) (orbit_rig o)

/// Advance the world's orbit (starting from `initial`) by this frame's input.
pub def orbit_step (initial : Orbit) (world : World) : World :=
    publish world
        (orbit_update (orbit_or world initial) (world_input world) (time_delta (world_time world)))

pub def orbit_system (initial : Orbit) : WorldM Id Unit := WorldM.modify (orbit_step initial)

/// Ease the world's orbit (starting from `initial`) toward `goal` at `rate`
/// and publish its rig: a game's follow-camera system calls this after it
/// moves the subject.
pub def world_orbit_follow (initial : Orbit) (goal : Vec3) (rate : F64) (world : World) : World :=
    publish world (orbit_follow (orbit_or world initial) goal (time_delta (world_time world)) rate)

/// Follow `goal`, forcing the orbit's local up (and a minimum pitch) before
/// the ease. This is what keeps a planetoid camera on the surface's frame;
/// `world_orbit_follow` deliberately reuses the existing up.
pub def world_orbit_follow_up (initial : Orbit) (up : Vec3) (min_pitch : F64)
    (goal : Vec3) (rate : F64) (world : World) : World :=
    let o : Orbit := orbit_with_up (orbit_or world initial) up in
    let o1 : Orbit :=
        orbit_set_angles o (orbit_yaw o) (f64_max min_pitch (orbit_pitch o)) in
    publish world (orbit_follow o1 goal (time_delta (world_time world)) rate)

/// Follow `goal` from behind a subject facing `facing`: the orbit re-anchors
/// on that tangent (and takes `up` and a minimum pitch) before the ease. With
/// `ease > 0` the drag yaw eases back toward straight-behind while moving.
pub def world_orbit_follow_facing (initial : Orbit) (up : Vec3) (facing : Vec3)
    (min_pitch : F64) (goal : Vec3) (rate : F64) (ease : F64) (world : World) : World :=
    let dt : F64 := time_delta (world_time world) in
    let o0 : Orbit := orbit_with_up (orbit_or world initial) up in
    let o1 : Orbit := orbit_with_anchor o0 facing in
    let o2 : Orbit := if ease > 0.0 then orbit_ease_yaw o1 ease dt else o1 in
    let o3 : Orbit :=
        orbit_set_angles o2 (orbit_yaw o2) (f64_max min_pitch (orbit_pitch o2)) in
    publish world (orbit_follow o3 goal dt rate)

/// Install `o` as the world's orbit and camera rig (a level reset).
pub def world_orbit_reset (world : World) (o : Orbit) : World := publish world o

/// Drive the app's camera with an orbit starting at `initial`, as an
/// update-stage system. Until its first run publishes a rig, a host uses its
/// own (`web_mount`'s `rig` argument), so pass `orbit_rig initial` there.
pub def app_add_orbit_camera (a : App) (initial : Orbit) : App :=
    app_add_system a "forge.orbit" update_s (orbit_system initial)

// ── Tests ───────────────────────────────────────────────────────────

def near (a : F64) (b : F64) : Bool := f64_abs (a - b) < 0.000001

def o0 : Orbit := orbit_new (vec3 0.0 0.0 0.0) 0.0 0.0 10.0 1.0

#[test]
def test_eye_at_yaw_zero_is_on_plus_z : Bool :=
    let e : Vec3 := orbit_eye o0 in
    near e.x 0.0 && near e.y 0.0 && near e.z 10.0

#[test]
def test_eye_with_a_tilted_up_uses_the_local_plane : Bool :=
    let o : Orbit := orbit_new_up (vec3 0.0 0.0 0.0) (vec3 0.0 0.0 1.0) 0.0 0.0 10.0 1.0 in
    let e : Vec3 := orbit_eye o in
    near e.x 10.0 && near e.y 0.0 && near e.z 0.0

#[test]
def test_forward_and_right_with_a_tilted_up_stay_in_its_plane : Bool :=
    let o : Orbit := orbit_new_up (vec3 0.0 0.0 0.0) (vec3 0.0 0.0 1.0) 0.0 0.0 10.0 1.0 in
    let f : Vec3 := orbit_forward o in
    let r : Vec3 := orbit_right o in
    near f.x (0.0 - 1.0) && near f.z 0.0 && near r.y 1.0 && near r.z 0.0

#[test]
def test_orbit_rig_carries_the_local_up : Bool :=
    let o : Orbit := orbit_new_up (vec3 0.0 0.0 0.0) (vec3 0.0 0.0 1.0) 0.0 0.0 10.0 1.0 in
    let u : Vec3 := camera_rig_up (orbit_rig o) in
    near u.z 1.0 && near u.y 0.0

#[test]
def test_eye_keeps_distance : Bool :=
    let o : Orbit := orbit_new (vec3 1.0 2.0 3.0) 0.7 0.4 6.0 1.0 in
    f64_abs (v3_length (v3_sub (orbit_eye o) (vec3 1.0 2.0 3.0)) - 6.0) < 0.0001

#[test]
def test_forward_and_right_at_yaw_zero : Bool :=
    let f : Vec3 := orbit_forward o0 in
    let r : Vec3 := orbit_right o0 in
    near f.z (0.0 - 1.0) && near f.x 0.0 && near r.x 1.0 && near r.z 0.0

#[test]
def test_no_input_no_change : Bool :=
    let o : Orbit := orbit_update o0 input_empty 0.016 in
    near o.yaw 0.0 && near o.pitch 0.0 && near o.distance 10.0

#[test]
def test_secondary_drag_rotates : Bool :=
    let i : Input :=
        input_apply_all input_empty
            [input_pointer_move 100.0 100.0, input_pointer_down button_secondary 100.0 100.0,
             input_pointer_move 150.0 80.0] in
    let o : Orbit := orbit_update o0 i 0.016 in
    // 50 px right: yaw -0.4; 20 px up: pitch -0.16
    near o.yaw (0.0 - 0.4) && near o.pitch (0.0 - 0.16)

#[test]
def test_middle_drag_pans_without_rotating : Bool :=
    let i : Input :=
        input_apply_all input_empty
            [input_pointer_move 100.0 100.0, input_pointer_down input_button_middle 100.0 100.0,
             input_pointer_move 150.0 120.0] in
    let o : Orbit := orbit_nav_update o0 i 0.016 in
    let t : Vec3 := orbit_target o in
    near (orbit_yaw o) 0.0 && near (orbit_pitch o) 0.0
        && t.x < 0.0 && t.y > 0.0 && near (orbit_distance o) 10.0

#[test]
def test_secondary_drag_still_rotates_in_nav : Bool :=
    let i : Input :=
        input_apply_all input_empty
            [input_pointer_move 100.0 100.0, input_pointer_down button_secondary 100.0 100.0,
             input_pointer_move 150.0 80.0] in
    near (orbit_yaw (orbit_nav_update o0 i 0.016)) (0.0 - 0.4)

#[test]
def test_nav_wheel_zooms_while_panning : Bool :=
    let i : Input :=
        input_apply_all input_empty
            [input_pointer_move 100.0 100.0, input_pointer_down input_button_middle 100.0 100.0,
             input_wheel 100.0] in
    near (orbit_distance (orbit_nav_update o0 i 0.016)) 11.5

#[test]
def test_primary_drag_does_not_rotate : Bool :=
    let i : Input :=
        input_apply_all input_empty
            [input_pointer_move 100.0 100.0, input_pointer_down button_primary 100.0 100.0,
             input_pointer_move 150.0 80.0] in
    near (orbit_yaw (orbit_update o0 i 0.016)) 0.0

#[test]
def test_keys_rotate_by_time : Bool :=
    let i : Input := input_apply input_empty (input_key_down "KeyE") in
    near (orbit_yaw (orbit_update o0 i 0.5)) 0.9

#[test]
def test_pitch_is_clamped : Bool :=
    let i : Input := input_apply input_empty (input_key_down "KeyR") in
    near (orbit_pitch (orbit_update o0 i 10.0)) orbit_max_pitch

#[test]
def test_wheel_zooms_and_clamps : Bool :=
    let out : Orbit := orbit_update o0 (input_apply input_empty (input_wheel 100.0)) 0.016 in
    let far : Orbit := orbit_update o0 (input_apply input_empty (input_wheel 100000.0)) 0.016 in
    let close : Orbit :=
        orbit_update (orbit_new (vec3 0.0 0.0 0.0) 0.0 0.0 2.0 1.0)
            (input_apply input_empty (input_wheel (0.0 - 100000.0))) 0.016 in
    near out.distance 11.5 && near far.distance 50.0 && near close.distance 1.5

#[test]
def test_step_publishes_orbit_and_rig : Bool :=
    let w : World := orbit_step o0 (world_set_input empty_world (input_apply input_empty (input_wheel 100.0))) in
    match world_camera_rig_opt w {
        Option.none => false,
        Option.some r0 =>
            let r : CameraRig := r0 in
            near r.eye.z 11.5 && near (orbit_distance (orbit_or w o0)) 11.5
    }

#[test]
def test_rig_falls_back_without_orbit : Bool :=
    let fb : CameraRig := camera_rig (vec3 0.0 1.0 2.0) (vec3 0.0 0.0 0.0) 1.0 in
    let r : CameraRig := world_camera_rig empty_world fb in
    near r.eye.y 1.0

#[test]
def test_follow_closes_part_of_the_gap : Bool :=
    let o : Orbit := orbit_follow o0 (vec3 10.0 0.0 0.0) 0.1 10.0 in
    let t : Vec3 := orbit_target o in
    near t.x 5.0 && near (orbit_distance o) 10.0

#[test]
def test_follow_with_no_time_stays : Bool :=
    let t : Vec3 := orbit_target (orbit_follow o0 (vec3 10.0 0.0 0.0) 0.0 10.0) in
    near t.x 0.0

#[test]
def test_set_angles_clamps_pitch : Bool :=
    near (orbit_pitch (orbit_set_angles o0 0.5 9.0)) orbit_max_pitch

#[test]
def test_follow_up_forces_the_published_up : Bool :=
    let old : Orbit := orbit_new_up (vec3 0.0 0.0 0.0) (vec3 0.0 1.0 0.0) 0.0 0.0 10.0 1.0 in
    let w : World := world_set_orbit empty_world old in
    let w1 : World :=
        world_orbit_follow_up old (vec3 0.0 0.0 (0.0 - 1.0)) (0.0 - orbit_max_pitch)
            (vec3 3.0 0.0 0.0) 0.1 w in
    match world_orbit_opt w1 {
        Option.some o =>
            let up : Vec3 := orbit_up o in
            near up.x 0.0 && near up.y 0.0 && near up.z (0.0 - 1.0),
        Option.none => false
    }

#[test]
def test_reset_publishes_orbit_and_rig : Bool :=
    let o : Orbit :=
        orbit_new_up (vec3 0.0 0.0 0.0) (vec3 0.0 0.0 (0.0 - 1.0)) 0.0 0.6 10.0 0.9 in
    let w : World := world_orbit_reset empty_world o in
    match world_orbit_opt w {
        Option.none => false,
        Option.some o1 =>
            match world_camera_rig_opt w {
                Option.none => false,
                Option.some r =>
                    let u : Vec3 := orbit_up o1 in
                    let ru : Vec3 := camera_rig_up r in
                    near u.z (0.0 - 1.0) && near ru.z (0.0 - 1.0)
            }
    }
