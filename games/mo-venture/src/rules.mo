// Mo Venture: the rules. Sparks are collected on touch, checkpoints move
// the respawn point forward, falling below the level sends Mo back to the
// last checkpoint, and touching the goal wins. The HUD shows the count,
// the clock, the falls and a message.
//
// What Mo touches comes from forge-collide's `overlap` with Mo's own
// capsule, so a trigger counts the frame Mo's body reaches it.

use std::derive {}
use std::list {List.filter}
use init::copy {Copy}
use init::id {Id}
use forge_core::ecs {World, Entity, Spawned, spawn, despawn, insert_component, remove_component, get_component_named, entity_id}
use forge_core::query {query_entities}
use forge_core::world_m {WorldM, WorldM.modify}
use forge_math {Vec3, vec3, v3_up, v3_scale, v3_add, v3_sub, v3_dot, v3_length, f64_abs, f64_max, f64_sin}
use forge_scene {NodeTransform, transform_new, transform_name, entity_transform, despawn_tree}
use forge_schedule {world_time, time_delta}
use forge_render {set_mesh}
use forge_collide {
    Scene, Pose, pose_at, pose_new, collision_scene, overlap, layer_all, collider_name, shape_sphere,
    shape_box, collider, set_collider
}
use forge_animate {Easing, TweenEnd, set_tween, tween_scale, tween_then}
use forge_app {hud_set}
use init::shared {Shared}
use init::clone {Clone}
use lib::sound {world_sound}
use lib::level {
    Level, Switch, Gate, switch_gate, gate_pos, gate_half, gate_id, Sign, sign_at, sign_title, sign_body,
    level_up_at, level_sparks, level_kill_y, level_void_fall, Cannon, cannon_at, cannon_dir, cannon_speed
}
use lib::look {
    Post, post_name, spark_name, spark_index_name, goal_name, box_name, switch_name, gate_name, crate_half,
    hazard_name, Crumble, crumble_name, sign_name, cannon_name
}
use lib::mo {
    Intent, MoState, find_mo, mo_position, place_mo, place_mo_up, set_mo, mo_rest_for, mo_rest_up_for,
    mo_shape, mo_facing, mo_vel, mo_up, mo_since_ground, entity_mo, look_quat, sample_gravity,
    mo_ability, mo_ability_age, mo_grounded, mo_hero, mo_with_ability, mo_footing,
    mo_launch, world_intent
}
use lib::enemy {enemy_name}
use lib::hero {ability_none, ability_spin, ability_slam}
use lib::tune {Tune, tune}

// ── State ───────────────────────────────────────────────────────────

pub def msg_none : I64 := 0

pub def msg_checkpoint : I64 := 1

pub def msg_goal : I64 := 2

/// The run so far. `Copy`.
pub struct GameState {
    sparks : I64,
    total : I64,
    falls : I64,
    time : F64,
    respawn : Vec3,
    respawn_up : Vec3,
    checkpoint : I64,
    won : Bool,
    kill_y : F64,
    void : Bool,
    message : I64,
    message_age : F64,
    /// The level indices of sparks collected on this attempt, and those
    /// collected up to the last checkpoint (what a replay keeps).
    collected : List I64,
    kept : List I64,
    /// A death has happened; the game's replay system restarts the section.
    reset : Bool
}

pub instance Copy GameState {
    def copy (g : GameState) : Pair GameState GameState := Pair.pair g g
}

pub def game_new (lv : Level) : GameState :=
    let up : Vec3 := level_up_at lv lv.start in
    { sparks := 0, total := List.length lv.sparks, falls := 0, time := 0.0,
      respawn := v3_add lv.start (v3_scale up 0.71), respawn_up := up,
      checkpoint := 0, won := false, kill_y := lv.kill_y, void := level_void_fall lv,
      message := msg_none, message_age := 0.0,
      collected := List.empty, kept := List.empty, reset := false : GameState }

pub def game_sparks (g : GameState) : I64 := g.sparks

pub def game_total (g : GameState) : I64 := g.total

pub def game_falls (g : GameState) : I64 := g.falls

