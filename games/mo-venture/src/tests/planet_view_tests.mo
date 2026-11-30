// Mo Venture: the camera and lighting frame a small planetoid. These are the
// regressions for the see-through Orbit view, the world-up sky/ambient, and
// the oversized planet framing.

use lib::{
    Planet, mo_venture_levels, skyway, lunar, orbit, level_camera, level_planets,
    level_start, level_up_at, planet_centre, planet_radius, sun_for, select_level,
    find_mo, mo_position, sample_gravity, gravity_step
}
use forge_gravity {world_clear_sources}
use forge_app {
    App, Orbit, app_frame_dt, frame_world, app_initial_world, world_set_input, world_orbit_opt,
    orbit_up, orbit_eye, orbit_fovy, orbit_new_up, orbit_max_pitch,
    input_apply, input_empty, input_key_down
}
use forge_core::ecs {World}
use forge_render {light_env, env_up}
use forge_math {Vec3, vec3, v3_dot, v3_add, v3_scale, v3_distance, f64_sin}

def planet_dt : F64 := 1.0 / 60.0

#[terminating]
def planet_frames (a : App) (w : World) (n : I64) : World :=
    if n <= 0 then w else planet_frames a (frame_world (app_frame_dt a w planet_dt)) (n - 1)

#[terminating]
def outside_all (o : Orbit) (ps : List Planet) : Bool :=
    match ps {
        List.empty => true,
        List.cons p rest =>
            v3_distance (orbit_eye o) (planet_centre p) > planet_radius p + 1.0
                && outside_all o rest
    }

#[terminating]
def framed_all (o : Orbit) (ps : List Planet) : Bool :=
    match ps {
        List.empty => true,
        List.cons p rest =>
            let d : F64 := v3_distance (orbit_eye o) (planet_centre p) in
            d > planet_radius p + 1.0
                && planet_radius p / d < f64_sin (orbit_fovy o * 0.425)
                && framed_all o rest
    }

/// Switching from a flat level to Orbit must replace the inherited `+y`
/// orbit with the planetoid's local up, and keep the eye outside the world.
#[test]
def test_switching_to_a_planetoid_resets_the_camera : Bool :=
    let a : App := mo_venture_levels [skyway, orbit] in
    let w0 : World := planet_frames a (app_initial_world a) 2 in
    let w1 : World :=
        planet_frames a
            (world_set_input w0 (input_apply input_empty (input_key_down "Digit2"))) 1 in
    match world_orbit_opt w1 {
        Option.none => false,
        Option.some o0 =>
            let o : Orbit := o0 in
            let up : Vec3 := orbit_up o in
            let want : Vec3 := level_up_at orbit (level_start orbit) in
            v3_dot up want > 0.999 && outside_all o (level_planets orbit)
    }

/// The planetoid camera is outside every planet and the planet fits within
/// 85% of the vertical field of view.
#[test]
def test_the_planetoid_camera_frames_every_planet : Bool :=
    framed_all (level_camera lunar) (level_planets lunar)
        && framed_all (level_camera orbit) (level_planets orbit)

#[test]
def test_the_planetoid_camera_uses_the_local_up : Bool :=
    let lunar_up : Vec3 := orbit_up (level_camera lunar) in
    let lunar_want : Vec3 := level_up_at lunar (level_start lunar) in
    let orbit_up0 : Vec3 := orbit_up (level_camera orbit) in
    let orbit_want : Vec3 := level_up_at orbit (level_start orbit) in
    v3_dot lunar_up lunar_want > 0.999 && v3_dot orbit_up0 orbit_want > 0.999

#[test]
def test_the_planetoid_light_uses_the_local_up : Bool :=
    let lunar_up : Vec3 := env_up (light_env (sun_for lunar)) in
    let lunar_want : Vec3 := level_up_at lunar (level_start lunar) in
    let orbit_up0 : Vec3 := env_up (light_env (sun_for orbit)) in
    let orbit_want : Vec3 := level_up_at orbit (level_start orbit) in
    let flat_up : Vec3 := env_up (light_env (sun_for skyway)) in
    v3_dot lunar_up lunar_want > 0.999
        && v3_dot orbit_up0 orbit_want > 0.999
        && v3_dot flat_up (vec3 0.0 1.0 0.0) > 0.999

/// At maximum zoom/pitch the eye must not enter the small planet (documents
/// the 28-unit separation).
#[test]
def test_the_max_zoom_camera_stays_outside_the_small_planet : Bool :=
    match List.get 1 (level_planets orbit) {
        Option.none => false,
        Option.some p0 =>
            let small : Planet := p0 in
            let start : Vec3 := level_start orbit in
            let up : Vec3 := level_up_at orbit start in
            let target : Vec3 := v3_add start (v3_scale up 1.0) in
            let o := orbit_new_up target up 0.0 orbit_max_pitch 18.0 0.9 in
            v3_distance (orbit_eye o) (planet_centre small) > planet_radius small + 0.5
    }

/// Starting a planetoid from the start screen (the campaign level is selected
/// before the first frame) must install that level's gravity field; otherwise
/// the player is pulled along world `-y` and falls off the sphere.
#[test]
def test_starting_a_planetoid_installs_its_gravity : Bool :=
    let a : App := mo_venture_levels [skyway, lunar] in
    let w0 : World := app_initial_world a in
    let w1 : World := planet_frames a (select_level w0 1) 3 in
    match find_mo w1 {
        Option.none => false,
        Option.some e =>
            let p : Vec3 := mo_position w1 e in
            let want : Vec3 := level_up_at lunar (level_start lunar) in
            match sample_gravity w1 p {
                Pair.pair dir m =>
                    m > 10.0 && v3_dot (v3_scale dir (0.0 - 1.0)) want > 0.9
            }
    }

/// The cached field can be missing; the level data is the truth, so the
/// gravity system re-installs it before physics or the player samples it.
#[test]
def test_gravity_step_restores_a_lost_field : Bool :=
    let a : App := mo_venture_levels [skyway, lunar] in
    let w0 : World := select_level (app_initial_world a) 1 in
    let w1 : World := world_clear_sources w0 in
    let w2 : World := gravity_step w1 in
    match find_mo w2 {
        Option.none => false,
        Option.some e =>
            let p : Vec3 := mo_position w2 e in
            let want : Vec3 := level_up_at lunar (level_start lunar) in
            match sample_gravity w2 p {
                Pair.pair dir m =>
                    m > 10.0 && v3_dot (v3_scale dir (0.0 - 1.0)) want > 0.9
            }
    }
