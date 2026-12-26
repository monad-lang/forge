// Mo Venture: the Skyway level, as data.
//
// A course of floating platforms running along -z: a start island, three
// stairs, a gap, a narrow bridge, the first checkpoint, a diagonal climb, a
// gap too wide to jump without the air dash, the second checkpoint, a high
// ledge and the goal beacon. 20 sparks sit along the way, at the height of
// Mo's body, so following the route collects them.
//
// `route` is the autopilot's list of landing spots (platform tops), one
// marked `act_dash` where the gap needs the air dash.
//
// A platform may MOVE: `mover` gives it a second centre, and it travels
// there and back (`mover_dwell` s at each end, `mover_travel` s between),
// carrying Mo. The other levels live in `levels.mo`.

use std::derive {}
use init::copy {Copy}
use forge_math {
    Vec3, vec3, v3_up, v3_add, v3_sub, v3_scale, v3_normalize, v3_neg, v3_dot, v3_cross,
    Quat, quat_identity, quat_from_basis, quat_rotate, f64_abs
}
use forge_gravity {GravitySource, gravity_planet, gravity_at_sources}

/// What a platform is made of (its look; all are solid). `Copy`.
pub def kind_grass : I64 := 0

pub def kind_stone : I64 := 1

pub def kind_wood : I64 := 2

pub def kind_gold : I64 := 3

/// A wall Xiaomao can climb (green; its collider is on the climb layer).
pub def kind_climb : I64 := 4

/// A platform that crumbles a moment after the player stands on it, and
/// comes back a few seconds later (`rules.mo`: `crumble_step`).
pub def kind_crumble : I64 := 5

/// A box platform: centre, half extents and kind. A moving one also has
/// the far end of its path, `to` (a still one has `to = center`). `Copy`.
#[derive Copy Clone]
pub struct Plat {
    center : Vec3,
    half : Vec3,
    kind : I64,
    to : Vec3,
    moves : Bool,
    rot : Quat
}

pub def plat (cx : F64) (cy : F64) (cz : F64) (hx : F64) (hy : F64) (hz : F64) (kind : I64) : Plat :=
    { center := vec3 cx cy cz, half := vec3 hx hy hz, kind := kind, to := vec3 cx cy cz, moves := false,
      rot := quat_identity : Plat }

/// A platform that shuttles between its centre and `(tx, ty, tz)`.
pub def mover (cx : F64) (cy : F64) (cz : F64) (hx : F64) (hy : F64) (hz : F64) (kind : I64)
    (tx : F64) (ty : F64) (tz : F64) : Plat :=
    { center := vec3 cx cy cz, half := vec3 hx hy hz, kind := kind, to := vec3 tx ty tz, moves := true,
      rot := quat_identity : Plat }

/// A still platform whose top faces `up` (a platform tangent to a
/// planetoid's surface).
pub def plat_oriented (center : Vec3) (up0 : Vec3) (half : Vec3) (kind : I64) : Plat :=
    let up : Vec3 := v3_normalize up0 in
    let ref : Vec3 := if f64_abs up.z >= 0.9 then vec3 1.0 0.0 0.0 else vec3 0.0 0.0 1.0 in
    let f0 : Vec3 := v3_sub ref (v3_scale up (v3_dot ref up)) in
    let fwd : Vec3 := v3_normalize f0 in
    let right : Vec3 := v3_cross up fwd in
    { center := center, half := half, kind := kind, to := center, moves := false,
      rot := quat_from_basis right up fwd : Plat }

pub def plat_rot (p : Plat) : Quat := p.rot

pub def plat_up (p : Plat) : Vec3 := quat_rotate p.rot v3_up

/// A platform with every field given (level-file import).
pub def plat_full (center : Vec3) (half : Vec3) (kind : I64) (to : Vec3) (moves : Bool)
    (rot : Quat) : Plat :=
    { center := center, half := half, kind := kind, to := to, moves := moves, rot := rot : Plat }