pub def game_time (g : GameState) : F64 := g.time

pub def game_won (g : GameState) : Bool := g.won

pub def game_checkpoint (g : GameState) : I64 := g.checkpoint

pub def game_respawn (g : GameState) : Vec3 := g.respawn

pub def game_respawn_up (g : GameState) : Vec3 := g.respawn_up

/// Seconds since the last message (a checkpoint, the goal) was set.
pub def game_message_age (g : GameState) : F64 := g.message_age

/// The spark indices collected on this attempt, and those kept at the last
/// checkpoint.
pub def game_collected (g : GameState) : List I64 := g.collected

pub def game_kept (g : GameState) : List I64 := g.kept

/// A death asked for a replay of the section.
pub def game_reset (g : GameState) : Bool := g.reset

/// The run state after a replay: the timer, falls, checkpoint and
/// pre-checkpoint sparks survive; sparks collected since come back, and the
/// level's counters restart.
pub def game_replay (g : GameState) (lv : Level) (falls : I64) : GameState :=
    { g with sparks := List.length g.kept, total := List.length (level_sparks lv), falls := falls,
             collected := g.kept, reset := false, won := false,
             kill_y := level_kill_y lv, void := level_void_fall lv,
             message := msg_none, message_age := 0.0 }

def as_i64 (v : Any) : I64 := match v { Any.any x => let n : I64 := x in n }

def in_indices (i : I64) (xs : List I64) : Bool :=
    match xs {
        List.empty => false,
        List.cons x rest => x == i || in_indices i rest
    }

/// After a replay respawned the level, despawn the sparks that were already
/// collected before the checkpoint. `despawn_tree`, not `despawn`: a spark's
/// model parts are children, and a plain despawn would leave them drawing.
#[terminating es]
def restore_go (world : World) (es : List Entity) (kept : Shared (List I64)) : World :=
    match es {
        List.empty => world,
        List.cons e rest =>
            match get_component_named world e spark_index_name {
                Option.some v0 =>
                    let i : I64 := as_i64 v0 in
                    if Shared.read kept (fn (xs : List I64) => in_indices i xs)
                    then restore_go (despawn_tree world e) rest kept
                    else restore_go world rest kept,
                Option.none => restore_go world rest kept
            }
    }

pub def restore_collected (world : World) (kept : List I64) : World :=
    restore_go world (query_entities world [spark_name] []) (Shared.of kept)

/// Light the checkpoint flags up to (and including) `upto`, after a replay.
#[terminating es]
def light_posts_go (world : World) (es : List Entity) (upto : I64) : World :=
    match es {
        List.empty => world,
        List.cons e rest =>
            match get_component_named world e post_name {
                Option.some v0 =>
                    let post : Post := as_post v0 in
                    if post.index <= upto then light_posts_go (set_mesh world post.flag post.lit) rest upto
                    else light_posts_go world rest upto,
                Option.none => light_posts_go world rest upto
            }
    }

pub def light_posts (world : World) (upto : I64) : World :=
    light_posts_go world (query_entities world [post_name] []) upto

def with_sparks (g : GameState) (n : I64) : GameState :=
    { g with sparks := n }

/// A checkpoint reached: everything collected so far is kept on a replay.
def with_checkpoint (g : GameState) (i : I64) (p : Vec3) (up : Vec3) : GameState :=
    { g with respawn := p, respawn_up := up, checkpoint := i, kept := g.collected,
             message := msg_checkpoint, message_age := 0.0 }

def with_won (g : GameState) : GameState :=
    { g with won := true, message := msg_goal, message_age := 0.0 }

def with_fall (g : GameState) : GameState :=
    { g with falls := g.falls + 1 }

/// The clock runs until the goal; a checkpoint message fades after 2 s.
def tick (g : GameState) (dt : F64) : GameState :=
    let age : F64 := g.message_age + dt in
    let msg : I64 := if g.message == msg_checkpoint && age > 2.0 then msg_none else g.message in
    { g with time := (if g.won then g.time else g.time + dt), message := msg, message_age := age }

pub def game_name : String := "mo.game"

