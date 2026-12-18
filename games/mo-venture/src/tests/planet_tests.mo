// Mo Venture: Mo on the small spherical worlds and through the cannon. The
// tests derive the planet radii, starts and cannon from the level data, so a
// scale change cannot silently break them.

use lib::{
    tune, MoState, mo_rest_up_for, mo_launch, mo_step_field, step_state, step_pos,
    mo_grounded, intent3, intent_none, mo_stand, hero_xiaozhu,
    Level, Planet, lunar, orbit, level_start, level_goal, level_up_at, level_planets,
    level_cannons, level_gravity_sources, planet_centre, planet_radius,
    planet_surface_g, planet_field_radius, cannon_at, cannon_dir, cannon_speed
}
use init::shared {Shared}
use forge_core::ecs {entity_new}
use forge_collide {
    Scene, Entry, scene_of, entry_new, collider, shape_sphere, pose_at
}
use forge_gravity {GravitySource, gravity_planet, gravity_at_sources, gravity_sources_accel}
use forge_math {
    Vec3, vec3, v3_zero, v3_add, v3_sub, v3_scale, v3_normalize, v3_cross, v3_length,
    v3_distance, f64_min, f64_max, f64_pi
}

def planet_dt : F64 := 1.0 / 60.0

// ── Level-derived scenes and sources ────────────────────────────────

#[terminating]
def planet_entries (ps : List Planet) (i : I64) : List Entry :=
    match ps {
        List.empty => List.empty,
        List.cons p rest =>
            List.cons
                (entry_new (entity_new (I64.to_u64 i) 0u64)
                    (collider (shape_sphere (planet_radius p)))
                    (pose_at (planet_centre p)))
                (planet_entries rest (i + 1))
    }

def scene_of_level (lv : Level) : Scene := scene_of (planet_entries (level_planets lv) 1)

def sources_of_level (lv : Level) : List GravitySource := level_gravity_sources lv

def lunar_scene : Scene := scene_of_level lunar

def orbit_scene : Scene := scene_of_level orbit

def lunar_sources : List GravitySource := sources_of_level lunar

def orbit_sources : List GravitySource := sources_of_level orbit

#[terminating]
def nearest_planet (ps : List Planet) (p : Vec3) (best : Option Planet) : Option Planet :=
    match ps {
        List.empty => best,
        List.cons q0 rest =>
            let q : Planet := q0 in
            match best {
                Option.none => nearest_planet rest p (Option.some q),
                Option.some b0 =>
                    let b : Planet := b0 in
                    let db : F64 := v3_distance (planet_centre b) p in
                    let dq : F64 := v3_distance (planet_centre q) p in
                    if dq < db then nearest_planet rest p (Option.some q) else nearest_planet rest p (Option.some b)
            }
    }

// ── Walking a planet ────────────────────────────────────────────────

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
def walk_go (n : I64) (w : PlanetWalk) : PlanetWalk :=
    if n <= 0 then w
    else
        let up : Vec3 := v3_normalize w.p in
        let d : Vec3 := v3_normalize (v3_cross up (vec3 1.0 0.0 0.0)) in
        let st := mo_step_field tune lunar_scene Option.none w.s w.p
            (intent3 d false false false false) (gravity_at_sources lunar_sources w.p)
            planet_dt in
        let s1 : MoState := step_state st in
        let p1 : Vec3 := step_pos st in
        let r : F64 := v3_length p1 in
        walk_go (n - 1)
            { s := s1, p := p1, ok := w.ok && mo_grounded s1,
              lo := f64_min w.lo r, hi := f64_max w.hi r : PlanetWalk }

#[test]
def test_mo_walks_a_lap_around_lunar : Bool :=
    match (List.first (level_planets lunar)) {
        Option.none => false,
        Option.some p0 =>
            let p : Planet := p0 in
            let start : Vec3 := level_start lunar in
            let up : Vec3 := level_up_at lunar start in
            let stand : Vec3 := v3_add start (v3_scale up (mo_stand + 0.01)) in
            let radius : F64 := planet_radius p in
            let w : PlanetWalk :=
                walk_go 700
                    { s := mo_rest_up_for hero_xiaozhu up, p := stand, ok := true,
                      lo := radius + mo_stand, hi := radius + mo_stand : PlanetWalk } in
            w.ok
                && w.lo > radius + mo_stand - 0.1
                && w.hi < radius + mo_stand + 0.1
                && w.hi - w.lo < 0.1
    }

// ── The cannon ──────────────────────────────────────────────────────

struct PlanetFlight {
    s : MoState,
    p : Vec3,
    landed : Bool
}