/// The half extents of the platform's world-space box.
pub def plat_world_half (p : Plat) : Vec3 :=
    let a : Vec3 := quat_rotate p.rot (vec3 p.half.x 0.0 0.0) in
    let b : Vec3 := quat_rotate p.rot (vec3 0.0 p.half.y 0.0) in
    let c : Vec3 := quat_rotate p.rot (vec3 0.0 0.0 p.half.z) in
    vec3 (f64_abs a.x + f64_abs b.x + f64_abs c.x)
         (f64_abs a.y + f64_abs b.y + f64_abs c.y)
         (f64_abs a.z + f64_abs b.z + f64_abs c.z)

pub def plat_top (p : Plat) : F64 := p.center.y + p.half.y

pub def plat_moves (p : Plat) : Bool := p.moves

pub def plat_to (p : Plat) : Vec3 := p.to

/// The same platform at the far end of its path (itself if it is still).
pub def plat_at_end (p : Plat) : Plat :=
    { center := p.to, half := p.half, kind := p.kind, to := p.to, moves := p.moves, rot := p.rot : Plat }

/// A mover rests `2 * mover_dwell` s at each end and takes `mover_travel`
/// s between them, so a whole there-and-back cycle is
/// `2 * (2 * mover_dwell + mover_travel)` = 10 s.
pub def mover_dwell : F64 := 1.0

pub def mover_travel : F64 := 3.0

/// Route actions.
pub def act_walk : I64 := 0

pub def act_jump : I64 := 1

pub def act_dash : I64 := 2

/// Jump, then jump again in the air at the top of the first.
pub def act_double : I64 := 3

/// Jump, air-jump, and air-dash at the top of the second.
pub def act_double_dash : I64 := 4

/// A spot on a moving platform's near end: wait until the platform is
/// there (ground under the spot), then jump on.
pub def act_wait : I64 := 5

/// The moving platform's far end: stand still and let it carry Mo there.
pub def act_ride : I64 := 6

/// Press the ability key (`X`) at the spot: spin or slam, whoever it is.
pub def act_ability : I64 := 7

/// Slam a wall of boxes ahead (Xiaozhu, in the air).
pub def act_slam : I64 := 8

/// Spin next to a switch (Xiaomao, on the ground).
pub def act_spin : I64 := 9

/// Climb the wall ahead (Xiaomao; the controller climbs automatically).
pub def act_climb : I64 := 10

/// Be controlling Xiaomao here (swap if the piggy is controlled).
pub def act_as_kitty : I64 := 11

/// Be controlling Xiaozhu here (swap if the kitty is controlled).
pub def act_as_piggy : I64 := 12

/// Cross to this spot only while no hazard bar is on its way across the
/// path (the bot waits at the previous spot while one is near or closing).
pub def act_wait_hazard : I64 := 13

/// A landing spot on a platform top, and how to get there. `Copy`.
#[derive Copy Clone]
pub struct Way {
    at : Vec3,
    act : I64
}


pub def way_at (w : Way) : Vec3 := w.at

pub def way_act (w : Way) : I64 := w.act

/// A switch Xiaomao's spin trips: it opens every gate with the same id.
/// `Copy`.
#[derive Copy Clone]
pub struct Switch {
    at : Vec3,
    gate : I64
}

pub def switch_at (x : F64) (y : F64) (z : F64) (gate : I64) : Switch :=
    { at := vec3 x y z, gate := gate : Switch }

pub def switch_pos (s : Switch) : Vec3 := s.at

pub def switch_gate (s : Switch) : I64 := s.gate

/// A solid bar that a switch opens (it sinks away). `Copy`.
#[derive Copy Clone]
pub struct Gate {
    at : Vec3,
    half : Vec3,
    gate : I64
}

pub def gate_box (x : F64) (y : F64) (z : F64) (hx : F64) (hy : F64) (hz : F64) (gate : I64) : Gate :=
    { at := vec3 x y z, half := vec3 hx hy hz, gate := gate : Gate }

pub def gate_pos (g : Gate) : Vec3 := g.at

pub def gate_half (g : Gate) : Vec3 := g.half

pub def gate_id (g : Gate) : I64 := g.gate

