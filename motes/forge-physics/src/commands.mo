// forge-physics: the command buffer.
//
// Gameplay systems must not touch solver state, so forces and impulses are
// queued in the `"forge.physics.commands"` resource and consumed by the next
// fixed step (which applies each exactly once and clears the buffer). The
// buffer is a singleton entity holding a `List PhysicsCommand`, the same
// shape as forge-collide's contact resource.

use std::derive {}
use init::copy {Copy}
use forge_core::ecs {World, Entity, Spawned, spawn, insert_component, get_component_named}
use forge_core::query {query_entities}
use forge_math {Vec3}

/// One queued interaction. `force` acts for one fixed step (`F * dt`);
/// `impulse` acts immediately; the `_at` forms also apply torque at a world
/// point.
pub type PhysicsCommand {
    force_cmd (entity : Entity) (force : Vec3),
    force_at_cmd (entity : Entity) (force : Vec3) (point : Vec3),
    impulse_cmd (entity : Entity) (impulse : Vec3),
    impulse_at_cmd (entity : Entity) (impulse : Vec3) (point : Vec3),
    torque_cmd (entity : Entity) (torque : Vec3)
}

pub instance Copy PhysicsCommand {
    def copy (c : PhysicsCommand) : Pair PhysicsCommand PhysicsCommand := Pair.pair c c
}

pub def command_entity (c : PhysicsCommand) : Entity :=
    match c {
        PhysicsCommand.force_cmd e _ => e,
        PhysicsCommand.force_at_cmd e _ _ => e,
        PhysicsCommand.impulse_cmd e _ => e,
        PhysicsCommand.impulse_at_cmd e _ _ => e,
        PhysicsCommand.torque_cmd e _ => e
    }

/// The singleton's component value.
pub struct PhysicsCommands {
    commands : List PhysicsCommand
}

pub def commands_name : String := "forge.physics.commands"

pub def empty_commands : PhysicsCommands := { commands := [] : PhysicsCommands }

pub def commands_len (c : PhysicsCommands) : I64 := List.length c.commands

def as_commands (v : Any) : PhysicsCommands :=
    match v { Any.any x => let c : PhysicsCommands := x in c }

def commands_holder (world : World) : Option Entity :=
    List.first (query_entities world [commands_name] [])

/// The world's queued commands (`empty_commands` before the first write).
pub def world_commands (world : World) : PhysicsCommands :=
    match commands_holder world {
        Option.some e =>
            match get_component_named world e commands_name {
                Option.some v => as_commands v,
                Option.none => empty_commands
            },
        Option.none => empty_commands
    }

def spawn_holder (world : World) (c : PhysicsCommands) : World :=
    let s : Spawned := spawn world [Pair.pair commands_name (Any.any c)] in
    s.world

pub def world_set_commands (world : World) (c : PhysicsCommands) : World :=
    match commands_holder world {
        Option.some e => insert_component world e commands_name (Any.any c),
        Option.none => spawn_holder world c
    }

/// Queue one command (O(commands); the buffer is a handful of entries).
pub def enqueue (world : World) (c : PhysicsCommand) : World :=
    let prev : PhysicsCommands := world_commands world in
    let pending : List PhysicsCommand := prev.commands in
    world_set_commands world { commands := List.append pending [c] : PhysicsCommands }

/// A force applied for one fixed step.
pub def apply_force (world : World) (e : Entity) (f : Vec3) : World :=
    enqueue world (PhysicsCommand.force_cmd e f)

/// A force applied at a world point (adds torque `r x F`).
pub def apply_force_at (world : World) (e : Entity) (f : Vec3) (p : Vec3) : World :=
    enqueue world (PhysicsCommand.force_at_cmd e f p)

/// An instantaneous change of momentum.
pub def apply_impulse (world : World) (e : Entity) (j : Vec3) : World :=
    enqueue world (PhysicsCommand.impulse_cmd e j)

/// An impulse applied at a world point (adds angular impulse `r x J`).
pub def apply_impulse_at (world : World) (e : Entity) (j : Vec3) (p : Vec3) : World :=
    enqueue world (PhysicsCommand.impulse_at_cmd e j p)

/// A torque applied for one fixed step.
pub def apply_torque (world : World) (e : Entity) (t : Vec3) : World :=
    enqueue world (PhysicsCommand.torque_cmd e t)

/// Consume every queued command and clear the buffer, returning the cleared
/// world and the commands to apply. The step takes this once, so a queued
/// command can never be applied twice.
pub def take_commands (world : World) : Pair World (List PhysicsCommand) :=
    let c : PhysicsCommands := world_commands world in
    let pending : List PhysicsCommand := c.commands in
    let cleared : World := world_set_commands world empty_commands in
    Pair.pair cleared pending
