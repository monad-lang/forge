// forge-physics: the fixed-step integrator.
//
// `physics_step` is the body of the `fixed_update_s` system. This module owns
// the first and last phases of the pipeline (commands, gravity/damping, the
// semi-implicit Euler pose update, and writing `NodeTransform`s back); the
// contact and joint solvers slot in between.
//
// Semi-implicit Euler: velocities are updated first, then the pose moves by
// the NEW velocity. Over `n` steps at `dt` free fall is
// `p = p0 + 1/2 g t^2 + 1/2 g dt t`, so a test can bound the step error
// exactly.

use std::derive {}
use init::copy {Copy}
use init::shared {Shared}
use init::id {Id}
use forge_core::ecs {World, Entity, Spawned, spawn, insert_component, get_component_named}
use forge_core::query {query_entities}
use forge_core::world_m {WorldM}
use forge_math {
    Vec3, vec3, v3_zero, v3_add, v3_scale, v3_cross, v3_sub,
    Quat, quat_normalize
}
use forge_scene {NodeTransform, transform_name}
use forge_schedule {world_time, time_fixed_delta}
use lib::body {
    BodyState, BodyStates, RigidBody, body_name, body_kind_is_dynamic, body_kind_is_kinematic,
    body_linear_velocity, body_angular_velocity, body_inv_mass,
    body_inv_inertia, body_gravity_scale, body_linear_damping, body_angular_damping,
    body_with_velocity, body_with_angular_velocity, body_wake, body_sleeping, body_kind,
    quat_integrate, apply_inv_inertia, state_position, state_rotation, state_body,
    state_entity, state_transform, state_replace, state_find, body_states_items, body_states_len,
    body_states,
    state_with_body, state_with_position_rotation, prev_pose_name, state_prev
}
use lib::commands {
    PhysicsCommand, PhysicsCommands, commands_name, command_entity, take_commands,
    apply_force, apply_impulse, apply_impulse_at, apply_force_at, apply_torque, world_commands,
    commands_len
}
use lib::contact {
    Manifolds, build_manifolds, world_set_manifolds
}
use lib::solver {
    Prepared, prepare, solve_velocity, solve_position, manifolds_of_prepared
}
use lib::sleep {update_sleep, wake_on_contacts}
use lib::joints {solve_joints_velocity, solve_joints_position}

// ── Gravity resource ────────────────────────────────────────────────

pub def gravity_name : String := "forge.physics.gravity"

/// The world's gravity vector (the singleton resource's value).
pub struct GravityField {
    acceleration : Vec3
}

pub def gravity_acceleration (g : GravityField) : Vec3 := g.acceleration

/// Earth-like gravity, y down.
pub def default_gravity : GravityField := { acceleration := vec3 0.0 (0.0 - 9.81) 0.0 : GravityField }

def as_gravity (v : Any) : GravityField :=
    match v { Any.any x => let g : GravityField := x in g }

pub def world_gravity (world : World) : GravityField :=
    match List.first (query_entities world [gravity_name] []) {
        Option.some e =>
            match get_component_named world e gravity_name {
                Option.some v => as_gravity v,
                Option.none => default_gravity
            },
        Option.none => default_gravity
    }

pub def world_set_gravity (world : World) (g : GravityField) : World :=
    match List.first (query_entities world [gravity_name] []) {
        Option.some e => insert_component world e gravity_name (Any.any g),
        Option.none =>
            let s : Spawned := spawn world [Pair.pair gravity_name (Any.any g)] in
            s.world
    }

pub def world_set_gravity_vec (world : World) (v : Vec3) : World :=
    world_set_gravity world { acceleration := v : GravityField }

// ── Commands → bodies ───────────────────────────────────────────────

def entity_same (a : Entity) (b : Entity) : Bool :=
    a.id == b.id && a.generation == b.generation

def add_velocity (st : BodyState) (dv : Vec3) (dw : Vec3) : BodyState :=
    let b : RigidBody := state_body st in
    let v : Vec3 := v3_add (body_linear_velocity b) dv in
    let w : Vec3 := v3_add (body_angular_velocity b) dw in
    state_with_body st (body_with_angular_velocity (body_with_velocity b v) w)

/// Apply `j` at a world point (or at the centre when `at` is `None`).
def apply_impulse_to (st : BodyState) (j : Vec3) (at : Option Vec3) : BodyState :=
    let b : RigidBody := state_body st in
    if Bool.not (body_kind_is_dynamic (body_kind b))
    then st
    else
        let b1 : RigidBody := body_wake b in
        let p : Vec3 := state_position st in
        let dv : Vec3 := v3_scale j (body_inv_mass b1) in
        let dw : Vec3 :=
            match at {
                Option.none => v3_zero,
                Option.some q =>
                    let r : Vec3 := v3_sub q p in
                    apply_inv_inertia (state_rotation st) (body_inv_inertia b1) (v3_cross r j)
            } in
        let v : Vec3 := v3_add (body_linear_velocity b1) dv in
        let w : Vec3 := v3_add (body_angular_velocity b1) dw in
        state_with_body st (body_with_angular_velocity (body_with_velocity b1 v) w)