/// A level's light and sky: where the sun is (`sun`, toward it), its colour,
/// the hemisphere ambient's `sky`/`ground` tints and where fog starts and
/// is complete (world units from the camera). `Copy`.
pub struct LevelSky {
    sun : Vec3,
    tint : Vec3,
    sky : Vec3,
    ground : Vec3,
    fog_near : F64,
    fog_far : F64,
    /// The space backdrop: the horizon colour (fog fades to it), the zenith,
    /// and a planet (direction, colour, angular radius in radians).
    horizon : Vec3,
    zenith : Vec3,
    planet_dir : Vec3,
    planet_color : Vec3,
    planet_size : F64
}

pub instance Copy LevelSky {
    def copy (s : LevelSky) : Pair LevelSky LevelSky := Pair.pair s s
}

pub def level_sky_new (sun : Vec3) (tint : Vec3) (sky : Vec3) (ground : Vec3) (fog_near : F64) (fog_far : F64) : LevelSky :=
    { sun := sun, tint := tint, sky := sky, ground := ground, fog_near := fog_near, fog_far := fog_far,
      horizon := vec3 0.33 0.42 0.75, zenith := vec3 0.03 0.04 0.14, planet_dir := vec3 (0.0 - 0.6) 0.25 (0.0 - 0.75),
      planet_color := vec3 0.95 0.62 0.42, planet_size := 0.16 : LevelSky }

/// `s` with its space backdrop.
pub def sky_space (s : LevelSky) (horizon : Vec3) (zenith : Vec3) (planet_dir : Vec3) (planet_color : Vec3) (planet_size : F64) : LevelSky :=
    { s with horizon := horizon, zenith := zenith, planet_dir := planet_dir, planet_color := planet_color, planet_size := planet_size }

pub def sky_horizon (s : LevelSky) : Vec3 := s.horizon

pub def sky_zenith (s : LevelSky) : Vec3 := s.zenith

pub def sky_planet_dir (s : LevelSky) : Vec3 := s.planet_dir

pub def sky_planet_color (s : LevelSky) : Vec3 := s.planet_color

pub def sky_planet_size (s : LevelSky) : F64 := s.planet_size

pub def sky_sun (s : LevelSky) : Vec3 := s.sun

pub def sky_tint (s : LevelSky) : Vec3 := s.tint

pub def sky_sky (s : LevelSky) : Vec3 := s.sky

pub def sky_ground (s : LevelSky) : Vec3 := s.ground

pub def sky_fog_near (s : LevelSky) : F64 := s.fog_near

pub def sky_fog_far (s : LevelSky) : F64 := s.fog_far

/// Noon: the sun every level had before skies (high, warm, ahead of the
/// course), a cool sky above and a warm bounce from below.
pub def sky_noon : LevelSky :=
    level_sky_new (vec3 (0.0 - 0.35) 0.95 (0.0 - 0.55)) (vec3 1.0 0.96 0.88)
        (vec3 1.06 1.08 1.18) (vec3 0.78 0.72 0.62) 45.0 140.0

/// A hazard: a glowing bar shuttling between `at` and `to` (the movers'
/// timing, ping-pong). Touching it sends the player back to the last
/// checkpoint. `Copy`.
#[derive Copy Clone]
pub struct Hazard {
    at : Vec3,
    half : Vec3,
    to : Vec3
}

pub def hazard (x : F64) (y : F64) (z : F64) (hx : F64) (hy : F64) (hz : F64) (tx : F64) (ty : F64) (tz : F64) : Hazard :=
    { at := vec3 x y z, half := vec3 hx hy hz, to := vec3 tx ty tz : Hazard }

pub def hazard_at (h : Hazard) : Vec3 := h.at

pub def hazard_half (h : Hazard) : Vec3 := h.half

pub def hazard_to (h : Hazard) : Vec3 := h.to

/// A tutorial sign: a post at `at` whose card (`title`, `body`) opens when
/// the player comes near. One stands before every obstacle that needs a
/// new move. `Copy`.
pub struct Sign {
    at : Vec3,
    title : String,
    body : String
}

pub instance Copy Sign {
    def copy (s : Sign) : Pair Sign Sign := Pair.pair s s
}

