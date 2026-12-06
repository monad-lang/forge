// Mo Venture: the levels after the Skyway, as data, and the campaign order.
//
// Each level teaches one thing and the last one mixes them:
//
// - Cloud Steps: the mid-air jump. Ledges too tall and gaps too wide for
//   one jump, and one gap that needs the air jump AND the dash.
// - Drift Docks: moving platforms. A shuttle, an elevator and a sideways
//   ferry over the void; wait for one, ride it, step off.
// - Sun Spire: a climb that uses all of it: a double-jump ledge, an
//   elevator, a dash gap and a last double jump to the goal.
//
// Platform lists run in route order (the reachability tests walk them
// pairwise), and each route marks how its spot is reached.

use forge_math {Vec3, vec3, v3_add, v3_sub, v3_scale, v3_normalize, v3_neg, v3_length, v3_dot}
use lib::level {
    Level, level_new, level_puzzles, Plat, plat, mover, plat_oriented, level_with_plats, level_up_at, Way, way, n,
    LevelSky, level_sky_new, level_with_sky, sky_space, Hazard, hazard, Sign, sign, level_obstacles, kind_crumble, act_wait_hazard,
    kind_grass, kind_stone, kind_wood, kind_gold, kind_climb,
    switch_at, gate_box, box_spec, BoxSpec,
    act_walk, act_jump, act_dash, act_double, act_double_dash, act_wait, act_ride,
    act_ability, act_slam, act_spin, act_climb, act_as_kitty, act_as_piggy, skyway,
    Planet, planet, surf, surf_of, EnemySpec, enemy_spec, Cannon, cannon, cannon_at, PropSpec, prop, level_with_world
}

// ── Cloud Steps ─────────────────────────────────────────────────────

/// Tops: 0, 2.4 (a double-jump ledge), 2.4 past a 5.5 gap, 3.6, 5.8 (another
/// tall ledge), 5.8 past a 9.0 gap (beyond a double jump's ~8.0: it takes the
/// air jump AND the dash, ~10.3), 5.8 for the goal.
def cloud_plats : List Plat :=
    [ plat 0.0 (n 0.5) 0.0 3.0 0.5 3.0 kind_grass,          // start, z -3..3
      plat 0.0 1.9 (n 6.5) 2.5 0.5 2.5 kind_stone,          // top 2.4, z -9..-4
      plat 0.0 1.9 (n 17.0) 2.5 0.5 2.5 kind_grass,         // checkpoint 1, z -19.5..-14.5
      plat 0.0 3.1 (n 22.5) 2.0 0.5 1.5 kind_stone,         // top 3.6, z -24..-21
      plat 0.0 5.3 (n 27.5) 2.5 0.5 2.0 kind_stone,         // top 5.8, z -29.5..-25.5
      plat 0.0 5.3 (n 41.0) 2.5 0.5 2.5 kind_grass,         // checkpoint 2, z -43.5..-38.5
      plat 0.0 5.3 (n 49.0) 2.5 0.5 2.5 kind_grass,         // old goal, z -51.5..-46.5
      plat 0.0 5.3 (n 55.0) 1.5 0.5 1.5 kind_crumble,       // z -56.5..-53.5
      plat 0.0 5.3 (n 60.0) 1.5 0.5 1.5 kind_crumble,       // z -61.5..-58.5
      plat 0.0 7.5 (n 65.5) 2.0 0.5 2.0 kind_stone,         // top 8.0, a double jump off crumbling ground
      plat 0.0 7.5 (n 72.5) 2.5 0.5 2.5 kind_gold ]         // goal, z -75..-70

def cloud_sparks : List Vec3 :=
    [ vec3 0.0 0.7 (n 1.5), vec3 0.0 3.1 (n 6.5), vec3 0.0 4.2 (n 12.0), vec3 0.0 3.1 (n 17.0),
      vec3 0.0 4.3 (n 22.5), vec3 0.0 6.5 (n 27.5), vec3 0.0 7.6 (n 34.0), vec3 0.0 6.5 (n 41.0),
      vec3 0.0 6.5 (n 47.0), vec3 0.0 7.0 (n 55.0), vec3 0.0 7.0 (n 60.0), vec3 0.0 9.2 (n 65.5),
      vec3 0.0 9.2 (n 72.5) ]

def cloud_route : List Way :=
    [ way 0.0 2.4 (n 6.5) act_double,
      way 0.0 2.4 (n 17.0) act_double,
      way 0.0 3.6 (n 22.5) act_walk,
      way 0.0 5.8 (n 27.5) act_double,
      way 0.0 5.8 (n 41.0) act_double_dash,
      way 0.0 5.8 (n 49.0) act_walk,
      way 0.0 5.8 (n 55.0) act_walk,
      way 0.0 5.8 (n 60.0) act_walk,
      way 0.0 8.0 (n 65.5) act_double,
      way 0.0 8.0 (n 72.5) act_walk ]

def cloud_signs : List Sign :=
    [ sign 1.8 0.0 (n 2.0) "Double jump" "That ledge is too high for one jump. Press JUMP (Space) again in the air to jump once more.",
      sign 1.6 5.8 (n 28.6) "Jump, jump, dash" "The next gap needs everything: jump, jump again at the top, then DASH (Shift) at the top of the second jump.",
      sign 1.6 5.8 (n 50.6) "Crumbling ground" "These fall a moment after you land. Run across, and double jump from the last one." ]