def command_step (dt : F64) (cmd : PhysicsCommand) (st : BodyState) : BodyState :=
    let e : Entity := command_entity cmd in
    if Bool.not (entity_same e (state_entity st))
    then st
    else
        match cmd {
            PhysicsCommand.force_cmd _ f => apply_impulse_to st (v3_scale f dt) Option.none,
            PhysicsCommand.force_at_cmd _ f p => apply_impulse_to st (v3_scale f dt) (Option.some p),
            PhysicsCommand.impulse_cmd _ j => apply_impulse_to st j Option.none,
            PhysicsCommand.impulse_at_cmd _ j p => apply_impulse_to st j (Option.some p),
            PhysicsCommand.torque_cmd _ t =>
                let b : RigidBody := state_body st in
                if Bool.not (body_kind_is_dynamic (body_kind b)) then st
                else
                    let b1 : RigidBody := body_wake b in
                    let dw : Vec3 :=
                        apply_inv_inertia (state_rotation st) (body_inv_inertia b1) (v3_scale t dt) in
                    let w : Vec3 := v3_add (body_angular_velocity b1) dw in
                    state_with_body st (body_with_angular_velocity b1 w)
        }

#[terminating]
def apply_command_go (dt : F64) (cmd : PhysicsCommand) (xs : List BodyState) : List BodyState :=
    match xs {
        List.empty => [],
        List.cons x rest =>
            List.cons (command_step dt cmd x) (apply_command_go dt cmd rest)
    }

#[terminating]
def apply_all_go (dt : F64) (cmds : List PhysicsCommand) (xs : List BodyState) : List BodyState :=
    match cmds {
        List.empty => xs,
        List.cons c rest => apply_all_go dt rest (apply_command_go dt c xs)
    }

// ── Integration ─────────────────────────────────────────────────────

def damped (v : Vec3) (damping : F64) (dt : F64) : Vec3 :=
    if damping <= 0.0 then v else v3_scale v (1.0 / (1.0 + damping * dt))

/// Integrate one body's velocities: gravity at the body's position, then
/// damping. Static and sleeping bodies are untouched; kinematic bodies keep
/// their set velocity. Sampling the field per body is what lets a planet have
/// radial gravity without a per-step force command (which would wake a
/// sleeper every frame).
def integrate_velocity (field : Shared (Vec3 -> Vec3)) (dt : F64) (st : BodyState) : BodyState :=
    let b : RigidBody := state_body st in
    if Bool.not (body_kind_is_dynamic (body_kind b)) || body_sleeping b
    then st
    else
        // The field is applied inside a `Shared.read` continuation: a
        // `Shared` no longer projects its payload, so the read hands the
        // function to the closure, which applies it to the body's position.
        let g : Vec3 := Shared.read field (fn (f : Vec3 -> Vec3) => f (state_position st)) in
        let v0 : Vec3 := body_linear_velocity b in
        let w0 : Vec3 := body_angular_velocity b in
        let v1 : Vec3 := v3_add v0 (v3_scale g (body_gravity_scale b * dt)) in
        let v2 : Vec3 := damped v1 (body_linear_damping b) dt in
        let w1 : Vec3 := damped w0 (body_angular_damping b) dt in
        state_with_body st (body_with_angular_velocity (body_with_velocity b v2) w1)

#[terminating]
def integrate_velocities_go (field : Shared (Vec3 -> Vec3)) (dt : F64) (xs : List BodyState) : List BodyState :=
    match xs {
        List.empty => [],
        List.cons x rest =>
            List.cons (integrate_velocity field dt x) (integrate_velocities_go field dt rest)
    }

/// Advance one body's pose by its velocity. Kinematic bodies move too;
/// static and sleeping bodies do not.
def integrate_pose (dt : F64) (st : BodyState) : BodyState :=
    let b : RigidBody := state_body st in
    let movable : Bool :=
        body_kind_is_dynamic (body_kind b) || body_kind_is_kinematic (body_kind b) in
    if Bool.not movable || body_sleeping b
    then st
    else
        let p : Vec3 := v3_add (state_position st) (v3_scale (body_linear_velocity b) dt) in
        let q : Quat := quat_integrate (state_rotation st) (body_angular_velocity b) dt in
        state_with_position_rotation st p q

#[terminating]
def integrate_poses_go (dt : F64) (xs : List BodyState) : List BodyState :=
    match xs {
        List.empty => [],
        List.cons x rest => List.cons (integrate_pose dt x) (integrate_poses_go dt rest)
    }

// ── Write-back ──────────────────────────────────────────────────────

