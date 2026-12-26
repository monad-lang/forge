// Mo Venture: patrolling enemies.
//
// An enemy walks a tangent line on its local surface, reverses at the ends of
// its patrol, and chases the player when close and on a compatible up. It is
// a kinematic capsule (the same oriented controller as Mo); its collider is a
// trigger on `layer_enemy`, so it never blocks a move. The rules decide what
// touching one does (slam/spin/stomp defeats it, otherwise Mo respawns).

use std::derive {}
use init::copy {Copy}
use forge_core::ecs {World, Entity, get_component_named, insert_component}
use forge_core::query {query_entities}
use forge_math {
    Vec3, vec3, v3_add, v3_sub, v3_scale, v3_dot, v3_length,
    v3_up, f64_abs
}
use forge_scene {transform_name}
use forge_schedule {world_time, time_delta}
use forge_collide {
    Scene, Shape, shape_capsule, move_and_slide_up, MoveConfig, move_config,
    Slide, slide_position
}
use forge_gravity {gravity_up_at}
use lib::level {EnemySpec, enemy_at, enemy_axis, enemy_range, enemy_speed, enemy_chase, enemy_kind}
use lib::tune {Tune, tune}
use lib::mo {
    MoState, entity_mo, mo_up, find_mo, mo_position, up_toward, place_mo_up, layer_world
}

/// An enemy's live state. `home` and `axis` are level data; `dir` is +1/-1
/// along the axis; `up` is the smoothed local up. `Copy`.
#[derive Copy Clone]
pub struct Enemy {
    home : Vec3,
    axis : Vec3,
    range : F64,
    speed : F64,
    chase : F64,
    kind : I64,
    dir : F64,
    up : Vec3,
    facing : Vec3
}

pub def enemy_name : String := "mo.enemy"

/// Enemies sit on their own layer; `mo_move_mask` does not include it.
pub def layer_enemy : I64 := 32

pub def enemy_shape : Shape := shape_capsule 0.35 0.35

pub def enemy_from_spec (spec : EnemySpec) (up : Vec3) : Enemy :=
    { home := enemy_at spec, axis := enemy_axis spec, range := enemy_range spec,
      speed := enemy_speed spec, chase := enemy_chase spec, kind := enemy_kind spec,
      dir := 1.0, up := up, facing := enemy_axis spec : Enemy }

pub def enemy_kind_of (e : Enemy) : I64 := e.kind

pub def enemy_facing (e : Enemy) : Vec3 := e.facing

pub def enemy_up (e : Enemy) : Vec3 := e.up

def as_enemy (v : Any) : Enemy :=
    match v { Any.any x => let e : Enemy := x in e }

pub def entity_enemy (world : World) (e : Entity) : Option Enemy :=
    match get_component_named world e enemy_name {
        Option.some v => Option.some (as_enemy v),
        Option.none => Option.none
    }

pub def set_enemy (world : World) (e : Entity) (en : Enemy) : World :=
    insert_component world e enemy_name (Any.any en)

/// `v` with the up component removed.
def tangent (up : Vec3) (v : Vec3) : Vec3 :=
    v3_sub v (v3_scale up (v3_dot v up))

def normalize_or (v : Vec3) (fallback : Vec3) : Vec3 :=
    let l : F64 := v3_length v in
    if l < 0.000001 then fallback else v3_scale v (1.0 / l)

/// Where the enemy wants to go this frame: toward the player when it is
/// close and on a compatible surface, else along its patrol axis.
def desired (world : World) (en : Enemy) (pos : Vec3) (up : Vec3) : Vec3 :=
    let axis0 : Vec3 := tangent up en.axis in
    let axis : Vec3 := normalize_or axis0 (tangent up (vec3 0.0 0.0 1.0)) in
    match find_mo world {
        Option.some mo0 =>
            let mo : Entity := mo0 in
            let mp : Vec3 := mo_position world mo in
            let d : Vec3 := tangent up (v3_sub mp pos) in
            let dl : F64 := v3_length d in
            let same_surface : Bool := v3_dot up (mo_up (entity_mo world mo)) > 0.7 in
            if same_surface && dl < en.chase && dl > 0.4
            then v3_scale d (1.0 / dl)
            else patrol en pos up axis,
        Option.none => patrol en pos up axis
    }

def patrol (en : Enemy) (pos : Vec3) (up : Vec3) (axis : Vec3) : Vec3 :=
    let along : F64 := v3_dot (tangent up (v3_sub pos en.home)) axis in
    if en.dir > 0.0 && along >= en.range then v3_scale axis (0.0 - 1.0)
    else if en.dir < 0.0 && along <= (0.0 - en.range) then axis
    else v3_scale axis en.dir

/// One enemy step. The caller supplies the scene the frame already built.
pub def enemy_step (t : Tune) (sc : Scene) (world : World) (e : Entity) : World :=
    let dt : F64 := time_delta (world_time world) in
    match entity_enemy world e {
        Option.none => world,
        Option.some en0 =>
            let en : Enemy := en0 in
            let pos : Vec3 := mo_position world e in
            let up : Vec3 := up_toward en.up (gravity_up_at world pos) t.turn_rate dt in
            let want : Vec3 := desired world en pos up in
            let motion : Vec3 := v3_add (v3_scale want (en.speed * dt)) (v3_scale up (0.0 - 0.05)) in
            let cfg : MoveConfig := move_config 0.01 0.2 0.3 0.7 layer_world in
            let sl : Slide := move_and_slide_up sc (Option.some e) enemy_shape cfg up pos motion true in
            let p : Vec3 := slide_position sl in
            let face : Vec3 := normalize_or (tangent up want) en.facing in
            let axis : Vec3 := normalize_or (tangent up en.axis) face in
            let dir : F64 := if v3_dot face axis >= 0.0 then 1.0 else 0.0 - 1.0 in
            let w1 : World := place_mo_up world e p face up in
            set_enemy w1 e
                { home := en.home, axis := en.axis, range := en.range, speed := en.speed,
                  chase := en.chase, kind := en.kind, dir := dir, up := up, facing := face : Enemy }
    }

#[terminating es]
def enemies_go (t : Tune) (sc : Scene) (world : World) (es : List Entity) : World :=
    match es {
        List.empty => world,
        List.cons e rest => enemies_go t sc (enemy_step t sc world e) rest
    }

pub def enemies_step (sc : Scene) (world : World) : World :=
    enemies_go tune sc world (query_entities world [enemy_name, transform_name] [])