instance Copy PlanetFlight {
    def copy (f : PlanetFlight) : Pair PlanetFlight PlanetFlight := Pair.pair f f
}

#[terminating]
def flight_go (n : I64) (target : Planet) (f : PlanetFlight) : PlanetFlight :=
    if n <= 0 || f.landed then f
    else
        let st := mo_step_field tune orbit_scene Option.none f.s f.p intent_none
            (gravity_at_sources orbit_sources f.p) planet_dt in
        let s1 : MoState := step_state st in
        let p1 : Vec3 := step_pos st in
        let near : Bool :=
            v3_distance p1 (planet_centre target) < planet_radius target + mo_stand + 0.2 in
        flight_go (n - 1) target
            { s := s1, p := p1, landed := mo_grounded s1 && near : PlanetFlight }

#[test]
def test_the_cannon_launches_mo_to_the_small_planet : Bool :=
    match (List.first (level_cannons orbit)) {
        Option.none => false,
        Option.some c0 =>
            let c := c0 in
            let start : Vec3 := cannon_at c in
            let up : Vec3 := level_up_at orbit start in
            let stand : Vec3 := v3_add start (v3_scale up (mo_stand + 0.01)) in
            let s0 : MoState :=
                mo_launch (mo_rest_up_for hero_xiaozhu up)
                    (v3_scale (cannon_dir c) (cannon_speed c)) in
            match (nearest_planet (level_planets orbit) (level_goal orbit) Option.none) {
                Option.none => false,
                Option.some target =>
                    let f : PlanetFlight :=
                        flight_go 900 target
                            { s := s0, p := stand, landed := false : PlanetFlight } in
                    f.landed
            }
    }

// ── Scale invariants ────────────────────────────────────────────────

/// A lap of the big worlds takes 10-18 s (the small moons are quicker).
#[terminating]
def laps_walkable (ps : List Planet) : Bool :=
    match ps {
        List.empty => true,
        List.cons p rest =>
            let lap : F64 := (2.0 * f64_pi * planet_radius p) / tune.run_speed in
            let floor : F64 := if planet_radius p >= 10.0 then 10.0 else 0.0 in
            lap < 18.0 && lap > floor && laps_walkable rest
    }

#[test]
def test_the_planetoid_laps_are_walkable : Bool :=
    laps_walkable (level_planets lunar) && laps_walkable (level_planets orbit)

#[terminating]
def fields_surround (ps : List Planet) : Bool :=
    match ps {
        List.empty => true,
        List.cons p rest =>
            let s : Vec3 := v3_add (planet_centre p) (v3_scale (vec3 0.0 1.0 0.0) (planet_radius p)) in
            let a : Vec3 := gravity_sources_accel [gravity_planet_of p] s in
            v3_length a > 0.000001 && fields_surround rest
    }

def gravity_planet_of (p : Planet) : GravitySource :=
    gravity_planet (planet_centre p) (planet_radius p) (planet_surface_g p) (planet_field_radius p)

#[test]
def test_every_planet_field_reaches_its_surface : Bool :=
    fields_surround (level_planets lunar) && fields_surround (level_planets orbit)

/// The platform route across the Orbit gap always has gravity: every sample
/// between the big and small planet's surfaces is pulled somewhere.
#[test]
def test_the_orbit_bridge_always_has_gravity : Bool :=
    match (level_planets orbit) {
        List.empty => false,
        List.cons a rest =>
            match rest {
                List.empty => false,
                List.cons b _ =>
                    let dir : Vec3 := v3_normalize (v3_sub (planet_centre b) (planet_centre a)) in
                    let from : Vec3 := v3_add (planet_centre a) (v3_scale dir (planet_radius a)) in
                    let to : Vec3 := v3_add (planet_centre b) (v3_scale dir (0.0 - planet_radius b)) in
                    let gap : Vec3 := v3_sub to from in
                    let srcs : List GravitySource := level_gravity_sources orbit in
                    let ts : List F64 := [0.18, 0.34, 0.5, 0.66, 0.82] in
                    sample_ok (Shared.of srcs) from gap ts
            }
    }

#[terminating]
def sample_ok (srcs : Shared (List GravitySource)) (from : Vec3) (gap : Vec3) (ts : List F64) : Bool :=
    match ts {
        List.empty => true,
        List.cons t rest =>
            let p : Vec3 := v3_add from (v3_scale gap t) in
            v3_length (Shared.read srcs (fn (ss : List GravitySource) => gravity_sources_accel ss p)) > 0.5
                && sample_ok srcs from gap rest
    }
