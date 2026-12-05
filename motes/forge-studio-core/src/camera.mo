// forge-studio-core: the viewport camera and picking, shared by displays.
//
// The native Studio owns the orbit state; the web Studio gets its equivalent
// from `forge_app`'s orbit system. This module is the small, pure piece the
// native side needs: an orbit description, the `Camera` it makes for a pane
// of a given size, and the screen ray -> entity pick. It names no window.

use std::derive {derive_copy, derive_clone}
use forge_math {
    Vec3, vec3, v3_add, v3_scale, v3_sub, v3_cross, v3_normalize,
    f64_sin, f64_cos, f64_clamp, mat4_look_at, mat4_perspective
}
use forge_core::ecs {World, entity_id}
use forge_render {
    Camera, camera_new, camera_screen_ray,
    Assets, pick_entity, Picked, picked_entity,
    RenderColor, color
}

/// The pitch limit, just short of straight up/down where `up` degenerates.
pub def studio_orbit_max_pitch : F64 := 1.45
pub def studio_orbit_min_distance : F64 := 1.5
pub def studio_orbit_max_distance : F64 := 50.0

/// Radians per pixel of drag, matching the web Studio's orbit.
pub def studio_orbit_drag_speed : F64 := 0.008

/// Distance scale per wheel unit. SDL reports wheel ticks, not the browser's
/// pixel deltas, so this is much larger than `forge_app`'s 0.0015.
pub def studio_orbit_zoom_speed : F64 := 0.1

/// Pan units per drag pixel per world unit of distance.
pub def studio_orbit_pan_speed : F64 := 0.0015

/// Where the viewport camera is, as angles around a target.
#[derive Copy Clone]
pub struct StudioOrbit {
    target : Vec3,
    yaw : F64,
    pitch : F64,
    distance : F64,
    fovy : F64
}

pub def studio_orbit (target : Vec3) (yaw : F64) (pitch : F64) (distance : F64)
    (fovy : F64) : StudioOrbit :=
    { target := target,
      yaw := yaw,
      pitch := f64_clamp (0.0 - studio_orbit_max_pitch) studio_orbit_max_pitch pitch,
      distance := f64_clamp studio_orbit_min_distance studio_orbit_max_distance distance,
      fovy := fovy : StudioOrbit }

/// The web Studio's `start_orbit`: target (0, 0.5, 0), 0.8 yaw, 0.35 pitch,
/// distance 6, 0.9 fovy.
pub def studio_orbit_default : StudioOrbit :=
    studio_orbit (vec3 0.0 0.5 0.0) 0.8 0.35 6.0 0.9

pub def studio_orbit_target (o : StudioOrbit) : Vec3 := o.target
pub def studio_orbit_yaw (o : StudioOrbit) : F64 := o.yaw
pub def studio_orbit_pitch (o : StudioOrbit) : F64 := o.pitch
pub def studio_orbit_distance (o : StudioOrbit) : F64 := o.distance
pub def studio_orbit_fovy (o : StudioOrbit) : F64 := o.fovy

/// The camera position.
pub def studio_orbit_eye (o : StudioOrbit) : Vec3 :=
    let cp : F64 := f64_cos o.pitch in
    v3_add o.target
        (v3_scale (vec3 (cp * f64_sin o.yaw) (f64_sin o.pitch) (cp * f64_cos o.yaw))
            o.distance)

/// Rotate by a drag delta in radians (already scaled by the caller).
pub def studio_orbit_rotate (o : StudioOrbit) (dyaw : F64) (dpitch : F64) : StudioOrbit :=
    { o with yaw := o.yaw + dyaw,
             pitch := f64_clamp (0.0 - studio_orbit_max_pitch) studio_orbit_max_pitch
                 (o.pitch + dpitch) }

/// Move the target in the camera's screen plane; `dx`/`dy` are drag pixels.
pub def studio_orbit_pan (o : StudioOrbit) (dx : F64) (dy : F64) : StudioOrbit :=
    let eye : Vec3 := studio_orbit_eye o in
    let fwd : Vec3 := v3_normalize (v3_sub o.target eye) in
    let right : Vec3 := v3_normalize (v3_cross fwd (vec3 0.0 1.0 0.0)) in
    let up : Vec3 := v3_normalize (v3_cross right fwd) in
    let k : F64 := o.distance * studio_orbit_pan_speed in
    let delta : Vec3 :=
        v3_add (v3_scale right (0.0 - dx * k)) (v3_scale up (dy * k)) in
    { o with target := v3_add o.target delta }

/// Scale the distance by `factor`, clamped.
pub def studio_orbit_zoom (o : StudioOrbit) (factor : F64) : StudioOrbit :=
    { o with distance := f64_clamp studio_orbit_min_distance studio_orbit_max_distance
        (o.distance * factor) }

/// Exact equality of two orbits. A viewport render is cached against this and
/// the pane size, so an untouched camera must compare equal; drag and zoom
/// deltas change the fields, which invalidates the cache.
pub def studio_orbit_same (a : StudioOrbit) (b : StudioOrbit) : Bool :=
    F64.beq a.yaw b.yaw && F64.beq a.pitch b.pitch && F64.beq a.distance b.distance
        && F64.beq a.fovy b.fovy
        && F64.beq a.target.x b.target.x && F64.beq a.target.y b.target.y
        && F64.beq a.target.z b.target.z

/// The camera for a `width` x `height` pane. Depth is the shared
/// `mat4_perspective` convention; near/far match `forge_app`'s rig.
pub def studio_camera (o : StudioOrbit) (width : F64) (height : F64) : Camera :=
    let aspect : F64 := if height > 0.0 then width / height else 1.0 in
    let eye : Vec3 := studio_orbit_eye o in
    camera_new (mat4_look_at eye o.target (vec3 0.0 1.0 0.0))
               (mat4_perspective o.fovy aspect 0.1 100.0)
               eye

/// The viewport's clear colour, the web Studio's `(0.08, 0.09, 0.12, 1)`.
pub def studio_viewport_clear : RenderColor := color 0.08 0.09 0.12 1.0

/// The entity under pane-local pixel `(x, y)`, or -1.
pub def studio_pick (world : World) (assets : Assets) (camera : Camera)
    (width : F64) (height : F64) (x : F64) (y : F64) : I64 :=
    match camera_screen_ray camera width height x y {
        Option.none => 0 - 1,
        Option.some ray => match pick_entity world assets ray {
            Option.none => 0 - 1,
            Option.some p0 =>
                let p : Picked := p0 in
                U64.to_i64 (entity_id (picked_entity p))
        }
    }
