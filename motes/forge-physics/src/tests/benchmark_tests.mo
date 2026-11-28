// forge-physics: the Phase 12 budget — 100 dynamic bodies at 60 Hz.
//
// The harness's per-test time is the native benchmark. The test also checks
// that the grid lands on the plane instead of tunnelling.

use std::derive {}
use lib::{
    RigidBody, body_from_collider, body_with_friction, spawn_rigid_body,
    spawn_static_collider, physics_step_dt, body_name, entity_body, body_kind,
    body_kind_is_dynamic
}
use forge_core::ecs {World, Spawned, Entity, empty_world}
use forge_core::query {query_entities}
use forge_math {Vec3, vec3, Quat, quat_identity}
use forge_scene {transform_new, transform_identity, entity_transform, transform_translation}
use forge_collide {collider, set_collider, shape_box, shape_plane, Collider}

def dt : F64 := 1.0 / 60.0

def gravity : Vec3 := vec3 0.0 (0.0 - 9.81) 0.0

#[terminating]
def run_go (n : I64) (w : World) : World :=
    if n < 1 then w else run_go (n - 1) (physics_step_dt w dt gravity)

def ground (w : World) : Spawned :=
    spawn_static_collider w transform_identity
        (collider (shape_plane (vec3 0.0 1.0 0.0) 0.0))

def box_entity (w : World) (i : I64) : Spawned :=
    let half : Vec3 := vec3 0.5 0.5 0.5 in
    let c : Collider := collider (shape_box half) in
    let b : RigidBody := body_with_friction (body_from_collider c 1.0) 0.6 in
    let col : I64 := I64.mod i 10 in
    let row : I64 := I64.div i 10 in
    let x : F64 := I64.to_f64 col * 1.2 - 5.4 in
    let z : F64 := I64.to_f64 row * 1.2 - 5.4 in
    let s : Spawned := spawn_rigid_body w (transform_new (vec3 x 1.0 z) quat_identity (vec3 1.0 1.0 1.0)) b in
    let w2 : World := set_collider s.world s.entity c in
    { world := w2, entity := s.entity : Spawned }

#[terminating]
def spawn_grid_go (w : World) (i : I64) (n : I64) : World :=
    if i >= n then w
    else
        let s : Spawned := box_entity w i in
        spawn_grid_go s.world (i + 1) n

def high_enough (w : World) (e : Entity) : Bool :=
    match entity_transform w e {
        Option.some t =>
            let p : Vec3 := transform_translation t in
            p.y > 0.35 && p.y < 1.6,
        Option.none => false
    }

/// One pass: count dynamic bodies and check each; the ground is static.
#[terminating]
def check_bodies (w : World) (es : List Entity) (count : I64) (ok : Bool) : Pair I64 Bool :=
    match es {
        List.empty => Pair.pair count ok,
        List.cons e rest =>
            let dynamic : Bool :=
                match entity_body w e {
                    Option.some b0 => let b : RigidBody := b0 in body_kind_is_dynamic (body_kind b),
                    Option.none => false
                } in
            if dynamic
            then check_bodies w rest (count + 1) (ok && high_enough w e)
            else check_bodies w rest count ok
    }

/// Setup only (the harness time is the 100-body spawn cost).
#[test]
def test_budget_spawn_100_bodies : Bool :=
    let g : Spawned := ground empty_world in
    let w : World := spawn_grid_go g.world 0 100 in
    match check_bodies w (query_entities w [body_name] []) 0 true {
        Pair.pair count ok => I64.beq count 100 && ok
    }

#[test]
def test_budget_100_dynamic_bodies_60_steps : Bool :=
    let g : Spawned := ground empty_world in
    let w0 : World := spawn_grid_go g.world 0 100 in
    let w : World := run_go 60 w0 in
    match check_bodies w (query_entities w [body_name] []) 0 true {
        Pair.pair count ok => I64.beq count 100 && ok
    }
