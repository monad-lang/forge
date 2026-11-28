// forge-physics increment 1: bodies, commands and the fixed-step integrator.

use lib::{
    RigidBody, body_dynamic, body_static, body_kind, body_kind_is_static,
    body_inv_mass, body_inv_inertia, body_linear_velocity, body_angular_velocity,
    body_with_velocity, body_with_damping, body_from_collider,
    spawn_rigid_body, entity_body, entity_prev_transform,
    physics_step_dt, apply_force, apply_impulse, apply_impulse_at, world_commands, commands_len,
    default_density
}
use forge_core::ecs {World, Entity, Spawned, empty_world}
use forge_math {
    Vec3, vec3, v3_length_sq, f64_abs, f64_pi
}
use forge_scene {
    transform_from_translation, entity_transform, transform_translation
}
use forge_collide {collider, shape_box, shape_sphere, shape_plane, Collider}

def near (eps : F64) (a : F64) (b : F64) : Bool := f64_abs (a - b) < eps

def dt : F64 := 1.0 / 60.0

def gravity : Vec3 := vec3 0.0 (0.0 - 9.81) 0.0

#[terminating]
def run_go (n : I64) (g : Vec3) (w : World) : World :=
    if n < 1 then w else run_go (n - 1) g (physics_step_dt w dt g)

def run_steps (n : I64) (w : World) : World := run_go n gravity w

def run_zero_g (n : I64) (w : World) : World := run_go n (vec3 0.0 0.0 0.0) w

def translation_of (w : World) (e : Entity) : Vec3 :=
    match entity_transform w e {
        Option.some t => transform_translation t,
        Option.none => vec3 0.0 0.0 0.0
    }

def velocity_of (w : World) (e : Entity) : Vec3 :=
    match entity_body w e {
        Option.some b => body_linear_velocity b,
        Option.none => vec3 0.0 0.0 0.0
    }

def angular_of (w : World) (e : Entity) : Vec3 :=
    match entity_body w e {
        Option.some b => body_angular_velocity b,
        Option.none => vec3 0.0 0.0 0.0
    }

// ── Free fall ───────────────────────────────────────────────────────

/// Semi-implicit Euler lags the analytic `1/2 g t^2` by exactly `1/2 g dt t`.
#[test]
def test_free_fall_within_the_semi_implicit_bound : Bool :=
    let b : RigidBody := body_dynamic 2.0 (vec3 1.0 1.0 1.0) in
    let s : Spawned := spawn_rigid_body empty_world (transform_from_translation (vec3 0.0 100.0 0.0)) b in
    let w : World := run_steps 60 s.world in
    let p : Vec3 := translation_of w s.entity in
    let v : Vec3 := velocity_of w s.entity in
    let t : F64 := 1.0 in
    let analytic : F64 := 100.0 - 0.5 * 9.81 * t * t in
    let bound : F64 := 0.5 * 9.81 * dt * t + 0.000001 in
    f64_abs (p.y - analytic) <= bound && f64_abs p.x < 0.000001
        && f64_abs (v.y + 9.81 * t) < 0.000001

// ── Damping ─────────────────────────────────────────────────────────

#[test]
def test_linear_damping_decays_velocity : Bool :=
    let b : RigidBody :=
        body_with_damping (body_dynamic 1.0 (vec3 1.0 1.0 1.0)) 1.0 1.0 in
    let b2 : RigidBody := body_with_velocity b (vec3 10.0 0.0 0.0) in
    let s : Spawned := spawn_rigid_body empty_world (transform_from_translation (vec3 0.0 0.0 0.0)) b2 in
    let w : World := run_zero_g 60 s.world in
    let v : Vec3 := velocity_of w s.entity in
    // v = 10 / (1 + dt)^60, about 10/e.
    v.x < 3.75 && v.x > 3.6

// ── Static ──────────────────────────────────────────────────────────

#[test]
def test_static_body_never_moves : Bool :=
    let s : Spawned :=
        spawn_rigid_body empty_world (transform_from_translation (vec3 1.0 10.0 2.0)) body_static in
    let w : World := run_steps 600 s.world in
    match entity_body w s.entity {
        Option.some b0 =>
            let b : RigidBody := b0 in
            let p : Vec3 := translation_of w s.entity in
            let v : Vec3 := body_linear_velocity b in
            body_kind_is_static (body_kind b)
                && f64_abs (p.y - 10.0) < 0.000000001 && v3_length_sq v < 0.000000001,
        Option.none => false
    }

// ── Commands ────────────────────────────────────────────────────────