pub def cloud_steps : Level :=
    level_obstacles
        (level_new "Cloud Steps" cloud_plats cloud_sparks [vec3 0.0 2.4 (n 17.0), vec3 0.0 5.8 (n 41.0)]
                   (vec3 0.0 8.0 (n 72.5)) (vec3 0.0 0.0 1.5) (n 8.0) cloud_route)
        List.empty cloud_signs

// ── Drift Docks ─────────────────────────────────────────────────────

/// All tops at 0 until the elevator lifts Mo to 4.0. Movers rest
/// `mover_dwell` s at each end.
def docks_plats : List Plat :=
    [ plat 0.0 (n 0.5) 0.0 3.0 0.5 3.0 kind_grass,                                 // start, z -3..3
      mover 0.0 (n 0.25) (n 6.0) 1.5 0.25 1.5 kind_wood 0.0 (n 0.25) (n 14.0),     // shuttle along -z
      plat 0.0 (n 0.5) (n 20.0) 3.0 0.5 3.0 kind_grass,                            // checkpoint 1, z -23..-17
      mover 0.0 (n 0.25) (n 26.0) 1.5 0.25 1.5 kind_wood 0.0 3.75 (n 26.0),        // elevator, top 0 -> 4
      plat 0.0 3.5 (n 31.0) 2.5 0.5 2.0 kind_stone,                                // checkpoint 2, top 4, z -33..-29
      mover 0.0 3.75 (n 37.0) 1.5 0.25 1.5 kind_wood 6.0 3.75 (n 37.0),            // ferry along +x
      plat 6.0 3.5 (n 43.0) 2.5 0.5 2.5 kind_grass,                               // old goal, z -45.5..-40.5
      plat 6.0 3.5 (n 52.0) 4.5 0.5 4.0 kind_stone,                               // hazard deck, z -56..-48
      plat 6.0 3.5 (n 61.0) 2.5 0.5 2.5 kind_gold ]                               // goal, z -63.5..-58.5

def docks_sparks : List Vec3 :=
    [ vec3 0.0 0.7 (n 1.5), vec3 0.0 0.7 (n 18.5), vec3 0.0 0.7 (n 21.5), vec3 1.5 4.7 (n 31.0),
      vec3 (n 1.5) 4.7 (n 31.0), vec3 6.0 4.7 (n 42.0), vec3 6.0 4.7 (n 44.0),
      vec3 6.0 4.7 (n 49.0), vec3 6.0 4.7 (n 55.0), vec3 6.0 4.7 (n 61.0) ]

def docks_route : List Way :=
    [ way 0.0 0.0 (n 6.0) act_wait,
      way 0.0 0.0 (n 14.0) act_ride,
      way 0.0 0.0 (n 20.0) act_walk,
      way 0.0 0.0 (n 26.0) act_wait,
      way 0.0 4.0 (n 26.0) act_ride,
      way 0.0 4.0 (n 31.0) act_walk,
      way 0.0 4.0 (n 37.0) act_wait,
      way 6.0 4.0 (n 37.0) act_ride,
      way 6.0 4.0 (n 43.0) act_walk,
      way 6.0 4.0 (n 49.0) act_walk,
      way 6.0 4.0 (n 55.0) act_wait_hazard,
      way 6.0 4.0 (n 61.0) act_walk ]

/// A bar sweeping across the deck (x 1.8 .. 10.2) at z -52.
def docks_hazards : List Hazard :=
    [ hazard 1.8 4.9 (n 52.0) 0.3 0.9 0.9 10.2 4.9 (n 52.0) ]

def docks_signs : List Sign :=
    [ sign 1.8 0.0 (n 2.0) "Moving platforms" "Wait at the edge until the platform comes close, hop on, and stand still while it carries you.",
      sign 7.9 4.0 (n 43.6) "Hazard bars" "Glowing red bars send you back to the last checkpoint. Wait until the bar moves away, then cross behind it." ]

pub def drift_docks : Level :=
    level_obstacles
        (level_new "Drift Docks" docks_plats docks_sparks [vec3 0.0 0.0 (n 20.0), vec3 0.0 4.0 (n 31.0)]
                   (vec3 6.0 4.0 (n 61.0)) (vec3 0.0 0.0 1.5) (n 8.0) docks_route)
        docks_hazards docks_signs

// ── Sun Spire ───────────────────────────────────────────────────────