pub def sign (x : F64) (y : F64) (z : F64) (title : String) (body : String) : Sign :=
    { at := vec3 x y z, title := title, body := body : Sign }

pub def sign_at (s : Sign) : Vec3 := s.at

pub def sign_title (s : Sign) : String := s.title

pub def sign_body (s : Sign) : String := s.body

// ── Planetoids, enemies, cannons, dynamic props ─────────────────────

/// A spherical planetoid and the gravity volume it installs. `Copy`.
#[derive Copy Clone]
pub struct Planet {
    centre : Vec3,
    radius : F64,
    surface_g : F64,
    field_radius : F64
}

pub def planet (c : Vec3) (radius : F64) (surface_g : F64) (field_radius : F64) : Planet :=
    { centre := c, radius := radius, surface_g := surface_g, field_radius := field_radius : Planet }

pub def planet_centre (p : Planet) : Vec3 := p.centre

pub def planet_radius (p : Planet) : F64 := p.radius

pub def planet_surface_g (p : Planet) : F64 := p.surface_g

pub def planet_field_radius (p : Planet) : F64 := p.field_radius

/// A point `distance` along `dir` from `centre` (the direction is
/// normalized, so level data can name a surface direction).
pub def surf (centre : Vec3) (distance : F64) (dir : Vec3) : Vec3 :=
    v3_add centre (v3_scale (v3_normalize dir) distance)

/// A point on planet `p`'s surface, `lift` above it, in direction `dir`.
pub def surf_of (p : Planet) (lift : F64) (dir : Vec3) : Vec3 :=
    surf p.centre (p.radius + lift) dir

/// An enemy's home and patrol axis on the local surface. `range` is the
/// half-length of the patrol, `speed` its walk, `chase` the sight radius.
#[derive Copy Clone]
pub struct EnemySpec {
    at : Vec3,
    axis : Vec3,
    range : F64,
    speed : F64,
    chase : F64,
    kind : I64
}

pub def enemy_spec (at : Vec3) (axis : Vec3) (range : F64) (speed : F64) (chase : F64)
    (kind : I64) : EnemySpec :=
    { at := at, axis := axis, range := range, speed := speed, chase := chase, kind := kind : EnemySpec }

pub def enemy_at (e : EnemySpec) : Vec3 := e.at

pub def enemy_axis (e : EnemySpec) : Vec3 := e.axis

pub def enemy_range (e : EnemySpec) : F64 := e.range

pub def enemy_speed (e : EnemySpec) : F64 := e.speed

pub def enemy_chase (e : EnemySpec) : F64 := e.chase

pub def enemy_kind (e : EnemySpec) : I64 := e.kind

/// A launcher: fire with a jump press within reach. `dir` is unit.
#[derive Copy Clone]
pub struct Cannon {
    at : Vec3,
    dir : Vec3,
    speed : F64
}

pub def cannon (at : Vec3) (dir : Vec3) (speed : F64) : Cannon :=
    { at := at, dir := dir, speed := speed : Cannon }

pub def cannon_at (c : Cannon) : Vec3 := c.at

pub def cannon_dir (c : Cannon) : Vec3 := c.dir

pub def cannon_speed (c : Cannon) : F64 := c.speed

/// A dynamic rigid-body prop (a barrel/crate) spawned with physics.
#[derive Copy Clone]
pub struct PropSpec {
    at : Vec3,
    half : Vec3,
    kind : I64
}

pub def prop (at : Vec3) (half : Vec3) (kind : I64) : PropSpec :=
    { at := at, half := half, kind := kind : PropSpec }

pub def prop_at (p : PropSpec) : Vec3 := p.at

pub def prop_half (p : PropSpec) : Vec3 := p.half

pub def prop_kind (p : PropSpec) : I64 := p.kind

/// A breakable crate: the surface point it stands on and its half extents
/// (both carried by the level file, so a crate can be sized in a scene).
pub struct BoxSpec {
    at : Vec3,
    half : Vec3
}

pub instance Copy BoxSpec {
    def copy (b : BoxSpec) : Pair BoxSpec BoxSpec := Pair.pair b b
}

