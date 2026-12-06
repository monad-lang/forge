// Mo Venture: hazard bars, crumbling platforms, tutorial signs, sounds.

use forge_core::ecs {World, Entity, get_component_named}
use forge_core::query {query_entities}
use forge_math {Vec3, vec3}
use forge_app {App, app_initial_world, app_frame_dt, frame_world, hud_get}
use forge_collide {collider_name}
use lib::{
    Level, level_new, level_obstacles, plat, way, act_walk, kind_grass, kind_crumble, hazard, sign,
    mo_venture_on, find_mo, place_mo, mo_position, world_game_opt, game_falls, crumble_name, sign_near,
    Loaded, load, loaded_looks, level_world
}

def dt : F64 := 1.0 / 60.0

#[terminating]
def play (a : App) (w : World) (n : I64) : World :=
    if n <= 0 then w else play a (frame_world (app_frame_dt a w dt)) (n - 1)

/// A flat island; `lv_with` adds the piece under test.
def island (k : I64) : Level :=
    level_new "Test" [plat 0.0 (0.0 - 0.5) 0.0 4.0 0.5 4.0 k] [] [] (vec3 0.0 0.0 (0.0 - 3.0)) (vec3 0.0 0.0 1.5) (0.0 - 8.0)
        [way 0.0 0.0 (0.0 - 3.0) act_walk]

def falls_of (w : World) : I64 :=
    match world_game_opt w { Option.some g => game_falls g, Option.none => 0 - 1 }

/// Touching a hazard bar counts a fall and puts Mo back at the respawn
/// point (the start, before any checkpoint).
#[test]
def test_a_hazard_sends_mo_back : Bool :=
    let lv : Level := level_obstacles (island kind_grass) [hazard 0.0 0.7 (0.0 - 1.5) 0.4 0.9 0.4 0.0 0.7 (0.0 - 1.5)] [] in
    let a : App := mo_venture_on lv in
    let w : World := app_initial_world a in
    match find_mo w {
        Option.none => false,
        Option.some e =>
            let w1 : World := place_mo w e (vec3 0.0 0.72 (0.0 - 1.5)) (vec3 0.0 0.0 1.0) in
            let w2 : World := play a w1 1 in
            let p : Vec3 := (match find_mo w2 { Option.some m => mo_position w2 m, Option.none => vec3 0.0 0.0 0.0 }) in
            falls_of w2 == 1 && p.z > 1.0
    }

def crumble_has_collider (w : World) : Bool :=
    match List.first (query_entities w [crumble_name] []) {
        Option.some e =>
            match get_component_named w e collider_name { Option.some _ => true, Option.none => false },
        Option.none => false
    }

/// A crumble island with no kill height, so a fall cannot replay the level
/// and the platform's own return can be observed.
def crumble_island : Level :=
    level_new "Crumble" [plat 0.0 (0.0 - 0.5) 0.0 4.0 0.5 4.0 kind_crumble] [] []
        (vec3 0.0 0.0 (0.0 - 3.0)) (vec3 0.0 0.0 1.5) (0.0 - 1000.0)
        [way 0.0 0.0 (0.0 - 3.0) act_walk]

/// Standing on crumbling ground drops it after `crumble_after` (0.75 s)
/// and brings it back after `crumble_back` (3 s).
#[test]
def test_crumbling_ground_falls_and_returns : Bool :=
    let a : App := mo_venture_on crumble_island in
    let w0 : World := play a (app_initial_world a) 20 in
    let before : Bool := crumble_has_collider w0 in
    let w1 : World := play a w0 40 in
    let gone : Bool := Bool.not (crumble_has_collider w1) in
    let w2 : World := play a w1 200 in
    before && gone && crumble_has_collider w2

/// A sign's card opens within `sign_reach` of it, not beyond.
#[test]
def test_sign_reach : Bool :=
    let l : Loaded := load in
    let lv : Level := level_obstacles (island kind_grass) [] [sign 2.0 0.0 0.0 "T" "B"] in
    let w : World := level_world (loaded_looks l) lv in
    let near : Bool := (match sign_near w (vec3 1.0 0.0 0.0) { Option.some _ => true, Option.none => false }) in
    let far : Bool := (match sign_near w (vec3 (0.0 - 3.0) 0.0 0.0) { Option.some _ => true, Option.none => false }) in
    near && Bool.not far