/// A step (1.2), a double-jump ledge (3.6), a turn to +x, an elevator to
/// 7.6, a dash gap, and a last double jump up to the goal at 8.6.
def spire_plats : List Plat :=
    [ plat 0.0 (n 0.5) 0.0 3.0 0.5 3.0 kind_grass,                                 // start, z -3..3
      plat 0.0 0.7 (n 5.0) 2.0 0.5 1.5 kind_stone,                                 // top 1.2, z -6.5..-3.5
      plat 0.0 3.1 (n 9.0) 2.0 0.5 1.5 kind_stone,                                 // checkpoint 1, top 3.6
      plat 4.5 3.1 (n 9.0) 1.5 0.5 1.5 kind_stone,                                 // x 3..6
      mover 9.0 3.35 (n 9.0) 1.5 0.25 1.5 kind_wood 9.0 7.35 (n 9.0),              // elevator, top 3.6 -> 7.6
      plat 9.0 7.1 (n 14.0) 2.0 0.5 2.0 kind_grass,                                // checkpoint 2, z -16..-12
      plat 9.0 7.1 (n 23.0) 2.0 0.5 2.0 kind_stone,                                // past the 5.0 dash gap
      plat 9.0 8.1 (n 33.0) 2.5 0.5 2.5 kind_grass,                               // old goal, top 8.6, z -35.5..-30.5
      plat 9.0 8.1 (n 38.0) 1.2 0.5 1.2 kind_crumble,                             // z -39.2..-36.8
      plat 9.0 8.1 (n 42.0) 1.2 0.5 1.2 kind_crumble,                             // z -43.2..-40.8
      plat 9.0 8.1 (n 49.0) 4.5 0.5 3.5 kind_stone,                               // hazard deck, z -52.5..-45.5
      plat 9.0 8.1 (n 57.0) 2.5 0.5 2.5 kind_gold ]                               // goal, z -59.5..-54.5

def spire_sparks : List Vec3 :=
    [ vec3 0.0 0.7 (n 1.5), vec3 0.0 1.9 (n 5.0), vec3 0.0 4.3 (n 9.0), vec3 4.5 4.3 (n 9.0),
      vec3 9.0 8.3 (n 14.0), vec3 9.0 8.9 (n 18.5), vec3 9.0 8.3 (n 23.0), vec3 9.0 9.3 (n 33.0),
      vec3 9.0 9.3 (n 38.0), vec3 9.0 9.3 (n 42.0), vec3 9.0 9.3 (n 46.5), vec3 9.0 9.3 (n 57.0) ]

def spire_route : List Way :=
    [ way 0.0 1.2 (n 5.0) act_walk,
      way 0.0 3.6 (n 9.0) act_double,
      way 4.5 3.6 (n 9.0) act_walk,
      way 9.0 3.6 (n 9.0) act_wait,
      way 9.0 7.6 (n 9.0) act_ride,
      way 9.0 7.6 (n 14.0) act_walk,
      way 9.0 7.6 (n 23.0) act_dash,
      way 9.0 8.6 (n 33.0) act_double,
      way 9.0 8.6 (n 38.0) act_walk,
      way 9.0 8.6 (n 42.0) act_walk,
      way 9.0 8.6 (n 46.5) act_walk,
      way 9.0 8.6 (n 52.0) act_wait_hazard,
      way 9.0 8.6 (n 57.0) act_walk ]

def spire_hazards : List Hazard :=
    [ hazard 4.8 9.5 (n 49.0) 0.3 0.9 0.9 13.2 9.5 (n 49.0) ]

def spire_signs : List Sign :=
    [ sign 10.9 8.6 (n 33.6) "Keep moving" "Crumbling ground, then a hazard bar: cross the sand without stopping, then wait for the bar on the wide deck.",
      sign 11.4 8.6 (n 46.4) "Hazard bar" "Stand clear while the bar sweeps past. Cross once it has moved away." ]

pub def sun_spire : Level :=
    level_obstacles
        (level_new "Sun Spire" spire_plats spire_sparks [vec3 0.0 3.6 (n 9.0), vec3 9.0 7.6 (n 14.0)]
                   (vec3 9.0 8.6 (n 57.0)) (vec3 0.0 0.0 1.5) (n 8.0) spire_route)
        spire_hazards spire_signs

// ── Vine Wall ───────────────────────────────────────────────────────

/// Xiaomao's climb. The start island ends at a five-unit wall whose front
/// face is flush with it: no jump reaches the top (1.62 units of jump,
/// 2.9 with the air jump), and only a kitty climbs it. The wall's own top
/// is the ledge, with the goal at its far end.
def vine_plats : List Plat :=
    [ plat 0.0 (n 0.5) 0.0 3.0 0.5 3.0 kind_grass,           // start island, z -3..3
      plat 0.0 4.5 (n 11.5) 2.0 0.5 2.0 kind_grass,          // past the wall, top 5, z -13.5..-9.5
      plat 0.0 4.5 (n 19.0) 4.5 0.5 3.0 kind_stone,          // hazard deck, z -22..-16
      plat 0.0 4.5 (n 27.0) 2.5 0.5 2.5 kind_gold ]          // goal, z -29.5..-24.5

/// The wall: 5 tall, front at z = -3, top at 5.0, z -8..-3.
def vine_climbs : List Plat :=
    [ plat 0.0 2.5 (n 5.5) 2.5 2.5 2.5 kind_climb ]

def vine_sparks : List Vec3 :=
    [ vec3 0.0 0.7 (n 0.5), vec3 0.0 2.2 (n 2.4), vec3 0.0 4.2 (n 2.4),
      vec3 0.0 5.7 (n 5.5), vec3 0.0 5.7 (n 7.0), vec3 0.0 5.7 (n 11.5), vec3 0.0 5.7 (n 16.8),
      vec3 0.0 5.7 (n 27.0) ]