pub def box_spec (at : Vec3) (half : Vec3) : BoxSpec := { at := at, half := half : BoxSpec }

pub def box_at (b : BoxSpec) : Vec3 := b.at

pub def box_extents (b : BoxSpec) : Vec3 := b.half

/// The crate's centre (its node transform's translation).
pub def box_center (b : BoxSpec) : Vec3 := v3_add b.at (vec3 0.0 b.half.y 0.0)

/// A whole level. `Copy` (identity: persistent lists). `climbs` are walls
/// (kept out of `plats` so the jump reachability tests never see them);
/// `boxes`, `switches` and `gates` are the puzzle props.
pub struct Level {
    name : String,
    plats : List Plat,
    climbs : List Plat,
    boxes : List BoxSpec,
    switches : List Switch,
    gates : List Gate,
    sparks : List Vec3,
    posts : List Vec3,
    goal : Vec3,
    start : Vec3,
    kill_y : F64,
    route : List Way,
    sky : LevelSky,
    hazards : List Hazard,
    signs : List Sign,
    planets : List Planet,
    enemies : List EnemySpec,
    cannons : List Cannon,
    props : List PropSpec,
    void_fall : Bool
}

pub instance Copy Level {
    def copy (l : Level) : Pair Level Level := Pair.pair l l
}

pub def level_name (l : Level) : String := l.name

pub def level_plats (l : Level) : List Plat := l.plats

pub def level_climbs (l : Level) : List Plat := l.climbs

pub def level_boxes (l : Level) : List BoxSpec := l.boxes

pub def level_switches (l : Level) : List Switch := l.switches

pub def level_gates (l : Level) : List Gate := l.gates

pub def level_sparks (l : Level) : List Vec3 := l.sparks

pub def level_posts (l : Level) : List Vec3 := l.posts

pub def level_goal (l : Level) : Vec3 := l.goal

pub def level_start (l : Level) : Vec3 := l.start

pub def level_kill_y (l : Level) : F64 := l.kill_y

pub def level_route (l : Level) : List Way := l.route

pub def level_spark_count (l : Level) : I64 := List.length l.sparks

pub def level_sky (l : Level) : LevelSky := l.sky

pub def level_hazards (l : Level) : List Hazard := l.hazards

pub def level_signs (l : Level) : List Sign := l.signs

pub def level_planets (l : Level) : List Planet := l.planets

pub def level_enemies (l : Level) : List EnemySpec := l.enemies

pub def level_cannons (l : Level) : List Cannon := l.cannons

pub def level_props (l : Level) : List PropSpec := l.props

pub def level_void_fall (l : Level) : Bool := l.void_fall

/// The gravity volumes a level installs (the flat levels have none).
pub def level_gravity_sources (l : Level) : List GravitySource :=
    List.map (fn (p : Planet) => gravity_planet p.centre p.radius p.surface_g p.field_radius) l.planets

/// The local up at `p`: opposite the level's gravity field, or `+y` when the
/// field is zero (a flat level or the empty space between planetoids).
pub def level_up_at (l : Level) (p : Vec3) : Vec3 :=
    match (gravity_at_sources (level_gravity_sources l) p) {
        Pair.pair dir0 m =>
            let dir : Vec3 := dir0 in
            if m < 0.000001 then v3_up else v3_neg dir
    }

pub def level_with_world (l : Level) (planets : List Planet) (enemies : List EnemySpec)
    (cannons : List Cannon) (props : List PropSpec) (void_fall : Bool) : Level :=
    { l with planets := planets, enemies := enemies, cannons := cannons, props := props,
             void_fall := void_fall }

/// `lv` with hazard bars and tutorial signs.
pub def level_obstacles (lv : Level) (hazards : List Hazard) (signs : List Sign) : Level :=
    { lv with hazards := hazards, signs := signs }

/// `lv` under another sky.
pub def level_with_sky (lv : Level) (s : LevelSky) : Level := { lv with sky := s }

/// `lv` with a different platform list (a generator lays platforms out once
/// the planets — and so the local up — are known).
pub def level_with_plats (lv : Level) (ps : List Plat) : Level := { lv with plats := ps }

