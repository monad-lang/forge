// forge-physics: sleeping and render interpolation.

use std::derive {}
use lib::{
    RigidBody, body_from_collider, body_with_friction, body_with_sleeping, body_static,
    body_sleeping, body_linear_velocity, set_body, set_prev_transform, spawn_rigid_body,
    spawn_static_collider, entity_body, physics_step_dt,
    interpolated_transform, interpolate_transforms, lerp_transform
}
use forge_core::ecs {World, Entity, Spawned, empty_world, insert_component}
use forge_math {
    Vec3, vec3, v3_zero, v3_length, f64_abs
}
use forge_scene {
    transform_from_translation, transform_name, transform_identity,
    entity_transform, transform_translation
}
use forge_collide {collider, set_collider, shape_box, shape_plane, Collider}

def dt : F64 := 1.0 / 60.0

def gravity : Vec3 := vec3 0.0 (0.0 - 9.81) 0.0

#[terminating]
def run_go (n : I64) (w : World) : World :=
    if n < 1 then w else run_go (n - 1) (physics_step_dt w dt gravity)

def translation_of (w : World) (e : Entity) : Vec3 :=
    match entity_transform w e {
        Option.some t => transform_translation t,
        Option.none => v3_zero
    }

def body_of (w : World) (e : Entity) : RigidBody :=
    match entity_body w e {
        Option.some b0 => let b : RigidBody := b0 in b,
        Option.none => body_static
    }

def ground (w : World) : Spawned :=
    spawn_static_collider w transform_identity (collider (shape_plane (vec3 0.0 1.0 0.0) 0.0))

def spawn_box (w : World) (p : Vec3) : Spawned :=
    let c : Collider := collider (shape_box (vec3 0.5 0.5 0.5)) in
    let b : RigidBody := body_with_friction (body_from_collider c 1.0) 0.6 in
    let s : Spawned := spawn_rigid_body w (transform_from_translation p) b in
    let w2 : World := set_collider s.world s.entity c in
    { world := w2, entity := s.entity : Spawned }

// ── Sleeping ────────────────────────────────────────────────────────

#[test]
def test_resting_box_falls_asleep : Bool :=
    let g : Spawned := ground empty_world in
    let s : Spawned := spawn_box g.world (vec3 0.0 0.5 0.0) in
    let w : World := run_go 240 s.world in
    let b : RigidBody := body_of w s.entity in
    body_sleeping b && v3_length (body_linear_velocity b) < 0.000001

#[test]
def test_sleeping_box_wakes_on_contact : Bool :=
    let g : Spawned := ground empty_world in
    let a0 : Spawned := spawn_box g.world (vec3 0.0 0.5 0.0) in
    let a : Spawned :=
        { world := set_body a0.world a0.entity
                     (body_with_sleeping (body_of a0.world a0.entity) true),
          entity := a0.entity : Spawned } in
    let b : Spawned := spawn_box a.world (vec3 0.0 2.0 0.0) in
    let w : World := run_go 40 b.world in
    Bool.not (body_sleeping (body_of w a.entity))

// ── Interpolation ───────────────────────────────────────────────────

#[test]
def test_interpolation_midpoint_is_halfway : Bool :=
    let s : Spawned :=
        spawn_rigid_body empty_world (transform_from_translation (vec3 0.0 0.0 0.0))
                         (body_from_collider (collider (shape_box (vec3 0.5 0.5 0.5))) 1.0) in
    let w0 : World := set_prev_transform s.world s.entity (transform_from_translation (vec3 0.0 0.0 0.0)) in
    let w : World := insert_component w0 s.entity transform_name
                        (Any.any (transform_from_translation (vec3 10.0 0.0 0.0))) in
    match interpolated_transform w s.entity 0.5 {
        Option.some t =>
            let p : Vec3 := transform_translation t in
            f64_abs (p.x - 5.0) < 0.000001,
        Option.none => false
    }

#[test]
def test_interpolate_transforms_writes_the_midpoint : Bool :=
    let s : Spawned :=
        spawn_rigid_body empty_world (transform_from_translation (vec3 0.0 0.0 0.0))
                         (body_from_collider (collider (shape_box (vec3 0.5 0.5 0.5))) 1.0) in
    let w0 : World := set_prev_transform s.world s.entity (transform_from_translation (vec3 1.0 0.0 0.0)) in
    let w : World := insert_component w0 s.entity transform_name
                        (Any.any (transform_from_translation (vec3 3.0 0.0 0.0))) in
    let wi : World := interpolate_transforms w 0.25 in
    let p : Vec3 := translation_of wi s.entity in
    f64_abs (p.x - 1.5) < 0.000001