/// Once the goal has ended the level the play systems stop (so nothing would
/// age the win message). Keep its age running: the autopilot's pause before
/// the next level reads it, and the page shows the finish card meanwhile.
pub def world_age_finished (world : World) : World :=
    match world_game_opt world {
        Option.some g0 =>
            let g : GameState := g0 in
            if game_won g then world_set_game world (tick g (time_delta (world_time world))) else world,
        Option.none => world
    }

def as_game (v : Any) : GameState :=
    match v { Any.any x => let g : GameState := x in g }

pub def world_game_opt (world : World) : Option GameState :=
    match List.first (query_entities world [game_name] []) {
        Option.some e =>
            match get_component_named world e game_name {
                Option.some v => Option.some (as_game v),
                Option.none => Option.none
            },
        Option.none => Option.none
    }

pub def world_set_game (world : World) (g : GameState) : World :=
    match List.first (query_entities world [game_name] []) {
        Option.some e => insert_component world e game_name (Any.any g),
        Option.none =>
            let s : Spawned := spawn world [Pair.pair game_name (Any.any g)] in
            s.world
    }

/// The world without a run state (a new level starts a fresh one).
pub def world_clear_game (world : World) : World :=
    match List.first (query_entities world [game_name] []) {
        Option.some e => despawn world e,
        Option.none => world
    }

// ── Touches ─────────────────────────────────────────────────────────

/// The world and game state threaded through the touched entities. `Copy`.
struct Play {
    world : World,
    game : GameState
}

instance Copy Play {
    def copy (p : Play) : Pair Play Play := Pair.pair p p
}

def as_post (v : Any) : Post :=
    match v { Any.any x => let p : Post := x in p }

def reach_post (p : Play) (post : Post) : Play :=
    if post.index > p.game.checkpoint
    then { world := world_sound (set_mesh p.world post.flag post.lit) "checkpoint",
           game := with_checkpoint p.game post.index post.respawn post.up : Play }
    else p

def has_named (world : World) (e : Entity) (name : String) : Bool :=
    match get_component_named world e name {
        Option.some _ => true,
        Option.none => false
    }

/// A collected spark pops: no longer a spark or a trigger, it swells and
/// is despawned at the end of its tween.
def pop_spark (world : World) (e : Entity) : World :=
    let w1 : World := remove_component (remove_component world e spark_name) e collider_name in
    set_tween w1 e (tween_then (tween_scale (vec3 0.32 0.32 0.32) (vec3 0.85 0.85 0.85) 0.22 Easing.quad_out)
                                TweenEnd.end_despawn)

def touch (p : Play) (e : Entity) : Play :=
    if has_named p.world e spark_name
    then
        let idx : I64 :=
            match get_component_named p.world e spark_index_name {
                Option.some v => as_i64 v,
                Option.none => 0 - 1
            } in
        let g : GameState := p.game in
        { world := world_sound (pop_spark p.world e) "spark",
          game := { g with sparks := g.sparks + 1, collected := List.cons idx g.collected } : Play }
    else if has_named p.world e goal_name
    then (if p.game.won then p else { world := world_sound p.world "goal", game := with_won p.game : Play })
    else
        match get_component_named p.world e post_name {
            Option.some v => reach_post p (as_post v),
            Option.none => p
        }

#[terminating es]
def touch_all (p : Play) (es : List Entity) : Play :=
    match es {
        List.empty => p,
        List.cons e rest => touch_all (touch p e) rest
    }

// ── Abilities: slam, spin, boxes, gates ─────────────────────────────

/// The scale a box or gate is drawn at.
def gate_scale (g : Gate) : Vec3 := v3_scale (gate_half g) 2.0

/// A broken box pops like a spark (it shrinks away and is despawned). The
/// tween starts from the crate's own scale, which the level file set.
def break_box (world : World) (e : Entity) : World :=
    let w1 : World := world_sound (remove_component (remove_component world e box_name) e collider_name) "crate_break" in
    let from : Vec3 :=
        match entity_transform w1 e {
            Option.some t0 =>
                let t : NodeTransform := t0 in
                t.scale,
            Option.none => v3_scale crate_half 2.0
        } in
    set_tween w1 e (tween_then (tween_scale from (vec3 0.05 0.05 0.05) 0.18 Easing.quad_out)
                                   TweenEnd.end_despawn)

