// despawn / insert_component / remove_component over the public surface.

use lib::ecs {
    Entity, World, Spawned, spawn, empty_world,
    despawn, insert_component, remove_component,
    world_archetype_count, world_free_ids, components_of,
    entity_row, entity_exists, has_component_named
}

def has_pos : Spawned :=
    spawn empty_world [Pair.pair "pos" (Any.any 1u64)]

#[test]
def test_despawn_frees_id_with_bumped_generation : Bool :=
    let spawned : Spawned := has_pos in
    let world : World := despawn spawned.world spawned.entity in
    match List.first (world_free_ids world) {
        Option.some slot => U64.beq slot.generation (U64.add spawned.entity.generation 1u64),
        Option.none => false
    }

#[test]
def test_insert_component_migrates_to_new_archetype : Bool :=
    let spawned : Spawned := has_pos in
    let world : World := insert_component spawned.world spawned.entity "vel" (Any.any 2u64) in
    I64.beq (world_archetype_count world) 2

#[test]
def test_insert_component_keeps_old_archetype_for_a_second_entity : Bool :=
    let spawned : Spawned := has_pos in
    let two : Spawned := spawn spawned.world [Pair.pair "pos" (Any.any 3u64)] in
    let world : World := insert_component two.world spawned.entity "vel" (Any.any 2u64) in
    I64.beq (world_archetype_count world) 2

#[test]
def test_remove_component_shrinks_the_row : Bool :=
    let spawned : Spawned := has_pos in
    let with_vel : World := insert_component spawned.world spawned.entity "vel" (Any.any 2u64) in
    let world : World := remove_component with_vel spawned.entity "vel" in
    I64.beq (List.length (components_of world spawned.entity)) 1

#[test]
def test_despawn_removes_the_entity : Bool :=
    let spawned : Spawned := has_pos in
    let world : World := despawn spawned.world spawned.entity in
    I64.beq (List.length (components_of world spawned.entity)) 0

// ── In-place writes and generations ─────────────────────────────────

def row_or (w : World) (e : Entity) : I64 :=
    match entity_row w e {
        Option.some r => r,
        Option.none => 0 - 1
    }

/// Overwriting a component an entity already has keeps it in its row: the
/// write no longer swap-removes and re-appends (which reordered the rows).
#[test]
def test_overwrite_keeps_the_row : Bool :=
    let a : Spawned := has_pos in
    let b : Spawned := spawn a.world [Pair.pair "pos" (Any.any 3u64)] in
    let w : World := insert_component b.world a.entity "pos" (Any.any 9u64) in
    row_or w a.entity == 0 && row_or w b.entity == 1 && I64.beq (world_archetype_count w) 1

/// A reused id carries the bumped generation, and the generation survives a
/// write that moves the entity to a new archetype.
#[test]
def test_generation_survives_a_migration : Bool :=
    let a : Spawned := has_pos in
    let gone : World := despawn a.world a.entity in
    let b : Spawned := spawn gone [Pair.pair "pos" (Any.any 4u64)] in
    let w : World := insert_component b.world b.entity "vel" (Any.any 1u64) in
    U64.beq b.entity.generation 1u64 && has_component_named w b.entity "vel"

/// A stale handle (the old generation of a reused id) cannot despawn the
/// entity that now holds the id.
#[test]
def test_stale_handle_cannot_despawn : Bool :=
    let a : Spawned := has_pos in
    let gone : World := despawn a.world a.entity in
    let b : Spawned := spawn gone [Pair.pair "pos" (Any.any 4u64)] in
    let w : World := despawn b.world a.entity in
    entity_exists w b.entity