def vine_route : List Way :=
    [ way 0.0 0.0 (n 1.0) act_as_kitty,
      way 0.0 5.0 (n 5.5) act_climb,
      way 0.0 5.0 (n 7.0) act_walk,
      way 0.0 5.0 (n 11.5) act_walk,
      way 0.0 5.0 (n 16.8) act_walk,
      way 0.0 5.0 (n 21.5) act_wait_hazard,
      way 0.0 5.0 (n 27.0) act_walk ]

def vine_hazards : List Hazard :=
    [ hazard (n 4.2) 5.9 (n 19.0) 0.3 0.9 0.9 4.2 5.9 (n 19.0) ]

def vine_signs : List Sign :=
    [ sign 1.8 0.0 (n 1.6) "Climbing" "Only Xiaomao climbs. Press SWAP (C) to play as the kitty, then run into the vine wall to climb it.",
      sign 1.6 5.0 (n 11.0) "Hazard bar" "Wait until the bar moves away, then cross behind it." ]

pub def vine_wall : Level :=
    level_obstacles
        (level_puzzles
            (level_new "Vine Wall" vine_plats vine_sparks [vec3 0.0 0.0 (n 1.0), vec3 0.0 5.0 (n 5.5)]
                       (vec3 0.0 5.0 (n 27.0)) (vec3 0.0 0.0 1.5) (n 8.0) vine_route)
            vine_climbs List.empty List.empty List.empty)
        vine_hazards vine_signs

// ── Brick Yard ──────────────────────────────────────────────────────

/// Xiaozhu's slam and Xiaomao's spin. A wall of three crates (2.4 tall,
/// higher than any jump) blocks the corridor; behind them a switch opens
/// the gate before the goal. Break the crates as the piggy, swap to the
/// kitty, spin the switch.
def brick_plats : List Plat :=
    [ plat 0.0 (n 0.5) 0.0 3.0 0.5 3.0 kind_grass,           // start island, z -3..3
      plat 0.0 (n 0.5) (n 8.0) 3.0 0.5 4.0 kind_grass,       // corridor, z -12..-4
      plat 0.0 (n 0.5) (n 18.0) 3.0 0.5 6.0 kind_stone ]     // second yard, z -24..-12

/// Ground points of the crate wall (each box is 2.2 x 3.6 x 1.2). Three
/// side by side span 6.6, wider than the 6-wide corridor, so there is no
/// walk-around; the height is above the jump-plus-dash reach.
def brick_half : Vec3 := vec3 1.1 1.8 0.6

def brick_boxes : List BoxSpec :=
    [ box_spec (vec3 (n 2.2) 0.0 (n 4.0)) brick_half,
      box_spec (vec3 0.0 0.0 (n 4.0)) brick_half,
      box_spec (vec3 2.2 0.0 (n 4.0)) brick_half,
      box_spec (vec3 (n 2.2) 0.0 (n 15.0)) brick_half,
      box_spec (vec3 0.0 0.0 (n 15.0)) brick_half,
      box_spec (vec3 2.2 0.0 (n 15.0)) brick_half ]

def brick_sparks : List Vec3 :=
    [ vec3 0.0 0.7 (n 0.5), vec3 0.0 0.7 (n 5.2), vec3 0.0 0.7 (n 9.0), vec3 0.0 0.7 (n 10.5),
      vec3 0.0 0.7 (n 13.0), vec3 0.0 0.7 (n 16.2), vec3 0.0 0.7 (n 20.0), vec3 0.0 0.7 (n 21.5) ]

def brick_route : List Way :=
    [ way 0.0 0.0 (n 1.0) act_as_piggy,
      way 0.0 0.0 (n 5.0) act_slam,
      way 0.0 0.0 (n 6.0) act_as_kitty,
      way 0.0 0.0 (n 6.0) act_spin,
      way 0.0 0.0 (n 11.0) act_walk,
      way 0.0 0.0 (n 12.0) act_as_piggy,
      way 0.0 0.0 (n 16.0) act_slam,
      way 0.0 0.0 (n 17.0) act_as_kitty,
      way 0.0 0.0 (n 17.0) act_spin,
      way 0.0 0.0 (n 22.0) act_walk ]

def brick_signs : List Sign :=
    [ sign 1.9 0.0 (n 1.6) "Slam" "The crate wall fills the path and is too tall to jump. As Xiaozhu (the piggy), jump and press SLAM (X) in the air to smash down through them.",
      sign 1.9 0.0 (n 5.6) "Spin" "The gate fills the path. As Xiaomao (the kitty), stand next to the switch and press SPIN (X). SWAP (C) changes hero." ]

// Both gates are 6.2 wide and 4 tall: the corridor is 6 wide and the jump
// tops out near 3.1, so the switch is the only way past each one.
pub def brick_yard : Level :=
    level_obstacles
        (level_puzzles
            (level_new "Brick Yard" brick_plats brick_sparks [vec3 0.0 0.0 (n 1.0), vec3 0.0 0.0 (n 5.0)]
                       (vec3 0.0 0.0 (n 22.0)) (vec3 0.0 0.0 1.5) (n 8.0) brick_route)
            List.empty brick_boxes [switch_at 0.0 0.0 (n 6.0) 1, switch_at 0.0 0.0 (n 17.0) 2]
            [gate_box 0.0 2.0 (n 7.0) 3.1 2.0 0.3 1, gate_box 0.0 2.0 (n 18.0) 3.1 2.0 0.3 2])
        List.empty brick_signs