/// An opened gate sinks away the same way.
def open_gate (world : World) (e : Entity) (g : Gate) : World :=
    let w1 : World := world_sound (remove_component (remove_component world e gate_name) e collider_name) "gate_open" in
    set_tween w1 e (tween_then (tween_scale (gate_scale g) (vec3 0.02 0.02 0.02) 0.3 Easing.quad_in)
                                  TweenEnd.end_despawn)

#[terminating es]
def break_boxes (world : World) (es : List Entity) : World :=
    match es {
        List.empty => world,
        List.cons e rest =>
            if has_named world e box_name then break_boxes (break_box world e) rest
            else break_boxes world rest
    }

#[terminating es]
def open_matching (world : World) (id : I64) (es : List Entity) : World :=
    match es {
        List.empty => world,
        List.cons e rest =>
            match get_component_named world e gate_name {
                Option.some v0 =>
                    let g : Gate := match v0 { Any.any x => let g0 : Gate := x in g0 } in
                    if gate_id g == id then open_matching (open_gate world e g) id rest
                    else open_matching world id rest,
                Option.none => open_matching world id rest
            }
    }

/// Every switch the spin is touching opens its gates.
#[terminating es]
def trip_switches (world : World) (es : List Entity) : World :=
    match es {
        List.empty => world,
        List.cons e rest =>
            match get_component_named world e switch_name {
                Option.some v0 =>
                    let sw : Switch := match v0 { Any.any x => let s0 : Switch := x in s0 } in
                    let w1 : World := open_matching world (switch_gate sw) (query_entities world [gate_name] []) in
                    trip_switches w1 rest,
                Option.none => trip_switches world rest
            }
    }

/// The controlled Mo's ability, applied to the world. A slam landing
/// breaks the boxes around the feet; a spin trips the switches in reach.
/// (The companion never uses abilities; the AI does not press X.)
def abilities (t : Tune) (sc : Scene) (world : World) (mo : Entity) (pos : Vec3) : World :=
    let s : MoState := entity_mo world mo in
    let a : I64 := mo_ability s in
    if a == ability_slam && mo_grounded s
    then
        let hits : List Entity := overlap sc (shape_sphere t.slam_radius) (pose_at pos) layer_all (Option.some mo) in
        let w1 : World := break_boxes (world_sound world "slam") hits in
        set_mo w1 mo (mo_with_ability (entity_mo w1 mo) ability_none 0.0)
    else if a == ability_spin && mo_ability_age s <= t.spin_time
    then
        let hits : List Entity := overlap sc (shape_sphere t.spin_radius) (pose_at pos) layer_all (Option.some mo) in
        trip_switches world hits
    else world

/// Below the level: back to the respawn point, at rest, as the same hero.
def fall_check (p : Play) (mo : Entity) (pos : Vec3) : Play :=
    let s : MoState := entity_mo p.world mo in
    let adrift : Bool :=
        match (sample_gravity p.world pos) {
            Pair.pair _ m => p.game.void && m < 0.000001 && mo_since_ground s > tune.void_grace
        } in
    if pos.y < p.game.kill_y || adrift then respawn p mo "fall" else p

/// A death asks for a replay of the section from the checkpoint (the game's
/// replay system respawns the level, restores the checkpoint state and puts
/// Mo back). It counts as a fall. `why` is the sound ("fall" off the level,
/// "zap" from a hazard).
def respawn (p : Play) (mo : Entity) (why : String) : Play :=
    let g : GameState := p.game in
    { world := world_sound p.world why,
      game := { g with falls := g.falls + 1, reset := true, message := msg_none, message_age := 0.0 } : Play }

/// Defeat every enemy in `es` (a slam, spin or stomp landed). The debris
/// system is a later milestone; for now the enemy pops with the crate sound.
#[terminating es]
def defeat_enemies (world : World) (es : List Entity) : World :=
    match es {
        List.empty => world,
        List.cons e rest => defeat_enemies (world_sound (despawn_tree world e) "crate_break") rest
    }

