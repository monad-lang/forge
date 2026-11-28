// forge-physics: distance and hinge joint tolerances.

use lib::{
    RigidBody, body_static, body_from_collider, body_with_friction, spawn_rigid_body,
    spawn_joint, joint_distance, joint_hinge, physics_step_dt
}
use forge_core::ecs {World, Entity, Spawned, empty_world}
use forge_math {
    Vec3, vec3, v3_zero, v3_add, v3_sub, v3_scale, v3_dot, v3_length,
    Quat, quat_identity, quat_rotate
}
use forge_scene {transform_from_translation, entity_transform, transform_translation}
use forge_collide {collider, set_collider, shape_box, Collider}

def dt : F64 := 1.0 / 60.0

def gravity : Vec3 := vec3 0.0 (0.0 - 9.81) 0.0

#[terminating]
def run_go (n : I64) (w : World) : World :=
    if n < 1 then w else run_go (n - 1) (physics_step_dt w dt gravity)

def pos_of (w : World) (e : Entity) : Vec3 :=
    match entity_transform w e {
        Option.some t => transform_translation t,
        Option.none => v3_zero
    }

def rot_of (w : World) (e : Entity) : Quat :=
    match entity_transform w e {
        Option.some t => t.rotation,
        Option.none => quat_identity
    }

def spawn_dynamic_box (w : World) (p : Vec3) : Spawned :=
    let c : Collider := collider (shape_box (vec3 0.5 0.5 0.5)) in
    let b : RigidBody := body_with_friction (body_from_collider c 1.0) 0.5 in
    let s : Spawned := spawn_rigid_body w (transform_from_translation p) b in
    let w2 : World := set_collider s.world s.entity c in
    { world := w2, entity := s.entity : Spawned }

// ── Distance ────────────────────────────────────────────────────────

#[test]
def test_distance_joint_holds_the_rod_length : Bool :=
    let anchor : Spawned :=
        spawn_rigid_body empty_world (transform_from_translation (vec3 0.0 0.0 0.0)) body_static in
    let box : Spawned := spawn_dynamic_box anchor.world (vec3 0.0 (0.0 - 1.0) 0.0) in
    let j : Spawned := spawn_joint box.world (joint_distance anchor.entity box.entity v3_zero v3_zero 1.0) in
    let w : World := run_go 300 j.world in
    let d : Vec3 := v3_sub (pos_of w box.entity) (pos_of w anchor.entity) in
    v3_length d > 0.98 && v3_length d < 1.02

// ── Hinge ───────────────────────────────────────────────────────────

#[test]
def test_hinge_keeps_the_anchor_and_the_axis : Bool :=
    let anchor : Spawned :=
        spawn_rigid_body empty_world (transform_from_translation (vec3 0.0 0.0 0.0)) body_static in
    let box : Spawned := spawn_dynamic_box anchor.world (vec3 0.0 (0.0 - 0.5) 0.0) in
    let h : Spawned :=
        spawn_joint box.world
            (joint_hinge anchor.entity box.entity
                         (vec3 0.0 0.0 0.0) (vec3 0.0 0.5 0.0)
                         (vec3 0.0 0.0 1.0) (vec3 0.0 0.0 1.0)
                         false 0.0 0.0 false 0.0 0.0) in
    let w : World := run_go 300 h.world in
    // The box's top anchor stays at the world origin.
    let top : Vec3 := v3_add (pos_of w box.entity) (v3_scale (quat_rotate (rot_of w box.entity) (vec3 0.0 1.0 0.0)) 0.5) in
    let ha : Vec3 := quat_rotate (rot_of w anchor.entity) (vec3 0.0 0.0 1.0) in
    let hb : Vec3 := quat_rotate (rot_of w box.entity) (vec3 0.0 0.0 1.0) in
    v3_length top < 0.02 && v3_dot ha hb > 0.99
