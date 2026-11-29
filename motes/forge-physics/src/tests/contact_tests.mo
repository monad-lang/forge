// forge-physics increment 2: contact manifolds and the sequential-impulse
// solver.

use std::derive {}
use init::copy {Copy}
use lib::{
    RigidBody, body_from_collider, body_with_friction, body_with_restitution,
    spawn_rigid_body, spawn_static_collider, entity_body, physics_step_dt, body_static,
    body_with_velocity, body_linear_velocity, body_angular_velocity,
    build_manifolds, manifolds_len, manifolds_items, manifold_points, manifold_point_count,
    manifold_normal, Manifolds, world_manifolds
}
use forge_core::ecs {World, Entity, Spawned, empty_world}
use forge_math {
    Vec3, vec3, v3_zero, v3_add, v3_scale, v3_sub, v3_dot, v3_length, v3_length_sq,
    Quat, quat_identity, quat_from_axis_angle, quat_rotate, f64_abs, f64_max, f64_pi,
    f64_sin, f64_cos
}
use forge_scene {
    NodeTransform, transform_new, transform_identity, transform_from_translation,
    entity_transform, transform_translation
}
use forge_collide {
    collider, set_collider, shape_box, shape_sphere, shape_plane, Collider
}

def dt : F64 := 1.0 / 60.0

def gravity : Vec3 := vec3 0.0 (0.0 - 9.81) 0.0

def zero_g : Vec3 := vec3 0.0 0.0 0.0

#[terminating]
def run_go (n : I64) (g : Vec3) (w : World) : World :=
    if n < 1 then w else run_go (n - 1) g (physics_step_dt w dt g)

def run (n : I64) (w : World) : World := run_go n gravity w

def run_zero (n : I64) (w : World) : World := run_go n zero_g w

def translation_of (w : World) (e : Entity) : Vec3 :=
    match entity_transform w e {
        Option.some t => transform_translation t,
        Option.none => v3_zero
    }

def rotation_of (w : World) (e : Entity) : Quat :=
    match entity_transform w e {
        Option.some t => t.rotation,
        Option.none => quat_identity
    }

def body_of (w : World) (e : Entity) : RigidBody :=
    match entity_body w e {
        Option.some b0 => let b : RigidBody := b0 in b,
        Option.none => body_static
    }

def velocity_of (w : World) (e : Entity) : Vec3 :=
    body_linear_velocity (body_of w e)

def upness (w : World) (e : Entity) : F64 :=
    v3_dot (quat_rotate (rotation_of w e) (vec3 0.0 1.0 0.0)) (vec3 0.0 1.0 0.0)

/// A static ground plane `n . p + d <= 0`.
def ground (w : World) (n : Vec3) (d : F64) : Spawned :=
    spawn_static_collider w transform_identity (collider (shape_plane n d))

def spawn_box (w : World) (p : Vec3) (q : Quat) (half : Vec3) (mu : F64) (e : F64) : Spawned :=
    let c : Collider := collider (shape_box half) in
    let b : RigidBody :=
        body_with_restitution (body_with_friction (body_from_collider c 1.0) mu) e in
    let s : Spawned := spawn_rigid_body w (transform_new p q (vec3 1.0 1.0 1.0)) b in
    let w2 : World := set_collider s.world s.entity c in
    { world := w2, entity := s.entity : Spawned }

def spawn_sphere (w : World) (p : Vec3) (r : F64) (v : Vec3) (mu : F64) (e : F64) : Spawned :=
    let c : Collider := collider (shape_sphere r) in
    let b : RigidBody :=
        body_with_velocity (body_with_restitution (body_with_friction (body_from_collider c 1.0) mu) e) v in
    let s : Spawned := spawn_rigid_body w (transform_from_translation p) b in
    let w2 : World := set_collider s.world s.entity c in
    { world := w2, entity := s.entity : Spawned }

def box_density_body (c : Collider) : RigidBody := body_from_collider c 1.0

// ── Resting contact ─────────────────────────────────────────────────