// ── Cannons ─────────────────────────────────────────────────────────

def as_cannon (v : Any) : Cannon :=
    match v { Any.any x => let c : Cannon := x in c }

/// The cannon whose pad is within reach of `pos`, if any.
def cannon_near (world : World) (pos : Vec3) : Option Cannon :=
    match List.first (query_entities world [cannon_name] []) {
        Option.none => Option.none,
        Option.some e =>
            match get_component_named world e cannon_name {
                Option.none => Option.none,
                Option.some v =>
                    let c : Cannon := as_cannon v in
                    if v3_length (v3_sub pos (cannon_at c)) < 1.6
                    then Option.some c else Option.none
            }
    }

/// A jump press on a cannon pad launches Mo along the cannon's direction for
/// `launch_lock` seconds. Firing keeps the current position and up.
pub def cannon_step (world : World) : World :=
    let i : Intent := world_intent world in
    if Bool.not i.jump_pressed then world
    else
        match find_mo world {
            Option.none => world,
            Option.some mo0 =>
                let mo : Entity := mo0 in
                let pos : Vec3 := mo_position world mo in
                match cannon_near world pos {
                    Option.none => world,
                    Option.some c0 =>
                        let c : Cannon := c0 in
                        let s : MoState := entity_mo world mo in
                        let v : Vec3 := v3_scale (cannon_dir c) (cannon_speed c) in
                        world_sound (set_mo world mo (mo_launch s v)) "dash"
                }
        }

/// Did the player touch a hazard bar this frame?
def touched_hazard (world : World) (es : List Entity) : Bool :=
    match es {
        List.empty => false,
        List.cons e rest => has_named world e hazard_name || touched_hazard world rest
    }

/// The level's kill height (the companion's leash reads it).
pub def game_kill_y (g : GameState) : F64 := g.kill_y

// ── HUD ─────────────────────────────────────────────────────────────

/// `floor y` for 0 <= y < 2^31, by binary digits (no F64 -> I64 in `init`).
#[partial]
def trunc_go (y : F64) (p : F64) (pi : I64) (acc : I64) : I64 :=
    if pi == 0 then acc
    else if y >= p then trunc_go (y - p) (p * 0.5) (I64.div pi 2) (acc + pi)
    else trunc_go y (p * 0.5) (I64.div pi 2) acc

pub def trunc_i64 (y : F64) : I64 := if y <= 0.0 then 0 else trunc_go y 1073741824.0 1073741824 0

def pad2 (n : I64) : String := if n < 10 then String.concat "0" (I64.to_string n) else I64.to_string n

/// `x` with one decimal ("12.3").
pub def fmt1 (x : F64) : String :=
    let t : I64 := trunc_i64 (f64_abs x * 10.0 + 0.5) in
    let body : String := String.concat (I64.to_string (I64.div t 10)) (String.concat "." (I64.to_string (I64.rem t 10))) in
    if x < 0.0 && t > 0 then String.concat "-" body else body

/// `x` with two decimals ("-3.05").
pub def fmt2 (x : F64) : String :=
    let t : I64 := trunc_i64 (f64_abs x * 100.0 + 0.5) in
    let body : String := String.concat (I64.to_string (I64.div t 100)) (String.concat "." (pad2 (I64.rem t 100))) in
    if x < 0.0 && t > 0 then String.concat "-" body else body

def message_text (m : I64) : String :=
    if m == msg_goal then "Goal!" else if m == msg_checkpoint then "Checkpoint!" else ""

/// The finish card's stars: one for reaching the goal, one for every spark,
/// one for reaching it without a fall.
pub def stars_for (sparks : I64) (total : I64) (falls : I64) : I64 :=
    let all : Bool := total > 0 && sparks >= total in
    let clean : Bool := falls == 0 in
    1 + (if all then 1 else 0) + (if clean then 1 else 0)

