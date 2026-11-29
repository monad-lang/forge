// forge-physics: per-body gravity (the field provider V8 adds) and the
// no-body/no-awake early-outs.

use lib::{
    RigidBody, body_dynamic, body_static, body_with_sleeping, body_sleeping,
    spawn_rigid_body, entity_body, body_linear_velocity,
    physics_step_dt, physics_step_dt_field,
    world_manifolds, manifolds_len, world_commands, commands_len
}
use forge_core::ecs {World, Entity, Spawned, empty_world}
use forge_math {Vec3, vec3, f64_abs}
use forge_scene {transform_from_translation, entity_transform, transform_translation}
use forge_collide {collider, shape_box, set_collider}

def field_dt : F64 := 1.0 / 60.0

def field_gravity : Vec3 := vec3 0.0 (0.0 - 9.81) 0.0

def field_pos (w : World) (e : Entity) : Vec3 :=
    match entity_transform w e {
        Option.some t => transform_translation t,
        Option.none => vec3 0.0 0.0 0.0
    }

def field_vel (w : World) (e : Entity) : Vec3 :=
    match entity_body w e {
        Option.some b => body_linear_velocity b,
        Option.none => vec3 0.0 0.0 0.0
    }

#[terminating]
def field_run_const (n : I64) (w : World) : World :=
    if n < 1 then w else field_run_const (n - 1) (physics_step_dt w field_dt field_gravity)

#[terminating]
def field_run_field (n : I64) (w : World) : World :=
    if n < 1
    then w
    else field_run_field (n - 1) (physics_step_dt_field w field_dt (fn (_ : Vec3) => field_gravity))

/// A field that pushes away from x = 0 in both directions.
def spread (p : Vec3) : Vec3 :=
    if p.x > 0.0
    then vec3 10.0 0.0 0.0
    else vec3 (0.0 - 10.0) 0.0 0.0

#[test]
def test_field_gravity_is_sampled_per_body : Bool :=
    let s1 : Spawned :=
        spawn_rigid_body empty_world (transform_from_translation (vec3 (0.0 - 3.0) 0.0 0.0))
            (body_dynamic 2.0 (vec3 1.0 1.0 1.0)) in
    let s2 : Spawned :=
        spawn_rigid_body s1.world (transform_from_translation (vec3 3.0 0.0 0.0))
            (body_dynamic 2.0 (vec3 1.0 1.0 1.0)) in
    let w : World := physics_step_dt_field s2.world field_dt spread in
    let v1 : Vec3 := field_vel w s1.entity in
    let v2 : Vec3 := field_vel w s2.entity in
    v1.x < 0.0 && v2.x > 0.0

#[test]
def test_a_constant_field_matches_constant_gravity : Bool :=
    let s : Spawned :=
        spawn_rigid_body empty_world (transform_from_translation (vec3 0.0 100.0 0.0))
            (body_dynamic 2.0 (vec3 1.0 1.0 1.0)) in
    let p1 : Vec3 := field_pos (field_run_const 30 s.world) s.entity in
    let p2 : Vec3 := field_pos (field_run_field 30 s.world) s.entity in
    f64_abs (p1.x - p2.x) < 0.000000001
        && f64_abs (p1.y - p2.y) < 0.000000001
        && f64_abs (p1.z - p2.z) < 0.000000001

#[test]
def test_a_sleeping_body_ignores_a_field : Bool :=
    let b : RigidBody := body_with_sleeping (body_dynamic 2.0 (vec3 1.0 1.0 1.0)) true in
    let s : Spawned :=
        spawn_rigid_body empty_world (transform_from_translation (vec3 1.0 2.0 3.0)) b in
    let w : World := physics_step_dt_field s.world field_dt (fn (_ : Vec3) => vec3 1000.0 0.0 0.0) in
    let p : Vec3 := field_pos w s.entity in
    f64_abs (p.x - 1.0) < 0.000000001
        && f64_abs (p.y - 2.0) < 0.000000001
        && f64_abs (p.z - 3.0) < 0.000000001
        && (match entity_body w s.entity {
                Option.some b0 => body_sleeping b0,
                Option.none => false
            })

#[test]
def test_a_static_only_world_needs_no_step : Bool :=
    let s : Spawned :=
        spawn_rigid_body empty_world (transform_from_translation (vec3 1.0 10.0 2.0)) body_static in
    let w : World := physics_step_dt_field s.world field_dt (fn (_ : Vec3) => field_gravity) in
    let p : Vec3 := field_pos w s.entity in
    f64_abs (p.y - 10.0) < 0.000000001 && manifolds_len (world_manifolds w) == 0

#[test]
def test_no_bodies_clears_a_queued_command : Bool :=
    let w : World := physics_step_dt_field empty_world field_dt (fn (_ : Vec3) => field_gravity) in
    commands_len (world_commands w) == 0