// ── Planetoids ──────────────────────────────────────────────────────

/// A platform standing tangent to `p`'s surface, its top about two units up
/// (within a double jump).
def surf_plat (p : Planet) (dir : Vec3) (kind : I64) : Plat :=
    let up : Vec3 := v3_normalize dir in
    let at : Vec3 := surf_of p 1.2 dir in
    plat_oriented (v3_add at (v3_scale up 0.4)) up (vec3 2.6 0.4 2.6) kind

/// A floating platform in space, its top facing the local gravity.
def bridge_plat (lv : Level) (at : Vec3) : Plat :=
    let up : Vec3 := level_up_at lv at in
    plat_oriented (v3_add at (v3_scale up 0.4)) up (vec3 2.0 0.4 2.0) kind_stone

def midpoint (a : Vec3) (b : Vec3) : Vec3 := v3_scale (v3_add a b) 0.5

def surf_plats (p : Planet) (dirs : List Vec3) : List Plat :=
    List.map (fn (d : Vec3) => surf_plat p d kind_stone) dirs

// ── Lunar ───────────────────────────────────────────────────────────

/// Lunar: a 16-unit world with a 6-unit moon. The start is on the lit north
/// side and the goal at the south pole, so the walk is a half lap; tangent
/// platforms give shortcuts and a bridge reaches the moon.
def lunar_world : Planet := planet (vec3 0.0 0.0 0.0) 16.0 26.0 40.0

def lunar_moon_dir : Vec3 := v3_normalize (vec3 0.65 (0.0 - 0.15) (0.0 - 0.75))

def lunar_moon : Planet := planet (v3_scale lunar_moon_dir 26.0) 6.0 16.0 18.0

def lunar_start_dir : Vec3 := vec3 0.0 0.94 (0.0 - 0.34)

def lunar_spark_dirs : List Vec3 :=
    [ vec3 0.0 0.88 (0.0 - 0.48), vec3 0.0 0.5 (0.0 - 0.866), vec3 0.0 0.0 (0.0 - 1.0),
      vec3 0.0 (0.0 - 0.5) (0.0 - 0.866), vec3 0.0 (0.0 - 0.94) (0.0 - 0.34) ]

def lunar_post_dirs : List Vec3 :=
    [ vec3 0.0 0.5 (0.0 - 0.866), vec3 0.0 (0.0 - 0.5) (0.0 - 0.866) ]

def lunar_sparks : List Vec3 :=
    List.map (fn (d : Vec3) => surf_of lunar_world 0.7 d) lunar_spark_dirs

def lunar_posts : List Vec3 :=
    List.map (fn (d : Vec3) => surf_of lunar_world 0.0 d) lunar_post_dirs

def lunar_enemies : List EnemySpec :=
    [ enemy_spec (surf_of lunar_world 0.0 (vec3 0.0 0.0 (0.0 - 1.0))) (vec3 0.0 (0.0 - 1.0) 0.0) 1.8 1.4 5.0 0,
      enemy_spec (surf_of lunar_world 0.0 (vec3 0.0 (0.0 - 0.8) (0.0 - 0.6))) (vec3 0.0 0.0 1.0) 1.5 1.2 5.0 1 ]

def lunar_props : List PropSpec :=
    [ prop (surf_of lunar_world 0.5 (vec3 0.5 0.8 (0.0 - 0.3))) (vec3 0.4 0.4 0.4) 0,
      prop (surf_of lunar_world 0.5 (vec3 (0.0 - 0.5) 0.8 (0.0 - 0.3))) (vec3 0.4 0.4 0.4) 0 ]

def lunar_surface_dirs : List Vec3 :=
    [ vec3 0.0 0.7 (0.0 - 0.71), vec3 0.42 0.45 (0.0 - 0.79), vec3 (0.0 - 0.42) 0.45 (0.0 - 0.79),
      vec3 0.5 0.0 (0.0 - 0.87), vec3 (0.0 - 0.5) 0.0 (0.0 - 0.87),
      vec3 0.0 (0.0 - 0.6) (0.0 - 0.8), vec3 0.3 (0.0 - 0.9) (0.0 - 0.32) ]

def lunar_bridge : Vec3 :=
    midpoint (surf_of lunar_world 0.0 lunar_moon_dir)
             (surf_of lunar_moon 0.0 (v3_neg lunar_moon_dir))

def lunar_core : Level :=
    level_with_world
        (level_new "Lunar" List.empty lunar_sparks lunar_posts
                   (surf_of lunar_world 0.0 (vec3 0.0 (0.0 - 1.0) 0.0))
                   (surf_of lunar_world 0.0 lunar_start_dir)
                   (n 1000.0) List.empty)
        [lunar_world, lunar_moon] lunar_enemies List.empty lunar_props true

def lunar_plats : List Plat :=
    List.append (surf_plats lunar_world lunar_surface_dirs)
        (List.append [bridge_plat lunar_core lunar_bridge]
            (surf_plats lunar_moon [vec3 0.0 1.0 0.0, vec3 0.0 0.0 1.0]))