def show (world : World) (lv : Level) (g : GameState) (pos : Vec3) : World :=
    let w1 : World := hud_set world "sparks" (String.concat (I64.to_string g.sparks) (String.concat "/" (I64.to_string g.total))) in
    let w2 : World := hud_set w1 "time" (fmt1 g.time) in
    let w3 : World := hud_set w2 "falls" (I64.to_string g.falls) in
    let w4 : World := hud_set w3 "message" (message_text g.message) in
    let w5 : World := hud_set w4 "pos"
        (String.concat (fmt2 pos.x) (String.concat " " (String.concat (fmt2 pos.y) (String.concat " " (fmt2 pos.z))))) in
    let has_planets : Bool :=
        match lv.planets { List.empty => false, List.cons _ _ => true } in
    let gravity : String :=
        if Bool.not has_planets then ""
        else
            match (sample_gravity world pos) {
                Pair.pair _ m0 =>
                    let m : F64 := m0 in
                    if m < 0.000001 then "0.0g free fall"
                    else String.concat (fmt1 (m / tune.gravity)) "g"
            } in
    hud_set w5 "gravity" gravity

// ── The system ──────────────────────────────────────────────────────

def rules_for (lv : Level) (sc : Scene) (world : World) (g0 : GameState) (mo : Entity) : World :=
    let pos : Vec3 := mo_position world mo in
    let s0 : MoState := entity_mo world mo in
    let mo_pose : Pose := pose_new pos (look_quat (mo_up s0) (mo_facing s0)) in
    let touched : List Entity := overlap sc mo_shape mo_pose layer_all (Option.some mo) in
    let st : Shared (List Entity) := Shared.of touched in
    let enemies : List Entity :=
        Shared.read st (fn (ts : List Entity) => List.filter (fn e => has_named world e enemy_name) ts) in
    match Clone.clone enemies {
        Pair.pair enemies1 enemies2 =>
            let enemy_hit : Bool := List.length enemies1 > 0 in
            let can_beat : Bool :=
                mo_ability s0 == ability_slam || mo_ability s0 == ability_spin
                    || v3_dot (mo_vel s0) (mo_up s0) < (0.0 - tune.stomp_speed) in
            let w0 : World := if can_beat && enemy_hit then defeat_enemies world enemies2 else world in
            let p0 : Play :=
                Shared.read st (fn (ts : List Entity) =>
                    touch_all { world := w0, game := tick g0 (time_delta (world_time world)) : Play } ts) in
            let zapped : Bool :=
                (enemy_hit && Bool.not can_beat)
                    || Shared.read st (fn (ts : List Entity) => touched_hazard p0.world ts) in
            let p1 : Play := if zapped then respawn p0 mo "zap" else p0 in
            let w1 : World := abilities tune sc p1.world mo pos in
            let p2 : Play := (if zapped then { world := w1, game := p1.game : Play } else fall_check { world := w1, game := p1.game : Play } mo pos) in
            show (world_set_game p2.world p2.game) lv p2.game (mo_position p2.world mo)
    }

/// One frame of rules for level `lv` (its state is created on first use).
pub def rules_step (lv : Level) (world : World) : World := rules_step_in lv (collision_scene world) world

/// `rules_step` against a scene the caller already built (triggers, crates
/// and switches do not move during a frame's moves, so the scene built for
/// the moves serves).
pub def rules_step_in (lv : Level) (sc : Scene) (world : World) : World :=
    let g0 : GameState := match world_game_opt world {
        Option.some g => g,
        Option.none => game_new lv
    } in
    match find_mo world {
        Option.some mo => rules_for lv sc world g0 mo,
        Option.none => world
    }

pub def rules_system (lv : Level) : WorldM Id Unit := WorldM.modify (rules_step lv)

// ── Crumbling platforms ─────────────────────────────────────────────

/// How long the player may stand on a crumbling platform, and how long it
/// stays gone.
pub def crumble_after : F64 := 0.75

pub def crumble_back : F64 := 3.0

def as_crumble (v : Any) : Crumble :=
    match v { Any.any x => let c : Crumble := x in c }

def stands_on (world : World) (mo : Entity) (e : Entity) : Bool :=
    match mo_footing world mo {
        Option.some f => entity_id f == entity_id e,
        Option.none => false
    }