/// The box every platform (at both ends of a mover's path), wall, goal and
/// the start fit in, as `(lo, hi)`. The level's shadow box is fitted to it.
pub def level_bounds (l : Level) : Pair Vec3 Vec3 :=
    let b0 : Pair Vec3 Vec3 := Pair.pair (l.start) (l.start) in
    let b1 : Pair Vec3 Vec3 := grow_point b0 l.goal in
    grow_planets (grow_hazards (grow_plats (grow_plats b1 l.plats) l.climbs) l.hazards) l.planets

#[terminating hs]
def grow_hazards (b : Pair Vec3 Vec3) (hs : List Hazard) : Pair Vec3 Vec3 :=
    match hs {
        List.empty => b,
        List.cons h rest => grow_hazards (grow_box (grow_box b h.at h.half) h.to h.half) rest
    }

#[terminating ps]
def grow_planets (b : Pair Vec3 Vec3) (ps : List Planet) : Pair Vec3 Vec3 :=
    match ps {
        List.empty => b,
        List.cons p rest =>
            let r : Vec3 := vec3 p.radius p.radius p.radius in
            grow_planets (grow_box b p.centre r) rest
    }

def grow_point (b : Pair Vec3 Vec3) (p : Vec3) : Pair Vec3 Vec3 :=
    match b {
        Pair.pair lo0 hi0 =>
            let lo : Vec3 := lo0 in
            let hi : Vec3 := hi0 in
            Pair.pair (vec3 (min2 lo.x p.x) (min2 lo.y p.y) (min2 lo.z p.z))
                      (vec3 (max2 hi.x p.x) (max2 hi.y p.y) (max2 hi.z p.z))
    }

def min2 (a : F64) (b : F64) : F64 := if a < b then a else b

def max2 (a : F64) (b : F64) : F64 := if a > b then a else b

def grow_box (b : Pair Vec3 Vec3) (c : Vec3) (h : Vec3) : Pair Vec3 Vec3 :=
    grow_point (grow_point b (vec3 (c.x - h.x) (c.y - h.y) (c.z - h.z))) (vec3 (c.x + h.x) (c.y + h.y) (c.z + h.z))

#[terminating ps]
def grow_plats (b : Pair Vec3 Vec3) (ps : List Plat) : Pair Vec3 Vec3 :=
    match ps {
        List.empty => b,
        List.cons p rest =>
            let b1 : Pair Vec3 Vec3 := grow_box b p.center (plat_world_half p) in
            let b2 : Pair Vec3 Vec3 := if p.moves then grow_box b1 p.to (plat_world_half p) else b1 in
            grow_plats b2 rest
    }

pub def level_new (name : String) (plats : List Plat) (sparks : List Vec3) (posts : List Vec3) (goal : Vec3)
    (start : Vec3) (kill_y : F64) (route : List Way) : Level :=
    { name := name, plats := plats, climbs := List.empty, boxes := List.empty,
      switches := List.empty, gates := List.empty, sparks := sparks, posts := posts, goal := goal,
      start := start, kill_y := kill_y, route := route, sky := sky_noon,
      hazards := List.empty, signs := List.empty,
      planets := List.empty, enemies := List.empty, cannons := List.empty, props := List.empty,
      void_fall := false
      : Level }

/// `lv` with puzzle props: climb walls, breakable boxes, switches and the
/// gates they open.
pub def level_puzzles (lv : Level) (climbs : List Plat) (boxes : List BoxSpec)
    (switches : List Switch) (gates : List Gate) : Level :=
    { name := lv.name, plats := lv.plats, climbs := climbs, boxes := boxes,
      switches := switches, gates := gates, sparks := lv.sparks, posts := lv.posts,
      goal := lv.goal, start := lv.start, kill_y := lv.kill_y, route := lv.route, sky := lv.sky,
      hazards := lv.hazards, signs := lv.signs, planets := lv.planets, enemies := lv.enemies,
      cannons := lv.cannons, props := lv.props, void_fall := lv.void_fall
      : Level }

pub def way (x : F64) (y : F64) (z : F64) (act : I64) : Way := { at := vec3 x y z, act := act : Way }