pub def lunar : Level :=
    level_with_sky (level_with_plats lunar_core lunar_plats) sky_lunar

// ── Orbit ───────────────────────────────────────────────────────────

/// Orbit: a 16-unit planet, an 8-unit one 46 away, and a 5-unit moon above
/// the gap. The cannon fires across space; a chain of platforms is the
/// alternative route.
def orbit_big : Planet := planet (vec3 0.0 0.0 0.0) 16.0 26.0 32.0

def orbit_small : Planet := planet (vec3 0.0 0.0 (n 46.0)) 8.0 18.0 20.0

def orbit_moon : Planet := planet (vec3 0.0 15.0 (n 24.0)) 5.0 12.0 14.0

def orbit_cannon : Cannon :=
    cannon (surf_of orbit_big 0.0 (vec3 1.0 0.0 0.0)) (vec3 0.0 0.0 (n 1.0)) 30.0

def orbit_sparks : List Vec3 :=
    List.append
        (List.map (fn (d : Vec3) => surf_of orbit_big 0.7 d)
            [vec3 0.0 1.0 0.0, vec3 0.0 0.0 1.0, vec3 0.0 0.0 (0.0 - 1.0)])
        (List.map (fn (d : Vec3) => surf_of orbit_small 0.7 d)
            [vec3 0.0 0.0 1.0, vec3 0.0 1.0 0.0])

def orbit_posts : List Vec3 :=
    [ surf_of orbit_big 0.0 (vec3 0.0 (0.0 - 1.0) 0.0),
      surf_of orbit_small 0.0 (vec3 0.0 1.0 0.0) ]

def orbit_enemies : List EnemySpec :=
    [ enemy_spec (surf_of orbit_big 0.0 (vec3 0.0 1.0 0.0)) (vec3 0.0 0.0 1.0) 2.0 1.3 5.0 0,
      enemy_spec (surf_of orbit_small 0.0 (vec3 0.0 0.0 1.0)) (vec3 0.0 0.0 1.0) 1.2 1.2 5.0 1,
      enemy_spec (surf_of orbit_small 0.0 (vec3 0.0 1.0 0.0)) (vec3 0.0 0.0 (0.0 - 1.0)) 1.2 1.1 5.0 0 ]

def orbit_props : List PropSpec :=
    [ prop (surf_of orbit_big 0.5 (vec3 0.5 0.8 0.3)) (vec3 0.4 0.4 0.4) 0 ]

def orbit_core : Level :=
    level_with_world
        (level_new "Orbit" List.empty orbit_sparks orbit_posts
                   (surf_of orbit_small 0.0 (vec3 0.0 1.0 0.0))
                   (cannon_at orbit_cannon)
                   (n 1000.0) List.empty)
        [orbit_big, orbit_small, orbit_moon] orbit_enemies [orbit_cannon] orbit_props true

def orbit_gap : Vec3 :=
    v3_sub (surf_of orbit_small 0.0 (vec3 0.0 0.0 1.0))
           (surf_of orbit_big 0.0 (vec3 0.0 0.0 (0.0 - 1.0)))

def orbit_bridge_points : List Vec3 :=
    List.map (fn (t : F64) => v3_add (surf_of orbit_big 0.0 (vec3 0.0 0.0 (0.0 - 1.0)))
                                     (v3_scale orbit_gap t))
        [0.18, 0.34, 0.5, 0.66, 0.82]

def orbit_plats : List Plat :=
    List.append
        (surf_plats orbit_big
            [vec3 0.0 0.7 (0.0 - 0.71), vec3 0.5 0.3 (0.0 - 0.81), vec3 (0.0 - 0.5) 0.3 (0.0 - 0.81)])
        (List.append
            (List.map (fn (p : Vec3) => bridge_plat orbit_core p) orbit_bridge_points)
            (List.append
                (surf_plats orbit_small [vec3 0.0 0.6 0.8, vec3 0.7 0.0 0.7])
                (surf_plats orbit_moon [vec3 0.0 1.0 0.0])))

pub def orbit : Level :=
    level_with_sky (level_with_plats orbit_core orbit_plats) sky_orbit

// ── Twin Moons ───────────────────────────────────────────────────────

/// Two equal worlds with a bridge of floating platforms between them: jump
/// across the gap, over the point where their pulls cancel.
def twin_a : Planet := planet (vec3 0.0 0.0 0.0) 10.0 24.0 26.0

def twin_b : Planet := planet (vec3 0.0 0.0 (n 27.0)) 10.0 20.0 26.0

def twin_sparks : List Vec3 :=
    List.append
        (List.map (fn (d : Vec3) => surf_of twin_a 0.7 d)
            [vec3 0.0 1.0 0.0, vec3 0.6 0.6 0.0, vec3 0.0 0.0 (0.0 - 1.0)])
        (List.map (fn (d : Vec3) => surf_of twin_b 0.7 d)
            [vec3 0.0 0.0 1.0, vec3 0.0 1.0 0.0])

def twin_posts : List Vec3 :=
    [ surf_of twin_a 0.0 (vec3 0.0 0.0 (0.0 - 1.0)),
      surf_of twin_b 0.0 (vec3 0.0 1.0 0.0) ]