def place_at (world : World) (e : Entity) (p : Vec3) : World :=
    match entity_transform world e {
        Option.some t0 =>
            let t : NodeTransform := t0 in
            insert_component world e transform_name (Any.any (transform_new p t.rotation t.scale)),
        Option.none => world
    }

/// One crumbling platform, one frame: count while the player stands (it
/// trembles), drop it (no collider, far below) after `crumble_after`, bring
/// it back after `crumble_back`.
def crumble_one (world : World) (mo : Entity) (dt : F64) (e : Entity) : World :=
    match get_component_named world e crumble_name {
        Option.none => world,
        Option.some v =>
            let c : Crumble := as_crumble v in
            if c.gone >= 0.0 then
                let gone : F64 := c.gone + dt in
                if gone >= crumble_back
                then
                    let w1 : World := set_collider (place_at world e c.home) e (collider (shape_box c.half)) in
                    insert_component w1 e crumble_name (Any.any { c with stood := 0.0 - 1.0, gone := 0.0 - 1.0 })
                else insert_component world e crumble_name (Any.any { c with gone := gone })
            else if c.stood >= 0.0 || stands_on world mo e then
                let stood : F64 := (if c.stood < 0.0 then 0.0 else c.stood + dt) in
                if stood >= crumble_after
                then
                    let w1 : World := remove_component (place_at world e (v3_add c.home (vec3 0.0 (0.0 - 200.0) 0.0))) e collider_name in
                    world_sound (insert_component w1 e crumble_name (Any.any { c with stood := stood, gone := 0.0 })) "crumble"
                else
                    let shake : F64 := 0.04 * f64_sin (stood * 70.0) in
                    let w1 : World := place_at world e (v3_add c.home (vec3 shake 0.0 0.0)) in
                    insert_component w1 e crumble_name (Any.any { c with stood := stood })
            else world
    }

#[terminating es]
def crumble_go (world : World) (mo : Entity) (dt : F64) (es : List Entity) : World :=
    match es {
        List.empty => world,
        List.cons e rest => crumble_go (crumble_one world mo dt e) mo dt rest
    }

/// Every crumbling platform, one frame (the controlled Mo is the one that
/// sets them off).
pub def crumble_step (world : World) : World :=
    match find_mo world {
        Option.some mo => crumble_go world mo (time_delta (world_time world)) (query_entities world [crumble_name] []),
        Option.none => world
    }

// ── Tutorial signs ──────────────────────────────────────────────────

/// How near the player must be for a sign's card to open.
pub def sign_reach : F64 := 2.5

def as_sign (v : Any) : Sign :=
    match v { Any.any x => let s : Sign := x in s }

def nearest_sign (world : World) (pos : Vec3) (es : List Entity) (best : Option Sign) (best_d : F64) : Option Sign :=
    match es {
        List.empty => best,
        List.cons e rest =>
            match get_component_named world e sign_name {
                Option.none => nearest_sign world pos rest best best_d,
                Option.some v =>
                    let sg : Sign := as_sign v in
                    let d : F64 := v3_length (v3_sub (sign_at sg) pos) in
                    if d < best_d then nearest_sign world pos rest (Option.some sg) d
                    else nearest_sign world pos rest best best_d
            }
    }

/// The sign nearest `pos` within `sign_reach`, if any.
pub def sign_near (world : World) (pos : Vec3) : Option Sign :=
    nearest_sign world pos (query_entities world [sign_name] []) Option.none sign_reach

/// The card the page shows: the nearest sign's title and text in the HUD
/// (`sign-title`, `sign-body`), empty when none is near.
pub def sign_step (world : World) : World :=
    match find_mo world {
        Option.none => world,
        Option.some mo =>
            match sign_near world (mo_position world mo) {
                Option.some sg0 =>
                    let sg : Sign := sg0 in
                    hud_set (hud_set world "sign-title" (sign_title sg)) "sign-body" (sign_body sg),
                Option.none => hud_set (hud_set world "sign-title" "") "sign-body" ""
            }
    }