/// An impulse is applied on the next step, exactly once, and the buffer is
/// empty afterwards.
#[test]
def test_impulse_is_consumed_exactly_once : Bool :=
    let b : RigidBody := body_dynamic 2.0 (vec3 1.0 1.0 1.0) in
    let s : Spawned := spawn_rigid_body empty_world (transform_from_translation (vec3 0.0 0.0 0.0)) b in
    let w1 : World := apply_impulse s.world s.entity (vec3 10.0 0.0 0.0) in
    let w2 : World := run_zero_g 1 w1 in
    let v1 : Vec3 := velocity_of w2 s.entity in
    let w3 : World := run_zero_g 1 w2 in
    let v2 : Vec3 := velocity_of w3 s.entity in
    let pending : I64 := commands_len (world_commands w2) in
    f64_abs (v1.x - 5.0) < 0.000001 && f64_abs (v2.x - 5.0) < 0.000001 && pending == 0

#[test]
def test_force_acts_for_one_step : Bool :=
    let b : RigidBody := body_dynamic 2.0 (vec3 1.0 1.0 1.0) in
    let s : Spawned := spawn_rigid_body empty_world (transform_from_translation (vec3 0.0 0.0 0.0)) b in
    let w1 : World := apply_force s.world s.entity (vec3 12.0 0.0 0.0) in
    let w2 : World := run_zero_g 1 w1 in
    let v : Vec3 := velocity_of w2 s.entity in
    let w3 : World := run_zero_g 1 w2 in
    let v2 : Vec3 := velocity_of w3 s.entity in
    f64_abs (v.x - 0.1) < 0.000001 && f64_abs (v2.x - 0.1) < 0.000001

#[test]
def test_off_centre_impulse_spins_the_body : Bool :=
    let b : RigidBody :=
        body_dynamic 1.0 (vec3 0.16666666666666666 0.16666666666666666 0.16666666666666666) in
    let s : Spawned := spawn_rigid_body empty_world (transform_from_translation (vec3 0.0 0.0 0.0)) b in
    let w1 : World := apply_impulse_at s.world s.entity (vec3 1.0 0.0 0.0) (vec3 0.0 1.0 0.0) in
    let w2 : World := run_zero_g 1 w1 in
    let wv : Vec3 := angular_of w2 s.entity in
    // r x J = (0,1,0) x (1,0,0) = (0,0,-1); inv inertia 6 gives -6.
    f64_abs (wv.z + 6.0) < 0.000001 && f64_abs wv.x < 0.000001

#[test]
def test_command_can_target_another_body_only : Bool :=
    let b : RigidBody := body_dynamic 1.0 (vec3 1.0 1.0 1.0) in
    let s1 : Spawned := spawn_rigid_body empty_world (transform_from_translation (vec3 0.0 0.0 0.0)) b in
    let s2 : Spawned := spawn_rigid_body s1.world (transform_from_translation (vec3 5.0 0.0 0.0)) b in
    let w1 : World := apply_impulse s2.world s1.entity (vec3 3.0 0.0 0.0) in
    let w2 : World := run_zero_g 1 w1 in
    let v1 : Vec3 := velocity_of w2 s1.entity in
    let v2 : Vec3 := velocity_of w2 s2.entity in
    f64_abs (v1.x - 3.0) < 0.000001 && v3_length_sq v2 < 0.000001

// ── Mass properties ─────────────────────────────────────────────────

#[test]
def test_box_body_mass_and_inertia : Bool :=
    let c : Collider := collider (shape_box (vec3 0.5 0.5 0.5)) in
    let b : RigidBody := body_from_collider c 1.0 in
    let i : Vec3 := body_inv_inertia b in
    f64_abs (body_inv_mass b - 1.0) < 0.000001
        && f64_abs (i.x - 6.0) < 0.000001 && f64_abs (i.y - 6.0) < 0.000001
        && f64_abs (i.z - 6.0) < 0.000001

#[test]
def test_sphere_body_inertia : Bool :=
    let c : Collider := collider (shape_sphere 1.0) in
    let b : RigidBody := body_from_collider c 1.0 in
    let m : F64 := (4.0 / 3.0) * f64_pi in
    let i : Vec3 := body_inv_inertia b in
    f64_abs (body_inv_mass b - (1.0 / m)) < 0.000001
        && f64_abs (i.x - (1.0 / (0.4 * m))) < 0.000001 && f64_abs (i.y - i.x) < 0.000001

#[test]
def test_plane_collider_makes_a_static_body : Bool :=
    let c : Collider := collider (shape_plane (vec3 0.0 1.0 0.0) 0.0) in
    let b : RigidBody := body_from_collider c default_density in
    body_kind_is_static (body_kind b) && f64_abs (body_inv_mass b) < 0.000000001

// ── Previous pose ───────────────────────────────────────────────────

#[test]
def test_previous_pose_is_the_step_start : Bool :=
    let b : RigidBody := body_with_velocity (body_dynamic 1.0 (vec3 1.0 1.0 1.0)) (vec3 6.0 0.0 0.0) in
    let s : Spawned := spawn_rigid_body empty_world (transform_from_translation (vec3 1.0 0.0 0.0)) b in
    let w : World := run_zero_g 1 s.world in
    match entity_prev_transform w s.entity {
        Option.some p =>
            let pp : Vec3 := transform_translation p in
            near 0.000001 pp.x 1.0,
        Option.none => false
    }