pub def n (x : F64) : F64 := 0.0 - x

// ── Skyway ──────────────────────────────────────────────────────────

/// Platform tops: start 0, stairs 0.6 / 1.2 / 1.8, then 1.8 to the first
/// checkpoint, the climb 2.4 / 3.0 / 3.6, 3.6 to the second checkpoint,
/// and 5.0 for the ledge and the goal.
def skyway_plats : List Plat :=
    [ plat 0.0 (n 0.5) 0.0 3.0 0.5 3.0 kind_grass,          // start island, z -3..3
      plat 0.0 0.1 (n 4.0) 1.5 0.5 1.0 kind_stone,          // stair, top 0.6
      plat 0.0 0.7 (n 6.0) 1.5 0.5 1.0 kind_stone,          // stair, top 1.2
      plat 0.0 1.3 (n 8.0) 1.5 0.5 1.0 kind_stone,          // stair, top 1.8, z -9..-7
      plat 0.0 1.3 (n 12.0) 1.5 0.5 1.5 kind_grass,         // after a 1.5 gap, z -13.5..-10.5
      plat 0.0 1.55 (n 17.5) 0.45 0.25 3.0 kind_wood,       // bridge, z -20.5..-14.5
      plat 0.0 1.3 (n 23.5) 2.5 0.5 2.5 kind_grass,         // checkpoint 1, z -26..-21
      plat (n 1.3) 1.9 (n 29.0) 1.2 0.5 1.2 kind_stone,     // climb, top 2.4, z -30.2..-27.8
      plat (n 2.15) 2.5 (n 32.5) 1.2 0.5 1.2 kind_stone,    // climb, top 3.0
      plat (n 3.0) 3.1 (n 36.0) 1.2 0.5 1.2 kind_stone,     // climb, top 3.6, z -37.2..-34.8
      plat (n 3.0) 3.1 (n 44.3) 1.5 0.5 1.5 kind_grass,     // past the 5.6 dash gap, z -45.8..-42.8
      plat (n 3.0) 3.1 (n 50.5) 2.5 0.5 2.5 kind_grass,     // checkpoint 2, z -53..-48
      plat (n 3.0) 4.5 (n 56.5) 2.0 0.5 1.5 kind_stone,     // high ledge, top 5.0, z -58..-55
      plat (n 3.0) 4.5 (n 62.5) 2.5 0.5 2.5 kind_grass,    // old goal, z -65..-60
      plat (n 3.0) 4.5 (n 68.5) 1.2 0.5 1.2 kind_crumble,  // crumbling run, z -69.7..-67.3
      plat (n 3.0) 4.5 (n 73.5) 1.2 0.5 1.2 kind_crumble,  // z -74.7..-72.3
      plat (n 3.0) 4.5 (n 78.5) 1.2 0.5 1.2 kind_crumble,  // z -79.7..-77.3
      plat (n 3.0) 4.5 (n 84.5) 2.0 0.5 2.0 kind_grass,    // z -86.5..-82.5
      plat (n 3.0) 5.1 (n 91.5) 2.5 0.5 2.5 kind_gold ]    // goal, top 5.6, z -94..-89

/// Sparks at platform top + 0.7: the height of Mo's body.
def skyway_sparks : List Vec3 :=
    [ vec3 0.0 0.7 (n 0.5), vec3 0.0 0.7 (n 2.0),
      vec3 0.0 1.3 (n 4.0), vec3 0.0 1.9 (n 6.0), vec3 0.0 2.5 (n 8.0),
      vec3 0.0 2.5 (n 12.0),
      vec3 0.0 2.5 (n 15.5), vec3 0.0 2.5 (n 17.5), vec3 0.0 2.5 (n 19.5),
      vec3 0.0 2.5 (n 22.0), vec3 0.0 2.5 (n 25.0),
      vec3 (n 1.3) 3.1 (n 29.0), vec3 (n 2.15) 3.7 (n 32.5), vec3 (n 3.0) 4.3 (n 36.0),
      vec3 (n 3.0) 4.3 (n 43.6), vec3 (n 3.0) 4.3 (n 45.0),
      vec3 (n 3.0) 4.3 (n 50.5),
      vec3 (n 3.0) 5.7 (n 56.5),
      vec3 (n 3.0) 5.7 (n 61.0), vec3 (n 3.0) 5.7 (n 63.5),
      vec3 (n 3.0) 5.7 (n 68.5), vec3 (n 3.0) 5.7 (n 73.5), vec3 (n 3.0) 5.7 (n 78.5),
      vec3 (n 3.0) 5.7 (n 84.5), vec3 (n 3.0) 6.3 (n 91.5) ]