def twin_enemies : List EnemySpec :=
    [ enemy_spec (surf_of twin_a 0.0 (vec3 0.6 0.6 0.0)) (vec3 0.0 0.0 1.0) 1.6 1.3 5.0 0,
      enemy_spec (surf_of twin_b 0.0 (vec3 0.0 0.8 0.6)) (vec3 0.0 0.0 (0.0 - 1.0)) 1.4 1.2 5.0 1 ]

def twin_core : Level :=
    level_with_world
        (level_new "Twin Moons" List.empty twin_sparks twin_posts
                   (surf_of twin_b 0.0 (vec3 0.0 1.0 0.0))
                   (surf_of twin_a 0.0 (vec3 0.0 1.0 0.0))
                   (n 1000.0) List.empty)
        [twin_a, twin_b] twin_enemies List.empty List.empty true

def twin_gap : Vec3 :=
    v3_sub (surf_of twin_b 0.0 (vec3 0.0 0.0 1.0)) (surf_of twin_a 0.0 (vec3 0.0 0.0 (0.0 - 1.0)))

def twin_bridge_points : List Vec3 :=
    List.map (fn (t : F64) => v3_add (surf_of twin_a 0.0 (vec3 0.0 0.0 (0.0 - 1.0)))
                                     (v3_scale twin_gap t))
        [0.35, 0.5, 0.65]

def twin_plats : List Plat :=
    List.append
        (surf_plats twin_a [vec3 0.0 0.8 0.6, vec3 0.6 0.5 0.6])
        (List.append
            (List.map (fn (p : Vec3) => bridge_plat twin_core p) twin_bridge_points)
            (surf_plats twin_b [vec3 0.0 0.8 0.6, vec3 0.6 0.5 0.6]))

pub def twin_moons : Level :=
    level_with_sky (level_with_plats twin_core twin_plats) sky_lunar

// ── Ring Run ─────────────────────────────────────────────────────────

/// Three worlds around a hub: a bridge east to a small one and a bridge
/// south to the goal, with tangent platforms on each surface.
def ring_a : Planet := planet (vec3 0.0 0.0 0.0) 12.0 26.0 28.0

def ring_b : Planet := planet (vec3 30.0 0.0 0.0) 7.0 18.0 18.0

def ring_c : Planet := planet (vec3 0.0 0.0 (n 30.0)) 9.0 20.0 20.0

def ring_sparks : List Vec3 :=
    List.append
        (List.map (fn (d : Vec3) => surf_of ring_a 0.7 d)
            [vec3 0.0 1.0 0.0, vec3 1.0 0.0 0.0, vec3 0.0 0.0 (0.0 - 1.0)])
        (List.append
            (List.map (fn (d : Vec3) => surf_of ring_b 0.7 d) [vec3 0.0 0.0 1.0, vec3 0.0 1.0 0.0])
            (List.map (fn (d : Vec3) => surf_of ring_c 0.7 d) [vec3 0.0 1.0 0.0, vec3 1.0 0.0 0.0]))

def ring_posts : List Vec3 :=
    [ surf_of ring_a 0.0 (vec3 0.0 0.0 (0.0 - 1.0)),
      surf_of ring_c 0.0 (vec3 0.0 1.0 0.0) ]

def ring_enemies : List EnemySpec :=
    [ enemy_spec (surf_of ring_a 0.0 (vec3 0.8 0.5 0.0)) (vec3 0.0 0.0 1.0) 1.6 1.3 5.0 0,
      enemy_spec (surf_of ring_b 0.0 (vec3 0.0 0.0 1.0)) (vec3 0.0 0.0 1.0) 1.2 1.1 5.0 0,
      enemy_spec (surf_of ring_c 0.0 (vec3 0.0 0.6 0.8)) (vec3 0.0 0.0 (0.0 - 1.0)) 1.4 1.2 5.0 1 ]

def ring_core : Level :=
    level_with_world
        (level_new "Ring Run" List.empty ring_sparks ring_posts
                   (surf_of ring_c 0.0 (vec3 0.0 1.0 0.0))
                   (surf_of ring_a 0.0 (vec3 0.0 1.0 0.0))
                   (n 1000.0) List.empty)
        [ring_a, ring_b, ring_c] ring_enemies List.empty List.empty true

def ring_east : Vec3 :=
    v3_sub (surf_of ring_b 0.0 (vec3 (0.0 - 1.0) 0.0 0.0)) (surf_of ring_a 0.0 (vec3 1.0 0.0 0.0))

def ring_south : Vec3 :=
    v3_sub (surf_of ring_c 0.0 (vec3 0.0 0.0 1.0)) (surf_of ring_a 0.0 (vec3 0.0 0.0 (0.0 - 1.0)))

def ring_east_points : List Vec3 :=
    List.map (fn (t : F64) => v3_add (surf_of ring_a 0.0 (vec3 1.0 0.0 0.0)) (v3_scale ring_east t))
        [0.36, 0.64]

def ring_south_points : List Vec3 :=
    List.map (fn (t : F64) => v3_add (surf_of ring_a 0.0 (vec3 0.0 0.0 (0.0 - 1.0)))
                                     (v3_scale ring_south t))
        [0.34, 0.66]