#[test]
def test_box_rests_on_a_plane_without_jitter : Bool :=
    let g : Spawned := ground empty_world (vec3 0.0 1.0 0.0) 0.0 in
    let s : Spawned := spawn_box g.world (vec3 0.0 0.5 0.0) quat_identity (vec3 0.5 0.5 0.5) 0.6 0.0 in
    let w : World := run 600 s.world in
    let p : Vec3 := translation_of w s.entity in
    let v : Vec3 := velocity_of w s.entity in
    let wv : Vec3 := body_angular_velocity (body_of w s.entity) in
    f64_abs (p.y - 0.5) < 0.02 && f64_abs p.x < 0.01 && f64_abs p.z < 0.01
        && v3_length v < 0.05 && v3_length wv < 0.05 && upness w s.entity > 0.999

#[test]
def test_box_on_plane_has_a_four_point_manifold : Bool :=
    let g : Spawned := ground empty_world (vec3 0.0 1.0 0.0) 0.0 in
    let s : Spawned := spawn_box g.world (vec3 0.0 0.49 0.0) quat_identity (vec3 0.5 0.5 0.5) 0.6 0.0 in
    let ms : Manifolds := build_manifolds s.world in
    manifolds_len ms == 1
        && (match manifolds_items ms {
                List.cons m _ => manifold_point_count m == 4,
                List.empty => false
            })

#[test]
def test_five_box_stack_stays_standing : Bool :=
    let g : Spawned := ground empty_world (vec3 0.0 1.0 0.0) 0.0 in
    let half : Vec3 := vec3 0.5 0.5 0.5 in
    let b0 : Spawned := spawn_box g.world (vec3 0.0 0.5 0.0) quat_identity half 0.6 0.0 in
    let b1 : Spawned := spawn_box b0.world (vec3 0.0 1.5 0.0) quat_identity half 0.6 0.0 in
    let b2 : Spawned := spawn_box b1.world (vec3 0.0 2.5 0.0) quat_identity half 0.6 0.0 in
    let b3 : Spawned := spawn_box b2.world (vec3 0.0 3.5 0.0) quat_identity half 0.6 0.0 in
    let b4 : Spawned := spawn_box b3.world (vec3 0.0 4.5 0.0) quat_identity half 0.6 0.0 in
    let w : World := run 600 b4.world in
    let standing : Entity -> F64 -> Bool := fn (e : Entity) => fn (y0 : F64) =>
        let p : Vec3 := translation_of w e in
        f64_abs (p.y - y0) < 0.1 && f64_abs p.x < 0.05 && f64_abs p.z < 0.05
            && upness w e > 0.98 in
    standing b0.entity 0.5 && standing b1.entity 1.5 && standing b2.entity 2.5
        && standing b3.entity 3.5 && standing b4.entity 4.5

// ── Restitution ─────────────────────────────────────────────────────

#[derive Copy Clone]
struct Bounce {
    world : World,
    hit : Bool,
    best : F64
}

#[terminating]
def bounce_go (b : Bounce) (e : Entity) (n : I64) : Bounce :=
    if n < 1 then b
    else
        let w : World := physics_step_dt b.world dt gravity in
        let y0 : Vec3 := translation_of w e in
        let y : F64 := y0.y in
        let hit : Bool := b.hit || y < 0.55 in
        let best : F64 := if hit then f64_max b.best y else b.best in
        bounce_go { world := w, hit := hit, best := best : Bounce } e (n - 1)

/// A sphere's rebound apex is roughly `e^2` of the drop height.
#[test]
def test_restitution_bounces_higher_than_inelastic : Bool :=
    let g1 : Spawned := ground empty_world (vec3 0.0 1.0 0.0) 0.0 in
    let s1 : Spawned := spawn_sphere g1.world (vec3 0.0 2.0 0.0) 0.5 v3_zero 0.0 0.8 in
    let b01 : Bounce := { world := s1.world, hit := false, best := 0.0 : Bounce } in
    let b1 : Bounce := bounce_go b01 s1.entity 150 in
    let g2 : Spawned := ground empty_world (vec3 0.0 1.0 0.0) 0.0 in
    let s2 : Spawned := spawn_sphere g2.world (vec3 0.0 2.0 0.0) 0.5 v3_zero 0.0 0.0 in
    let b02 : Bounce := { world := s2.world, hit := false, best := 0.0 : Bounce } in
    let b2 : Bounce := bounce_go b02 s2.entity 150 in
    // Drop 1.5 m: e=0.8 keeps about 0.64 of it (apex ~1.46); e=0 rests ~0.5.
    b1.best > 1.2 && b1.best < 1.8 && b2.best < 0.7

