// Mo Venture: Mo on a spherical world and through the cannon. These are the
// V8 acceptance tests: walk a full lap at constant height, and launch from
// the big Orbit planet onto the small one.

use lib::{
    tune, MoState, mo_rest_up_for, mo_launch, mo_step_field, step_state, step_pos,
    mo_grounded, mo_up, intent3, intent_none
}
use lib::hero {hero_xiaozhu}
use forge_core::ecs {entity_new}
use forge_collide {
    Scene, Entry, scene_of, entry_new, collider, shape_sphere, pose_at,
    slide_position
}
use forge_gravity {GravitySource, gravity_planet, gravity_at_sources}
use forge_math {Vec3, vec3, v3_zero, v3_normalize, v3_cross, v3_scale, v3_length, v3_distance, f64_min, f64_max}

def planet_dt : F64 := 1.0 / 60.0

def sphere_entry (i : I64) (r : F64) (c : Vec3) : Entry :=
    entry_new (entity_new (I64.to_u64 i) 0u64) (collider (shape_sphere r)) (pose_at c)

// ── Walking a planet ────────────────────────────────────────────────

def lunar_sources : List GravitySource := [gravity_planet v3_zero 8.0 26.0 40.0]

def lunar_scene : Scene := scene_of [sphere_entry 1 8.0 v3_zero]

struct PlanetWalk {
    s : MoState,
    p : Vec3,
    ok : Bool,
    lo : F64,
    hi : F64
}

instance Copy PlanetWalk {
    def copy (w : PlanetWalk) : Pair PlanetWalk PlanetWalk := Pair.pair w w
}

#[terminating]
def planet_walk_go (n : I64) (w : PlanetWalk) : PlanetWalk :=
    if n <= 0 then w
    else
        let up : Vec3 := v3_normalize w.p in
        let d : Vec3 := v3_normalize (v3_cross up (vec3 1.0 0.0 0.0)) in
        let st := mo_step_field tune lunar_scene Option.none w.s w.p
            (intent3 d false false false false) (gravity_at_sources lunar_sources w.p) planet_dt in
        let s1 : MoState := step_state st in
        let p1 : Vec3 := step_pos st in
        let r : F64 := v3_length p1 in
        planet_walk_go (n - 1)
            { s := s1, p := p1, ok := w.ok && mo_grounded s1,
              lo := f64_min w.lo r, hi := f64_max w.hi r : PlanetWalk }

#[test]
def test_mo_walks_a_full_lap_around_a_planet : Bool :=
    let start : Vec3 := vec3 0.0 8.7 0.0 in
    let w : PlanetWalk :=
        planet_walk_go 520 { s := mo_rest_up_for hero_xiaozhu (vec3 0.0 1.0 0.0),
                      p := start, ok := true, lo := 8.7, hi := 8.7 : PlanetWalk } in
    w.ok && w.lo > 8.6 && w.hi < 8.8 && w.hi - w.lo < 0.1

// ── The cannon ──────────────────────────────────────────────────────

def orbit_sources : List GravitySource :=
    [gravity_planet v3_zero 10.0 26.0 28.0,
     gravity_planet (vec3 0.0 0.0 (0.0 - 34.0)) 6.0 18.0 18.0]

def orbit_scene : Scene :=
    scene_of [sphere_entry 1 10.0 v3_zero,
              sphere_entry 2 6.0 (vec3 0.0 0.0 (0.0 - 34.0))]

struct PlanetFlight {
    s : MoState,
    p : Vec3,
    landed : Bool
}

instance Copy PlanetFlight {
    def copy (f : PlanetFlight) : Pair PlanetFlight PlanetFlight := Pair.pair f f
}

#[terminating]
def flight_go (n : I64) (f : PlanetFlight) : PlanetFlight :=
    if n <= 0 || f.landed then f
    else
        let st := mo_step_field tune orbit_scene Option.none f.s f.p intent_none
            (gravity_at_sources orbit_sources f.p) planet_dt in
        let s1 : MoState := step_state st in
        let p1 : Vec3 := step_pos st in
        let near_small : Bool := v3_distance p1 (vec3 0.0 0.0 (0.0 - 34.0)) < 6.9 in
        flight_go (n - 1) { s := s1, p := p1, landed := mo_grounded s1 && near_small : PlanetFlight }

#[test]
def test_the_cannon_launches_mo_to_the_small_planet : Bool :=
    let s0 : MoState :=
        mo_launch (mo_rest_up_for hero_xiaozhu (vec3 0.0 0.0 (0.0 - 1.0)))
            (vec3 0.0 0.0 (0.0 - 34.0)) in
    let f : PlanetFlight :=
        flight_go 600 { s := s0, p := vec3 0.0 0.0 (0.0 - 10.7), landed := false : PlanetFlight } in
    f.landed