/// The two checkpoint platforms' centres (on their tops). A checkpoint is
/// a trigger across the platform there; its post stands to one side.
def skyway_posts : List Vec3 := [vec3 0.0 1.8 (n 23.5), vec3 (n 3.0) 3.6 (n 50.5)]

/// Landing spots in order; the autopilot jumps edges and steps on its own.
def skyway_route : List Way :=
    [ way 0.0 0.6 (n 4.0) act_walk,
      way 0.0 1.2 (n 6.0) act_walk,
      way 0.0 1.8 (n 8.0) act_walk,
      way 0.0 1.8 (n 12.0) act_walk,
      way 0.0 1.8 (n 17.5) act_walk,
      way 0.0 1.8 (n 23.5) act_walk,
      way (n 1.3) 2.4 (n 29.0) act_walk,
      way (n 2.15) 3.0 (n 32.5) act_walk,
      way (n 3.0) 3.6 (n 36.0) act_walk,
      way (n 3.0) 3.6 (n 44.3) act_dash,
      way (n 3.0) 3.6 (n 50.5) act_walk,
      way (n 3.0) 5.0 (n 56.5) act_walk,
      way (n 3.0) 5.0 (n 62.5) act_walk,
      way (n 3.0) 5.0 (n 68.5) act_walk,
      way (n 3.0) 5.0 (n 73.5) act_walk,
      way (n 3.0) 5.0 (n 78.5) act_walk,
      way (n 3.0) 5.0 (n 84.5) act_walk,
      way (n 3.0) 5.6 (n 91.5) act_walk ]

/// The Skyway's signs: jumping at the start, the air dash before its gap,
/// crumbling ground before the last run.
def skyway_signs : List Sign :=
    [ sign 1.6 0.0 (n 1.0) "Jump" "Press JUMP (Space) to jump; hold it for a higher jump. Walk with the stick (WASD); tilt it further to run, or switch RUN on.",
      sign (n 4.1) 3.6 (n 35.6) "Air dash" "This gap is too far to jump. Jump, then press DASH (Shift) in the air to fly further. One dash per jump.",
      sign (n 1.2) 5.0 (n 63.6) "Crumbling ground" "Sandy platforms fall a moment after you land on them, and come back a few seconds later. Keep moving: jump on as soon as you touch down." ]

/// The Skyway: Mo starts on the island facing -z.
pub def skyway : Level :=
    level_obstacles
        (level_new "Skyway" skyway_plats skyway_sparks skyway_posts (vec3 (n 3.0) 5.6 (n 91.5)) (vec3 0.0 0.0 1.5)
                   (n 8.0) skyway_route)
        List.empty skyway_signs

/// A three-platform level for quick tests: walk, jump a 1.5 gap, step up a
/// 0.6 rise with a jump, reach the goal. One spark on the way.
pub def tiny_level : Level :=
    level_new "Tiny"
        [ plat 0.0 (n 0.5) 0.0 2.0 0.5 2.0 kind_grass,
          plat 0.0 (n 0.5) (n 5.5) 1.5 0.5 1.5 kind_grass,
          plat 0.0 0.1 (n 10.0) 1.5 0.5 1.5 kind_gold ]
        [vec3 0.0 0.7 (n 5.5)]
        []
        (vec3 0.0 0.6 (n 10.0))
        (vec3 0.0 0.0 1.0)
        (n 8.0)
        [ way 0.0 0.0 (n 5.5) act_walk,
          way 0.0 0.6 (n 10.0) act_walk ]