def ring_plats : List Plat :=
    List.append
        (surf_plats ring_a [vec3 0.0 0.8 0.6, vec3 0.7 0.5 0.5, vec3 0.7 0.3 (0.0 - 0.6)])
        (List.append
            (List.map (fn (p : Vec3) => bridge_plat ring_core p)
                (List.append ring_east_points ring_south_points))
            (List.append
                (surf_plats ring_b [vec3 0.0 1.0 0.0])
                (surf_plats ring_c [vec3 0.0 0.8 0.6])))

pub def ring_run : Level :=
    level_with_sky (level_with_plats ring_core ring_plats) sky_orbit

// ── The campaign ────────────────────────────────────────────────────

/// The levels in order.
pub def all_levels : List Level :=
    [ skyway,
      level_with_sky cloud_steps sky_pale,
      level_with_sky drift_docks sky_dusk,
      level_with_sky sun_spire sky_golden,
      level_with_sky vine_wall sky_green,
      level_with_sky brick_yard sky_warm,
      lunar,
      orbit,
      twin_moons,
      ring_run ]

// ── Skies ───────────────────────────────────────────────────────────
//
// Each level after the Skyway (which keeps the noon sun) gets a mood: the
// sun's direction and colour, and the hemisphere tints. The fog colour is
// the page's sky (the app's clear colour), so the distance blends into it.

/// High, white, soft: a bright overcast for the cloud level.
def sky_pale : LevelSky :=
    sky_space (level_sky_new (vec3 0.25 0.95 (0.0 - 0.35)) (vec3 1.0 1.0 1.0)
        (vec3 1.12 1.14 1.22) (vec3 0.86 0.86 0.92) 40.0 120.0)
        (vec3 0.55 0.5 0.85) (vec3 0.06 0.05 0.18) (vec3 0.5 0.35 (0.0 - 0.8)) (vec3 0.7 0.85 1.0) 0.12

/// Low and orange from the side: long shadows across the docks.
def sky_dusk : LevelSky :=
    sky_space (level_sky_new (vec3 0.65 0.5 (0.0 - 0.3)) (vec3 1.0 0.76 0.56)
        (vec3 0.92 0.86 1.12) (vec3 0.72 0.56 0.5) 35.0 110.0)
        (vec3 0.75 0.4 0.55) (vec3 0.08 0.03 0.12) (vec3 0.7 0.2 (0.0 - 0.6)) (vec3 1.0 0.75 0.45) 0.2

/// Late afternoon gold on the spire.
def sky_golden : LevelSky :=
    sky_space (level_sky_new (vec3 (0.0 - 0.55) 0.75 (0.0 - 0.3)) (vec3 1.0 0.86 0.58)
        (vec3 1.1 1.0 0.9) (vec3 0.82 0.66 0.46) 40.0 130.0)
        (vec3 0.85 0.55 0.35) (vec3 0.12 0.05 0.08) (vec3 (0.0 - 0.4) 0.3 (0.0 - 0.85)) (vec3 0.55 0.8 0.95) 0.14

/// Dappled green under the vines.
def sky_green : LevelSky :=
    sky_space (level_sky_new (vec3 (0.0 - 0.2) 0.9 (0.0 - 0.6)) (vec3 0.95 1.0 0.86)
        (vec3 0.94 1.1 0.94) (vec3 0.6 0.76 0.5) 30.0 100.0)
        (vec3 0.25 0.6 0.55) (vec3 0.02 0.08 0.1) (vec3 0.3 0.35 (0.0 - 0.9)) (vec3 0.85 0.95 0.6) 0.1

/// Warm brick light.
def sky_warm : LevelSky :=
    sky_space (level_sky_new (vec3 0.4 0.85 (0.0 - 0.5)) (vec3 1.0 0.9 0.78)
        (vec3 1.06 1.0 0.96) (vec3 0.82 0.62 0.5) 30.0 100.0)
        (vec3 0.6 0.4 0.7) (vec3 0.07 0.03 0.12) (vec3 (0.0 - 0.5) 0.2 (0.0 - 0.8)) (vec3 1.0 0.55 0.4) 0.18

/// A cold, bright space sky over the Lunar rock.
def sky_lunar : LevelSky :=
    sky_space (level_sky_new (vec3 0.35 0.9 (0.0 - 0.22)) (vec3 1.0 0.98 0.92)
        (vec3 0.62 0.7 0.9) (vec3 0.5 0.5 0.58) 25.0 90.0)
        (vec3 0.3 0.35 0.7) (vec3 0.02 0.03 0.1) (vec3 0.2 0.5 (0.0 - 0.85)) (vec3 0.7 0.78 0.95) 0.1

/// A warmer space sky with a visible companion world.
def sky_orbit : LevelSky :=
    sky_space (level_sky_new (vec3 0.6 0.5 (0.0 - 0.62)) (vec3 1.0 0.9 0.75)
        (vec3 0.7 0.65 0.85) (vec3 0.55 0.45 0.42) 30.0 110.0)
        (vec3 0.55 0.35 0.65) (vec3 0.05 0.03 0.12) (vec3 0.0 0.15 (0.0 - 0.99)) (vec3 0.45 0.75 0.95) 0.22
