// forge-gravity: the planet and uniform fields, their sum, the resource, and
// the escape claim the game's cannon relies on.

use lib::{
    GravitySource, GravitySources, gravity_planet, gravity_uniform, default_uniform,
    gravity_source_accel, gravity_sources_accel, gravity_at_sources, sources_of, sources_len,
    world_sources, world_set_sources, world_clear_sources, gravity_at, gravity_up_at, gravity_provider,
    sources_same,
    escape_speed, escapes
}
use forge_core::ecs {World, empty_world}
use forge_math {Vec3, vec3, v3_zero, v3_add, v3_scale, v3_distance, v3_length, v3_up, f64_abs}

def near (a : F64) (b : F64) : Bool := f64_abs (a - b) < 0.000001

def planet : GravitySource := gravity_planet v3_zero 10.0 10.0 200.0

#[test]
def test_planet_has_surface_gravity_at_its_radius : Bool :=
    let a : Vec3 := gravity_source_accel planet (vec3 0.0 10.0 0.0) in
    near a.x 0.0 && near a.y (0.0 - 10.0) && near a.z 0.0

#[test]
def test_planet_falls_off_as_inverse_square : Bool :=
    let a : Vec3 := gravity_source_accel planet (vec3 0.0 20.0 0.0) in
    near a.y (0.0 - 2.5)

#[test]
def test_planet_field_is_zero_outside_field_radius : Bool :=
    let a : Vec3 := gravity_source_accel planet (vec3 0.0 201.0 0.0) in
    near (v3_length a) 0.0

#[test]
def test_uniform_field_is_constant : Bool :=
    let s : GravitySource := gravity_uniform (vec3 0.0 (0.0 - 25.0) 0.0) in
    let a : Vec3 := gravity_source_accel s (vec3 3.0 4.0 5.0) in
    let b : Vec3 := gravity_source_accel s (vec3 (0.0 - 9.0) 0.0 80.0) in
    near a.x 0.0 && near a.y (0.0 - 25.0) && near a.z 0.0
        && near b.y (0.0 - 25.0)

#[test]
def test_two_planets_cancel_at_the_midpoint : Bool :=
    let left : GravitySource := gravity_planet (vec3 (0.0 - 5.0) 0.0 0.0) 1.0 10.0 100.0 in
    let right : GravitySource := gravity_planet (vec3 5.0 0.0 0.0) 1.0 10.0 100.0 in
    let a : Vec3 := gravity_sources_accel [left, right] v3_zero in
    near (v3_length a) 0.0

#[test]
def test_gravity_at_returns_direction_and_magnitude : Bool :=
    match gravity_at_sources [planet] (vec3 0.0 20.0 0.0) {
        Pair.pair dir0 m =>
            let dir : Vec3 := dir0 in
            near m 2.5 && near dir.x 0.0 && near dir.y (0.0 - 1.0) && near dir.z 0.0
    }

#[test]
def test_sources_round_trip_through_the_world : Bool :=
    let w : World := world_set_sources empty_world (sources_of [planet]) in
    sources_len (world_sources w) == 1 && sources_len (world_sources (world_clear_sources w)) == 0

#[test]
def test_gravity_at_reads_the_world_sources : Bool :=
    let w : World := world_set_sources empty_world (sources_of [default_uniform 25.0]) in
    match gravity_at w (vec3 0.0 0.0 0.0) {
        Pair.pair dir0 m =>
            let dir : Vec3 := dir0 in
            near m 25.0 && near dir.y (0.0 - 1.0)
    }

#[test]
def test_gravity_provider_samples_the_sources : Bool :=
    let f : Vec3 -> Vec3 := gravity_provider (sources_of [planet]) in
    let a : Vec3 := f (vec3 0.0 20.0 0.0) in
    near a.x 0.0 && near a.y (0.0 - 2.5) && near a.z 0.0

#[test]
def test_zero_field_up_is_plus_y : Bool :=
    let up : Vec3 := gravity_up_at empty_world v3_zero in
    near up.x 0.0 && near up.y 1.0 && near up.z 0.0

#[test]
def test_escape_speed_is_sqrt_two_g_r : Bool :=
    near (escape_speed 10.0 10.0) 14.142135623730951

#[test]
def test_escapes_compares_against_the_escape_speed : Bool :=
    escapes (escape_speed 10.0 10.0) 10.0 10.0
        && Bool.not (escapes (0.9 * escape_speed 10.0 10.0) 10.0 10.0)

// ── The physical claim: a radial launch ─────────────────────────────

def field : List GravitySource := [planet]

def dt : F64 := 0.01

#[terminating]
def fly (n : I64) (p : Vec3) (v : Vec3) : Vec3 :=
    if n <= 0 then p
    else
        let a : Vec3 := gravity_sources_accel field p in
        let v1 : Vec3 := v3_add v (v3_scale a dt) in
        fly (n - 1) (v3_add p (v3_scale v1 dt)) v1

def launch_radius (speed : F64) : F64 :=
    v3_distance (fly 5000 (vec3 0.0 10.0 0.0) (vec3 0.0 speed 0.0)) v3_zero

#[test]
def test_a_launch_above_escape_speed_leaves_the_field : Bool :=
    launch_radius (1.1 * escape_speed 10.0 10.0) > 200.0

#[test]
def test_a_launch_below_escape_speed_falls_back : Bool :=
    launch_radius (0.9 * escape_speed 10.0 10.0) < 200.0

// ── The world resource: replace it, as a level change does ──────────

#[test]
def test_set_sources_on_a_fresh_world : Bool :=
    let w : World := world_set_sources empty_world (sources_of [planet]) in
    sources_len (world_sources w) == 1

#[test]
def test_clear_then_set_sources_on_a_fresh_world : Bool :=
    let w0 : World := world_set_sources empty_world (sources_of [default_uniform 25.0]) in
    let w1 : World := world_clear_sources w0 in
    let w2 : World := world_set_sources w1 (sources_of [planet]) in
    sources_len (world_sources w2) == 1

#[test]
def test_set_sources_twice_replaces_it : Bool :=
    let w0 : World := world_set_sources empty_world (sources_of [default_uniform 25.0]) in
    let w1 : World := world_set_sources w0 (sources_of [planet]) in
    let ss : GravitySources := world_sources w1 in
    sources_len ss == 1

// ── Same-field comparison (the game skips a re-install when equal) ──

#[test]
def test_sources_same_compares_field_data : Bool :=
    let x : GravitySource := planet in
    let y : GravitySource := default_uniform 25.0 in
    sources_same (sources_of [x, y]) (sources_of [x, y])
        && Bool.not (sources_same (sources_of [x, y]) (sources_of [y]))

#[test]
def test_sources_same_sees_a_changed_planet : Bool :=
    Bool.not
        (sources_same (sources_of [planet])
            (sources_of [gravity_planet v3_zero 10.0 11.0 200.0]))