// ── Incline ─────────────────────────────────────────────────────────

def incline_plane (theta : F64) : Vec3 :=
    vec3 (0.0 - f64_sin theta) (f64_cos theta) 0.0

def incline_rotation (theta : F64) : Quat :=
    quat_from_axis_angle (vec3 0.0 0.0 1.0) theta

/// Displacement from the starting point, along the plane's down-slope.
def slope_slip (w : World) (e : Entity) (p0 : Vec3) (theta : F64) : F64 :=
    let d : Vec3 := v3_sub (translation_of w e) p0 in
    let down : Vec3 := vec3 (0.0 - f64_cos theta) (0.0 - f64_sin theta) 0.0 in
    v3_dot d down

def incline_scene (theta : F64) (mu : F64) : Pair World Entity :=
    let n : Vec3 := incline_plane theta in
    let g : Spawned := ground empty_world n 0.0 in
    let p0 : Vec3 := v3_scale n 0.5005 in
    let s : Spawned := spawn_box g.world p0 (incline_rotation theta) (vec3 0.5 0.5 0.5) mu 0.0 in
    Pair.pair s.world s.entity

#[test]
def test_incline_sticks_below_the_friction_angle : Bool :=
    let theta : F64 := 0.2617993877991494 in
    match incline_scene theta 0.5 {
        Pair.pair w0 e =>
            let w : World := run 240 w0 in
            f64_abs (slope_slip w e (v3_scale (incline_plane theta) 0.5005) theta) < 0.05
    }

#[test]
def test_incline_slides_above_the_friction_angle : Bool :=
    let theta : F64 := 0.6981317007977318 in
    match incline_scene theta 0.5 {
        Pair.pair w0 e =>
            let w : World := run 240 w0 in
            slope_slip w e (v3_scale (incline_plane theta) 0.5005) theta > 0.2
    }

// ── Elastic collision ───────────────────────────────────────────────

#[test]
def test_elastic_collision_conserves_momentum : Bool :=
    let a : Spawned := spawn_sphere empty_world (vec3 (0.0 - 1.0) 0.0 0.0) 0.5
                                        (vec3 2.0 0.0 0.0) 0.0 1.0 in
    let b : Spawned := spawn_sphere a.world (vec3 1.0 0.0 0.0) 0.5
                                    (vec3 (0.0 - 2.0) 0.0 0.0) 0.0 1.0 in
    let w : World := run_zero 60 b.world in
    let va : Vec3 := velocity_of w a.entity in
    let vb : Vec3 := velocity_of w b.entity in
    // Equal masses: momentum is va + vb, and the rebound swaps the speeds.
    v3_length (v3_add va vb) < 0.05
        && f64_abs (va.x + 2.0) < 0.2 && f64_abs (vb.x - 2.0) < 0.2

// ── Determinism ─────────────────────────────────────────────────────

def three_box_world : Pair World Entity :=
    let g : Spawned := ground empty_world (vec3 0.0 1.0 0.0) 0.0 in
    let half : Vec3 := vec3 0.5 0.5 0.5 in
    let b0 : Spawned := spawn_box g.world (vec3 0.0 0.5 0.0) quat_identity half 0.6 0.1 in
    let b1 : Spawned := spawn_box b0.world (vec3 0.1 1.5 0.0) quat_identity half 0.6 0.1 in
    let b2 : Spawned := spawn_box b1.world (vec3 (0.0 - 0.1) 2.5 0.0) quat_identity half 0.6 0.1 in
    Pair.pair b2.world b2.entity

def same_body (wa : World) (wb : World) (e : Entity) : Bool :=
    let pa : Vec3 := translation_of wa e in
    let pb : Vec3 := translation_of wb e in
    let va : Vec3 := velocity_of wa e in
    let vb : Vec3 := velocity_of wb e in
    pa.x == pb.x && pa.y == pb.y && pa.z == pb.z
        && va.x == vb.x && va.y == vb.y && va.z == vb.z

#[test]
def test_two_runs_are_bit_identical : Bool :=
    match three_box_world {
        Pair.pair w0 e =>
            let base : World := w0 in
            let wa : World := run 200 base in
            let wb : World := run 200 base in
            same_body wa wb e
    }