#[terminating]
def write_bodies_go (world : World) (xs : List BodyState) : World :=
    match xs {
        List.empty => world,
        List.cons st rest =>
            let b : RigidBody := state_body st in
            let t : NodeTransform := state_transform st in
            let prev : NodeTransform := state_prev st in
            let w1 : World := insert_component world (state_entity st) body_name (Any.any b) in
            let w2 : World := insert_component w1 (state_entity st) transform_name (Any.any t) in
            let w3 : World := insert_component w2 (state_entity st) prev_pose_name (Any.any prev) in
            write_bodies_go w3 rest
    }

// ── The step ────────────────────────────────────────────────────────

pub def velocity_iterations : I64 := 8

pub def position_iterations : I64 := 3

pub def joint_iterations : I64 := 8

/// Does this body need a step? A sleeper and a static body do not; a dynamic
/// body that is awake (to integrate, solve or accumulate sleep time) and a
/// kinematic body (its set velocity moves it) do.
def body_needs_step (st : BodyState) : Bool :=
    let b : RigidBody := state_body st in
    if body_sleeping b
    then false
    else if body_kind_is_dynamic (body_kind b)
    then true
    else body_kind_is_kinematic (body_kind b)

/// Does any body need a step? The list is viewed through `Shared`, so the
/// caller can still move it into the solver afterwards.
#[terminating]
def body_needs_step_go (xs : Shared (List BodyState)) : Bool :=
    Shared.read xs (fn (ys : List BodyState) =>
        match ys {
            List.empty => false,
            List.cons x rest => body_needs_step x || body_needs_step_go (Shared.of rest)
        })

/// One fixed step with an explicit gravity field and `dt` (tests and the host
/// use this; `physics_step` reads them from the world). The field is sampled
/// once per dynamic body, so planet gravity is per body without commands.
pub def physics_step_dt_field (world : World) (dt : F64) (field : Vec3 -> Vec3) : World :=
    let states : BodyStates := body_states world in
    let xs : List BodyState := body_states_items states in
    let count : I64 := body_states_len states in
    let need : Bool := body_needs_step_go (Shared.of (body_states_items states)) in
    if count == 0
    then
        // Nothing to simulate: only the command buffer needs clearing.
        match take_commands world {
            Pair.pair cleared _ => cleared
        }
    else if Bool.not (commands_len (world_commands world) > 0 || need)
    then world
    else
        let field_s : Shared (Vec3 -> Vec3) := Shared.of field in
        let taken : Pair World (List PhysicsCommand) := take_commands world in
        match taken {
            Pair.pair after_cmd0 cmds =>
                let after_cmd : World := after_cmd0 in
                let applied : List BodyState := apply_all_go dt cmds xs in
                // Contacts are built from the poses at the start of the step.
                let manifolds : Manifolds := build_manifolds after_cmd in
                // A moving body in contact wakes a sleeper before it is solved.
                let s0 : BodyStates := wake_on_contacts { items := applied : BodyStates } manifolds in
                let integrated : List BodyState :=
                    integrate_velocities_go field_s dt (body_states_items s0) in
                let sv : BodyStates := { items := integrated : BodyStates } in
                let prepared : Prepared := prepare sv manifolds in
                match solve_velocity sv prepared velocity_iterations {
                    Pair.pair solved solved_pm0 =>
                        let solved_pm : Prepared := solved_pm0 in
                        // Joints run after the contacts, then positions move.
                        let jointed : BodyStates :=
                            solve_joints_velocity after_cmd solved dt joint_iterations in
                        let posed : List BodyState := integrate_poses_go dt (body_states_items jointed) in
                        let s1 : BodyStates := { items := posed : BodyStates } in
                        let corrected : BodyStates :=
                            solve_position s1 solved_pm position_iterations in
                        let joint_pos : BodyStates :=
                            solve_joints_position after_cmd corrected joint_iterations in
                        let slept : BodyStates := update_sleep joint_pos dt in
                        let persisted : Manifolds := manifolds_of_prepared solved_pm in
                        let w1 : World := world_set_manifolds after_cmd persisted in
                        write_bodies_go w1 (body_states_items slept)
                }
        }

/// One fixed step with one constant acceleration (the flat-level path).
pub def physics_step_dt (world : World) (dt : F64) (g : Vec3) : World :=
    physics_step_dt_field world dt (fn (_ : Vec3) => g)

/// The `fixed_update_s` step with an explicit field.
pub def physics_step_field (world : World) (field : Vec3 -> Vec3) : World :=
    let dt : F64 := time_fixed_delta (world_time world) in
    physics_step_dt_field world dt field

/// The `fixed_update_s` step, using the world's clock and constant gravity.
pub def physics_step (world : World) : World :=
    let dt : F64 := time_fixed_delta (world_time world) in
    let g : Vec3 := gravity_acceleration (world_gravity world) in
    physics_step_dt world dt g

/// The system form, with a constant gravity resource.
pub def physics_system : WorldM Id Unit := WorldM.modify physics_step

/// The system form, with a sampled gravity field.
pub def physics_system_field (field : Vec3 -> Vec3) : WorldM Id Unit :=
    WorldM.modify (fn (w : World) => physics_step_field w field)
