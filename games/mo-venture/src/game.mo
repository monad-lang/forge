// Mo Venture: the App. Update-stage systems, in order:
//
//   mo.campaign  level keys (1-4, Backspace), Enter after the goal -> next level,
//                C switches Mo between Xiaozhu (piggy) and Xiaomao (kitty)
//   mo.intent    keys (or the autopilot) -> Intent
//   forge.orbit  camera rotation and zoom from input
//   mo.animate   moving platforms, flags and the gem (forge-animate); carrier deltas
//   mo.move      Mo's controller (carried by moving platforms)
//   mo.finish    after the goal the play systems stop; this ages the win
//                message (the autopilot's pause before the next level)
//   mo.rules     sparks, checkpoints, falls, goal, HUD
//   mo.banner    the goal message and the level on the HUD
//   mo.tween     spark pops, squash and stretch
//   mo.spin      sparks and the goal gem turn
//   mo.camera    the orbit follows Mo; the sun's shadow box and disc follow too
//
// The levels are a `Campaign` resource: the list, where the player is, and
// the asset handles to spawn the next one with, and which hero Mo is.
// Every system reads the current level from it.

use std::derive {}
use std::buf {Buf, Buf.of_list_own}

use init::copy {Copy}
use init::id {Id}
use init::shared {Shared}
use forge_core::ecs {World, Entity, Spawned, spawn, insert_component, get_component_named}
use forge_core::query {query_entities}
use forge_core::world_m {WorldM, WorldM.modify}
use forge_math {
    Vec3, vec3, v3_add, v3_scale, v3_length, v3_cross, v3_normalize, Quat, quat_mul,
    quat_from_axis_angle, f64_wrap_angle
}
use forge_scene {NodeTransform, transform_new, transform_name, entity_transform}
use forge_schedule {update_s, fixed_update_s, world_time, time_elapsed}
use forge_render {
    Assets, color, Light, light_sun, light_with_shadows, light_at, light_toward, world_light, world_set_light,
    light_with_env, light_with_up, env_new, env_with_sky, light_fit_bounds
}
use forge_collide {Scene, collision_scene}
use forge_physics {
    empty_manifolds, world_set_manifolds, physics_step_field
}
use forge_physics::commands {take_commands}
use forge_gravity {
    world_clear_sources, world_set_sources, sources_of, sources_same,
    GravitySources, world_sources, sources_len, gravity_provider
}
use lib::level_gltf {level_to_gltf, level_of_gltf, level_of_glb_buf}
use lib::content {Catalog, CatalogEntry, catalog_of_text, catalog_entries, catalog_names, entry_file, entry_name}
use lib::sound {world_sound, world_clear_sounds, music_for}
use forge_animate {animate_step, tween_step}
use forge_app {
    App, app_new, app_add_system, app_set_assets, app_set_initial_world, app_set_clear_color, app_set_light,
    CameraRig, Orbit, orbit_new_up, orbit_new_follow, orbit_rig, orbit_with_limits, orbit_max_pitch,
    world_orbit_opt, app_add_orbit_camera,
    world_orbit_follow_up, world_orbit_follow_facing, world_orbit_reset, world_input, app_initial_world,
    input_key_pressed, hud_set, orbit_forward, orbit_right
}
use forge_app::input {Input}
use lib::level {
    Level, skyway, level_name, level_start, level_kill_y, level_up_at, level_planets,
    level_gravity_sources,
    LevelSky, level_sky, level_bounds,
    sky_sun, sky_tint, sky_sky, sky_ground, sky_fog_near, sky_fog_far,
    sky_horizon, sky_zenith, sky_planet_dir, sky_planet_color, sky_planet_size
}
use lib::levels {all_levels}
use lib::hero {hero_xiaozhu, hero_next, hero_name}
use lib::look {
    Looks, Loaded, load, load_with_models, loaded_looks, loaded_assets,
    level_world, spawn_level_as, clear_level, Spin, spin_name, sun_name
}
use lib::mo {
    world_set_intent, world_intent, find_mo, find_companion, mo_position, mo_up, entity_mo, mo_move,
    mo_move_in, carriers_step, mo_swap, mo_hero, mo_facing, mo_grounded, mo_vel, look_facing,
    set_mo, mo_rest_up_for, place_mo_up,
    world_set_follow_intent, intent_swapped, intent_none, Intent, MoState
}
use lib::rules {
    rules_step, rules_step_in, crumble_step, sign_step, stars_for, world_age_finished, GameState,
    world_game_opt, world_set_game, game_sparks, game_total, game_falls, game_won, game_message_age,
    game_reset, game_replay, game_kept, game_checkpoint, game_respawn, game_respawn_up,
    restore_collected, light_posts, world_clear_game
}
use lib::bot {Bot, Thought, world_bot, world_set_bot, bot_think, bot_toggle, bot_on, bot_is_on, bot_resync, bot_restart}
use lib::enemy {enemies_step}
use lib::rules {cannon_step}
use lib::controls {keys_intent, autopilot_pressed}
use lib::companion {
    Follow, follow_seed, follow_step, follow_intent, world_follow_opt, world_set_follow, world_clear_follow, leash_step
}
use lib::tune {tune}

// ── Campaign ────────────────────────────────────────────────────────

/// The levels, the current one's index, the asset handles, the hero
/// (`hero_xiaozhu` or `hero_xiaomao`), and the shipped roster the page
/// fetched (`index.json`: display names and file names). `Copy` (identity: a
/// persistent list and `Copy` handles).
pub struct Campaign {
    levels : List Level,
    index : I64,
    looks : Looks,
    hero : I64,
    catalog : List CatalogEntry
}

pub instance Copy Campaign {
    def copy (c : Campaign) : Pair Campaign Campaign := Pair.pair c c
}

pub def campaign_name : String := "mo.campaign"

def as_campaign (v : Any) : Campaign :=
    match v { Any.any x => let c : Campaign := x in c }

pub def world_campaign_opt (world : World) : Option Campaign :=
    match List.first (query_entities world [campaign_name] []) {
        Option.some e =>
            match get_component_named world e campaign_name {
                Option.some v => Option.some (as_campaign v),
                Option.none => Option.none
            },
        Option.none => Option.none
    }

pub def world_set_campaign (world : World) (c : Campaign) : World :=
    match List.first (query_entities world [campaign_name] []) {
        Option.some e => insert_component world e campaign_name (Any.any c),
        Option.none =>
            let s : Spawned := spawn world [Pair.pair campaign_name (Any.any c)] in
            s.world
    }

/// Adopt the model library in `bytes`: the campaign's `Looks` is rebuilt with
/// the model meshes in its `Assets`, so the next level spawn (Play, a level
/// pick, a death replay) dresses heroes and objects from the file. The merged
/// `Assets` is answered for the caller to install in the App.
pub def campaign_put_models (world : World) (bytes : List U8) : Pair World (Option Assets) :=
    match world_campaign_opt world {
        Option.none => Pair.pair world Option.none,
        Option.some c0 =>
            let c0b : Campaign := c0 in
            let levels : List Level := c0b.levels in
            let index : I64 := c0b.index in
            let hero : I64 := c0b.hero in
            let catalog : List CatalogEntry := c0b.catalog in
            let base : Loaded := load_with_models bytes in
            let c : Campaign :=
                { levels := levels, index := index, looks := loaded_looks base, hero := hero,
                  catalog := catalog : Campaign } in
            Pair.pair (world_set_campaign world c) (Option.some (loaded_assets base))
    }

pub def campaign_index (c : Campaign) : I64 := c.index

pub def campaign_count (c : Campaign) : I64 :=
    let n : I64 := List.length c.catalog in
    let m : I64 := List.length c.levels in
    if n > m then n else m

pub def campaign_hero (c : Campaign) : I64 := c.hero

/// The roster's display names: the shipped index's, followed by the names of
/// any levels the campaign holds beyond it (a level loaded by URL).
pub def campaign_names (c : Campaign) : List String :=
    if List.length c.catalog == 0 then level_names c.levels
    else List.append (catalog_names { entries := c.catalog : Catalog })
             (drop_names (List.length c.catalog) (level_names c.levels))

#[terminating]
def drop_names (n : I64) (xs : List String) : List String :=
    if n <= 0 then xs
    else
        match xs {
            List.empty => List.empty,
            List.cons _ rest => drop_names (n - 1) rest
        }

/// The file campaign level `i` lives in (`""` without a catalog).
pub def campaign_file (c : Campaign) (i : I64) : String :=
    match List.get i c.catalog {
        Option.some e => entry_file e,
        Option.none => ""
    }

/// The display name of campaign level `i`.
pub def campaign_level_name (c : Campaign) (i : I64) : String :=
    match List.get i c.catalog {
        Option.some e => entry_name e,
        Option.none => level_name (level_of c i)
    }

/// The hero the player controls: Mo's own identity, else the campaign's
/// memory (Xiaozhu without either).
pub def world_hero (world : World) : I64 :=
    match find_mo world {
        Option.some e => mo_hero (entity_mo world e),
        Option.none =>
            match world_campaign_opt world {
                Option.some c => campaign_hero c,
                Option.none => hero_xiaozhu
            }
    }

def level_of (c : Campaign) (i : I64) : Level :=
    match List.get i c.levels {
        Option.some lv => lv,
        Option.none => skyway
    }

/// The level being played.
pub def world_level (world : World) : Level :=
    match world_campaign_opt world {
        Option.some c0 => let c : Campaign := c0 in level_of c c.index,
        Option.none => skyway
    }

/// The current level's index (0 without a campaign).
pub def world_level_index (world : World) : I64 :=
    match world_campaign_opt world {
        Option.some c => c.index,
        Option.none => 0
    }

/// Level `i` from the start: the old level's entities and run state go,
/// the new level is spawned, the autopilot restarts its route. GameTime, input,
/// the light and the HUD stay; the camera is reset for a planetoid level (its
/// local up/target cannot be inherited from a flat level).
def goto (world : World) (c : Campaign) (i : I64) : World :=
    let lv : Level := level_of c i in
    // The old level's bodies, manifolds, commands and gravity volumes are all
    // stale in the new level.
    let base0 : World :=
        world_clear_sources
            (world_set_manifolds (world_clear_game (clear_level world)) empty_manifolds) in
    let base : World :=
        match take_commands base0 { Pair.pair w _ => w } in
    let w1 : World := spawn_level_as c.looks c.hero base lv in
    let w2 : World := world_set_campaign w1 { c with index := i } in
    // The follower's slot and intent belong to the old level.
    let w3 : World := world_set_follow_intent (world_clear_follow w2) intent_none in
    let w4 : World := world_set_light w3 (sun_for lv) in
    let w5 : World :=
        if planetoid_level (level_of c c.index) || planetoid_level lv
        then world_orbit_reset w4 (level_camera lv)
        else w4 in
    world_set_bot w5 (bot_restart (world_bot w5))

/// Record `h` as the controlled hero (the HUD and level changes read it).
def set_campaign_hero (world : World) (h : I64) : World :=
    match world_campaign_opt world {
        Option.some c0 =>
            let c : Campaign := c0 in
            world_set_campaign world { c with hero := h },
        Option.none => world
    }

/// The camera's ground-plane basis for the current view: forward and right.
/// The companion's slot is expressed in it (`companion.mo`), so the follower
/// stands where the camera sees, not where Mo happens to face.
pub def camera_basis (world : World) : Pair Vec3 Vec3 :=
    let o : Orbit := view_orbit world in
    Pair.pair (orbit_forward o) (orbit_right o)

/// `C` swaps which Mo the player controls; either way, the other one
/// follows. The companion's intent for this frame is computed here, from the
/// player's post-swap position and the camera's basis.
pub def control_step (world : World) : World := control_step_in (collision_scene world) world

def control_step_in (sc : Scene) (world : World) : World :=
    let i : Intent := world_intent world in
    // Swap only to a hero standing on ground: swapping to one in mid-air
    // (or falling off the level, before the leash fetches it) would hand the
    // player a fall. The press is simply ignored until then.
    let w1 : World := if intent_swapped i && companion_grounded world then world_sound (mo_swap world) "swap" else world in
    let w2 : World :=
        match find_mo w1 {
            Option.some p => set_campaign_hero w1 (mo_hero (entity_mo w1 p)),
            Option.none => w1
        } in
    match find_mo w2 {
        Option.some p0 =>
            let p : Entity := p0 in
            match find_companion w2 {
                Option.none => w2,
                Option.some c0 => follow_for sc w2 p c0
            },
        Option.none => w2
    }

/// Is the companion standing on ground (a hero worth swapping to)?
def companion_grounded (world : World) : Bool :=
    match find_companion world {
        Option.some c => mo_grounded (entity_mo world c),
        Option.none => false
    }

/// Compute the companion's slot and intent for this frame, and remember the
/// slot (the `mo.follow` resource is what makes the walk latch).
def follow_for (sc : Scene) (world : World) (p : Entity) (c : Entity) : World :=
    let basis : Pair Vec3 Vec3 := camera_basis world in
    match basis {
        Pair.pair cam_f0 cam_r0 =>
            let cam_f : Vec3 := cam_f0 in
            let cam_r : Vec3 := cam_r0 in
            let pos : Vec3 := mo_position world c in
            let pp : Vec3 := mo_position world p in
            let s : MoState := entity_mo world c in
            let f0 : Follow := match world_follow_opt world {
                Option.some x => x,
                Option.none => follow_seed tune sc pos pp cam_f cam_r
            } in
            let f1 : Follow := follow_step tune sc f0 pos pp cam_f cam_r in
            let w1 : World := world_set_follow world f1 in
            world_set_follow_intent w1 (follow_intent tune sc s pos f1)
    }

/// Bring a stranded companion back to the player's side.
pub def companion_now (world : World) : World :=
    let basis : Pair Vec3 Vec3 := camera_basis world in
    match basis {
        Pair.pair cam_f cam_r =>
            leash_step tune (collision_scene world) (level_kill_y (world_level world)) cam_f cam_r world
    }

def key_level (world : World) : I64 :=
    let i : Input := world_input world in
    if input_key_pressed i "Digit1" then 0
    else if input_key_pressed i "Digit2" then 1
    else if input_key_pressed i "Digit3" then 2
    else if input_key_pressed i "Digit4" then 3
    else if input_key_pressed i "Digit5" then 4
    else if input_key_pressed i "Digit6" then 5
    else if input_key_pressed i "Digit7" then 6
    else if input_key_pressed i "Digit8" then 7
    else if input_key_pressed i "Digit9" then 8
    else if input_key_pressed i "Digit0" then 9
    else 0 - 1

def won_for (world : World) : F64 :=
    match world_game_opt world {
        Option.some g0 => let g : GameState := g0 in if game_won g then game_message_age g else 0.0 - 1.0,
        Option.none => 0.0 - 1.0
    }

def campaign_with (world : World) (c : Campaign) : World :=
    let k : I64 := key_level world in
    let age : F64 := won_for world in
    let next_ok : Bool := c.index + 1 < campaign_count c in
    let enter : Bool := input_key_pressed (world_input world) "Enter" in
    let bot : Bool := bot_is_on (world_bot world) in
    if k >= 0 && k < campaign_count c then goto world c k
    else if input_key_pressed (world_input world) "Backspace" then goto world c c.index
    else if age >= 0.0 && next_ok && (enter || (bot && age > 2.5)) then goto world c (c.index + 1)
    else world

/// Start level `i` (0-based), as the start screen's picker does; an index
/// outside the campaign leaves the world alone.
pub def select_level (world : World) (i : I64) : World :=
    match world_campaign_opt world {
        Option.some c0 =>
            let c : Campaign := c0 in
            if i >= 0 && i < campaign_count c then goto world c i else world,
        Option.none => world
    }

/// The current level as a `.gltf` document (the page's "Export level").
pub def export_level (world : World) : String := level_to_gltf (world_level world)

#[terminating]
def put_at (fill : Level) (ls : List Level) (i : I64) (lv : Level) (n : I64) : List Level :=
    match ls {
        List.empty => if n == i then [lv] else List.cons fill (put_at fill List.empty i lv (n + 1)),
        List.cons h rest => if n == i then List.cons lv rest else List.cons h (put_at fill rest i lv (n + 1))
    }

/// Put a parsed level at campaign index `i` (replacing it; an index past the
/// end pads with the first level, and appends when it is one past the end).
def put_parsed (world : World) (i : I64) (lv : Level) : Pair World String :=
    match world_campaign_opt world {
        Option.none => Pair.pair world "no campaign",
        Option.some c0 =>
            let c : Campaign := c0 in
            let fill : Level := level_of c 0 in
            Pair.pair (world_set_campaign world { c with levels := put_at fill c.levels i lv 0 }) ""
    }

/// Put a level read from `.gltf` text into the campaign at index `i`
/// (replacing it; an index past the end appends). The page uses it for the
/// shipped level files and for a level the player loads. The answer is the
/// world and an error message ("" when it worked). The level being played
/// keeps running; the new data is used from the next `goto`.
pub def put_level (world : World) (i : I64) (text : String) : Pair World String :=
    match level_of_gltf text {
        Result.err e => Pair.pair world e,
        Result.ok lv => put_parsed world i lv
    }

/// Put a Binary glTF level's bytes at campaign index `i` (the shipped files
/// are `.glb`; this is the page's path).
pub def put_level_glb (world : World) (i : I64) (bytes : List U8) : Pair World String :=
    let b : Buf U8 := Buf.of_list_own bytes in
    let sb : Shared (Buf U8) := Shared.of b in
    match level_of_glb_buf sb {
        Result.err e => Pair.pair world e,
        Result.ok lv => put_parsed world i lv
    }

/// Adopt the shipped roster (`index.json`): its display names and files.
/// A malformed index leaves the built-in one alone.
pub def put_index (world : World) (text : String) : World :=
    match catalog_of_text text {
        Result.err _ => world,
        Result.ok c0 =>
            match world_campaign_opt world {
                Option.none => world,
                Option.some c => world_set_campaign world { c with catalog := catalog_entries c0 }
            }
    }

/// The file campaign level `i` lives in (`""` without a catalog).
pub def world_level_file (world : World) (i : I64) : String :=
    match world_campaign_opt world {
        Option.some c => campaign_file c i,
        Option.none => ""
    }

/// The campaign's level names, in order (the start screen's list).
pub def level_names (levels : List Level) : List String := List.map (fn (l : Level) => level_name l) levels

/// The names of the levels the world's campaign holds now (the shipped
/// index's names when the page has fetched it).
pub def world_level_names (world : World) : List String :=
    match world_campaign_opt world {
        Option.some c0 => let c : Campaign := c0 in campaign_names c,
        Option.none => List.empty
    }

/// Level keys (1-4), Backspace to restart, Enter (or the autopilot, after a pause)
/// to go on after the goal, C to switch hero.
pub def campaign_step (world : World) : World :=
    match world_campaign_opt world {
        Option.some c => campaign_with world c,
        Option.none => world
    }

/// Which level this is, whether it has ended (and with how many stars), and
/// the goal message.
pub def banner_step (world : World) : World :=
    match world_campaign_opt world {
        Option.some c0 =>
            let c : Campaign := c0 in
            let n : I64 := campaign_count c in
            let w1 : World := hud_set world "level" (String.concat (I64.to_string (c.index + 1)) (String.concat "/" (I64.to_string n))) in
            let w1h : World := hud_set w1 "hero" (hero_name (world_hero w1)) in
            let w2m : World := hud_set w1h "level-name" (campaign_level_name c c.index) in
            let w2 : World := hud_set w2m "music" (music_for (campaign_level_name c c.index)) in
            let won : Bool := won_for w2 >= 0.0 in
            let has_next : Bool := c.index + 1 < n in
            let w3 : World := hud_set w2 "won" (if won then "1" else "0") in
            let w4 : World := hud_set w3 "has-next" (if has_next then "1" else "0") in
            if won
            then hud_set
                     (hud_set w4 "message" (if has_next then "Goal! Enter: next level" else "Goal! Every level done"))
                     "stars" (stars_text w4)
            else w4,
        Option.none => world
    }

/// The finish card's stars for this run (1..3): goal, every spark, no falls.
def stars_text (world : World) : String :=
    match world_game_opt world {
        Option.some g0 =>
            let g : GameState := g0 in
            I64.to_string (stars_for (game_sparks g) (game_total g) (game_falls g)),
        Option.none => "1"
    }

// ── Camera and sun ──────────────────────────────────────────────────

/// Does the level have gravity planetoids?
def planetoid_level (lv : Level) : Bool :=
    match level_planets lv {
        List.empty => false,
        List.cons _ _ => true
    }

def camera_distance (lv : Level) : F64 := if planetoid_level lv then 34.0 else 8.0

def camera_pitch (lv : Level) : F64 := if planetoid_level lv then 0.55 else 0.38

def camera_offset (lv : Level) : F64 := if planetoid_level lv then 2.0 else 1.2

def camera_follow_offset (lv : Level) : F64 := if planetoid_level lv then 2.0 else 0.5

/// Planetoids never let the camera pitch below the local horizon: the target
/// is only ~1 unit up, so a negative pitch can put the eye inside the sphere.
def camera_min_pitch (lv : Level) : F64 :=
    if planetoid_level lv then 0.0 else 0.0 - orbit_max_pitch

/// Behind Mo, a little above, looking down the course. Planetoids use a
/// farther, higher camera so the whole small world fits the frame.
/// The camera behind a point `p` with local up `up` (a level start, or a
/// checkpoint after a replay).
pub def camera_at_point (lv : Level) (p : Vec3) (up : Vec3) : Orbit :=
    let target : Vec3 := v3_add p (v3_scale up (camera_offset lv)) in
    if planetoid_level lv
    then
        // Trail the facing; the follow system re-anchors every frame.
        orbit_with_limits
            (orbit_new_follow target up (look_facing up (vec3 0.0 0.0 (0.0 - 1.0)))
                (camera_pitch lv) (camera_distance lv) 0.9)
            6.0 60.0
    else
        orbit_with_limits
            (orbit_new_up target up 0.0 (camera_pitch lv) (camera_distance lv) 0.9)
            3.0 18.0

pub def level_camera (lv : Level) : Orbit :=
    camera_at_point lv lv.start (level_up_at lv lv.start)

pub def mo_rig (lv : Level) : CameraRig := orbit_rig (level_camera lv)

pub def view_orbit (world : World) : Orbit :=
    match world_orbit_opt world {
        Option.some o => o,
        Option.none => level_camera (world_level world)
    }

/// The page's sky colour: the clear colour, and the colour fog fades to.
pub def sky_rgb : Vec3 := vec3 0.5 0.74 0.95

/// The sun: warm, high and ahead of the course, shadows in a 44-unit box
/// around Mo. (`sun_for` is what a level is actually lit by.)
pub def mo_sun : Light :=
    light_with_shadows (light_sun (vec3 (0.0 - 0.35) 0.95 (0.0 - 0.55)) (vec3 1.0 0.96 0.88) 0.62 0.42) 22.0 70.0 2048

/// Level `lv`'s light: its sky's sun, hemisphere and fog, with the shadow
/// box fitted around the WHOLE level once (it used to be a 44-unit box that
/// followed Mo, so the far platforms of a long level had no shadows).
pub def sun_for (lv : Level) : Light :=
    let sk : LevelSky := level_sky lv in
    let base : Light :=
        light_with_env (light_with_shadows (light_sun (sky_sun sk) (sky_tint sk) 0.62 0.42) 22.0 70.0 2048)
            (env_with_sky (env_new (sky_sky sk) (sky_ground sk) (sky_horizon sk) (sky_fog_near sk) (sky_fog_far sk))
                (sky_zenith sk) 1.0 (sky_planet_dir sk) (sky_planet_color sk) (sky_planet_size sk)) in
    match level_bounds lv {
        Pair.pair lo hi =>
            light_with_up (light_fit_bounds base lo hi) (level_up_at lv lv.start)
    }

/// The sun disc, far out along the light from `p` (inside the camera's far
/// plane).
def place_sun (world : World) (p : Vec3) : World :=
    match List.first (query_entities world [sun_name, transform_name] []) {
        Option.some e0 =>
            let e : Entity := e0 in
            let at : Vec3 := v3_add p (v3_scale (light_toward (world_light world)) 70.0) in
            match entity_transform world e {
                Option.some t0 =>
                    let t : NodeTransform := t0 in
                    insert_component world e transform_name (Any.any (transform_new at t.rotation t.scale)),
                Option.none => world
            },
        Option.none => world
    }

/// The camera follows Mo, and the sun disc stays out along the light from
/// it. The shadow box does NOT move: `sun_for` fitted it to the level.
def follow_at (world : World) (p : Vec3) (up : Vec3) (facing : Vec3) (moving : Bool) : World :=
    let lv : Level := world_level world in
    // The hemisphere ambient and the sky horizon follow the local surface.
    let lit : World := world_set_light world (light_with_up (world_light world) up) in
    let goal : Vec3 := v3_add p (v3_scale up (camera_follow_offset lv)) in
    let w1 : World :=
        if planetoid_level lv
        then
            // Trail Mo's facing; the drag offset eases back while he moves.
            world_orbit_follow_facing (level_camera lv) up facing (camera_min_pitch lv) goal 6.0
                (if moving then 3.0 else 0.0) lit
        else
            world_orbit_follow_up (level_camera lv) up (camera_min_pitch lv) goal 6.0 lit in
    place_sun w1 p

def follow (world : World) : World :=
    match find_mo world {
        Option.some e0 =>
            let e : Entity := e0 in
            let s : MoState := entity_mo world e in
            follow_at world (mo_position world e) (mo_up s) (mo_facing s) (v3_length (mo_vel s) > 0.5),
        Option.none => world
    }

// ── Intent ──────────────────────────────────────────────────────────

def with_bot (sc : Scene) (world : World) (b : Bot) : World :=
    if b.on
    then
        match find_mo world {
            Option.some e0 =>
                let e : Entity := e0 in
                let lv : Level := world_level world in
                let falls : I64 := match world_game_opt world {
                    Option.some g0 => let g : GameState := g0 in game_falls g,
                    Option.none => 0
                } in
                let b1 : Bot := bot_resync lv b (mo_position world e) falls in
                let t : Thought := bot_think lv sc b1 (entity_mo world e) (mo_position world e) in
                world_set_bot (world_set_intent world t.intent) t.bot,
            Option.none => world
        }
    else world_set_bot (world_set_intent world (keys_intent (world_input world) (view_orbit world))) b

/// Keys, unless the autopilot is on (P toggles it).
pub def intent_step (world : World) : World := intent_step_in (collision_scene world) world

def intent_step_in (sc : Scene) (world : World) : World :=
    let b0 : Bot := world_bot world in
    let b : Bot := if autopilot_pressed (world_input world) then bot_toggle b0 else b0 in
    with_bot sc world b

/// The intent (keys or the autopilot) and then control (swap, the
/// follower's slot), against ONE collision scene: neither changes a
/// collider, so the scene the frame started with serves both. (The scene
/// used to be gathered once per caller, 5-6 times a frame.)
pub def think_step (world : World) : World :=
    let sc : Scene := collision_scene world in
    control_step_in sc (intent_step_in sc world)

/// Both heroes' moves and then the rules, against one scene built after the
/// animators posed the moving platforms.
pub def move_step (world : World) : World :=
    let sc : Scene := collision_scene world in
    let w0 : World := cannon_step world in
    let w1 : World := enemies_step sc w0 in
    rules_step_in (world_level world) sc (mo_move_in sc w1)

// ── The end of a level ──────────────────────────────────────────────

/// The run has reached the goal: the level has ended. The page shows its
/// finish card (stars, the run's scores, NEXT/REPLAY/LEVELS) and the play
/// systems below stop, so Mo cannot keep running, fall or be zapped behind
/// it. The campaign, banner, animators, tweens and camera keep running:
/// Enter (next level), Backspace (restart) and the level keys still work.
pub def world_finished (world : World) : Bool := won_for world >= 0.0

pub def think_playing (world : World) : World :=
    if world_finished world then world else think_step world

pub def move_playing (world : World) : World :=
    if world_finished world then world else move_step world

// ── Death replays the section ───────────────────────────────────────

/// A death replays the section: the level is respawned from its data, the
/// run state returns to the last checkpoint (the timer, falls and
/// pre-checkpoint sparks survive), and Mo and his companion stand there.
def replay_step (world : World) : World :=
    match world_game_opt world {
        Option.some g0 =>
            let g : GameState := g0 in
            if Bool.not (game_reset g) then world else restart_at_checkpoint world g,
        Option.none => world
    }

def restart_at_checkpoint (world : World) (g : GameState) : World :=
    match world_campaign_opt world {
        Option.none => world,
        Option.some c0 =>
            let c : Campaign := c0 in
            let lv : Level := level_of c c.index in
            let base0 : World :=
                world_clear_sources
                    (world_set_manifolds (world_clear_game (clear_level world)) empty_manifolds) in
            let base : World := match take_commands base0 { Pair.pair w _ => w } in
            let w1 : World := spawn_level_as c.looks c.hero base lv in
            let w2 : World := world_set_campaign w1 c in
            let w3 : World := world_set_follow_intent (world_clear_follow w2) intent_none in
            let w4 : World := world_set_light w3 (sun_for lv) in
            let up : Vec3 := game_respawn_up g in
            let at : Vec3 := game_respawn g in
            let w5 : World := world_orbit_reset w4 (camera_at_point lv at up) in
            let w6 : World := world_set_bot w5 (bot_restart (world_bot w5)) in
            let g1 : GameState := game_replay g lv (game_falls g) in
            let w7 : World := world_set_game w6 g1 in
            let w8 : World := restore_collected w7 (game_kept g) in
            let w9 : World := light_posts w8 (game_checkpoint g) in
            let w10 : World :=
                match find_mo w9 {
                    Option.some e0 =>
                        let e : Entity := e0 in
                        let s : MoState := entity_mo w9 e in
                        place_mo_up w9 e at (mo_facing s) up,
                    Option.none => w9
                } in
            let w11 : World :=
                match find_mo w10 {
                    Option.some e0 =>
                        let e : Entity := e0 in
                        let s : MoState := entity_mo w10 e in
                        set_mo w10 e (mo_rest_up_for (mo_hero s) up),
                    Option.none => w10
                } in
            match find_companion w11 {
                Option.some e0 =>
                    let e : Entity := e0 in
                    let side0 : Vec3 := v3_cross (vec3 1.0 0.0 0.0) up in
                    let side1 : Vec3 :=
                        if v3_length side0 < 0.0001
                        then v3_cross (vec3 0.0 0.0 1.0) up
                        else side0 in
                    let beside : Vec3 := v3_add at (v3_scale (v3_normalize side1) 1.2) in
                    place_mo_up w11 e beside (mo_facing (entity_mo w11 e)) (level_up_at lv beside),
                Option.none => w11
            }
    }

/// No sign card over the finish card.
pub def signs_playing (world : World) : World :=
    if world_finished world then world else sign_step world

// ── Animation and rules ─────────────────────────────────────────────

/// The animators (movers, flags, the gem), then each mover's delta.
pub def animate_level (world : World) : World := carriers_step (animate_step world)

def rules_now (world : World) : World := rules_step (world_level world) world

// ── Spin ────────────────────────────────────────────────────────────

def as_spin (v : Any) : Spin :=
    match v { Any.any x => let s : Spin := x in s }

def spin_one (world : World) (t : F64) (e : Entity) : World :=
    match get_component_named world e spin_name {
        Option.some v =>
            let s : Spin := as_spin v in
            match entity_transform world e {
                Option.some t0 =>
                    let tr : NodeTransform := t0 in
                    // Wrapped: the clock grows without bound, the angle must not.
                    let q : Quat := quat_mul (quat_from_axis_angle (vec3 0.0 1.0 0.0) (f64_wrap_angle (t * s.speed))) s.tilt in
                    insert_component world e transform_name (Any.any (transform_new tr.translation q tr.scale)),
                Option.none => world
            },
        Option.none => world
    }

#[terminating]
def spin_go (world : World) (t : F64) (es : List Entity) : World :=
    match es {
        List.empty => world,
        List.cons e rest => spin_go (spin_one world t e) t rest
    }

pub def spin_step (world : World) : World :=
    spin_go world (time_elapsed (world_time world)) (query_entities world [spin_name, transform_name] [])

// ── Physics ─────────────────────────────────────────────────────────

/// The level's gravity field is level data; the world keeps a cached copy as
/// a resource, and physics and the player sample that. A planetoid level
/// re-asserts its own field when the cache is missing or stale (the page's
/// first start-screen Play hands the schedule a world whose field can be lost
/// between the spawn and the first step); the sources are tiny, so this is a
/// list compare per frame. Flat levels keep the uniform source the spawn
/// installed.
pub def gravity_step (world : World) : World :=
    let want : GravitySources := sources_of (level_gravity_sources (world_level world)) in
    if sources_len want == 0 then world
    else if sources_same (world_sources world) want then world
    else world_set_sources world want

/// The fixed-step rigid-body system: props/debris fall under the level's
/// gravity field, or the flat campaign's `-y * tune.gravity` when no level
/// installed sources.
pub def physics_step_game (world : World) : World :=
    let srcs : GravitySources := world_sources world in
    if sources_len srcs == 0
    then physics_step_field world (fn (_ : Vec3) => vec3 0.0 (0.0 - tune.gravity) 0.0)
    else physics_step_field world (gravity_provider srcs)

pub def physics_system_game : WorldM Id Unit := WorldM.modify physics_step_game

// ── The app ─────────────────────────────────────────────────────────

/// Mo Venture over `levels`, starting on the first, with the model library
/// in `models` (`web/models/models.glb`; empty builds the placeholders).
pub def mo_venture_levels_from (models : List U8) (levels : List Level) : App :=
    let l : Loaded := load_with_models models in
    let sh : Shared (List Level) := Shared.of levels in
    let first : Level := match List.first (Shared.get sh) {
        Option.some lv => lv,
        Option.none => skyway
    } in
    let a00 : App := app_add_system app_new "mo.sound.clear" update_s (WorldM.modify world_clear_sounds) in
    let a0 : App := app_add_system a00 "mo.campaign" update_s (WorldM.modify campaign_step) in
    let a0g : App := app_add_system a0 "mo.gravity" update_s (WorldM.modify gravity_step) in
    let aP : App := app_add_system a0g "mo.physics" fixed_update_s physics_system_game in
    let a1c : App := app_add_system aP "mo.think" update_s (WorldM.modify think_playing) in
    let a2 : App := app_add_orbit_camera a1c (level_camera first) in
    let a3 : App := app_add_system a2 "mo.animate" update_s (WorldM.modify animate_level) in
    let a5 : App := app_add_system a3 "mo.move" update_s (WorldM.modify move_playing) in
    let a5r : App := app_add_system a5 "mo.replay" update_s (WorldM.modify replay_step) in
    // The play systems stop at the goal, so the win message's age (which the
    // autopilot's pause before the next level reads) is kept here.
    let a5f : App := app_add_system a5r "mo.finish" update_s (WorldM.modify world_age_finished) in
    let a5k : App := app_add_system a5f "mo.crumble" update_s (WorldM.modify crumble_step) in
    let a5c : App := app_add_system a5k "mo.companion" update_s (WorldM.modify companion_now) in
    let a6b : App := app_add_system a5c "mo.banner" update_s (WorldM.modify banner_step) in
    let a6 : App := app_add_system a6b "mo.signs" update_s (WorldM.modify signs_playing) in
    let a7 : App := app_add_system a6 "mo.tween" update_s (WorldM.modify tween_step) in
    let a8 : App := app_add_system a7 "mo.spin" update_s (WorldM.modify spin_step) in
    let a9 : App := app_add_system a8 "mo.camera" update_s (WorldM.modify follow) in
    let world : World := world_set_campaign (level_world l.looks first)
                             { levels := levels, index := 0, looks := l.looks, hero := hero_xiaozhu,
                               catalog := List.empty : Campaign } in
    app_set_light
        (app_set_clear_color (app_set_initial_world (app_set_assets a9 l.assets) world) (color 0.5 0.74 0.95 1.0))
        (sun_for first)

/// Mo Venture over `levels`, starting on the first (boot placeholder models;
/// the page installs the shipped library with `campaign_put_models`).
pub def mo_venture_levels (levels : List Level) : App :=
    mo_venture_levels_from List.empty levels

/// Mo Venture on one level `lv`.
pub def mo_venture_on (lv : Level) : App := mo_venture_levels [lv]

/// The game: every level, from the Skyway.
pub def mo_venture : App := mo_venture_levels all_levels

/// Every level with the model library in `models`.
pub def mo_venture_with_models (models : List U8) : App :=
    mo_venture_levels_from models all_levels

/// `mo_venture_levels` with the autopilot switched on from the first frame.
pub def mo_venture_levels_autopilot (levels : List Level) : App :=
    let a : App := mo_venture_levels levels in
    app_set_initial_world a (world_set_bot (app_initial_world a) bot_on)

/// The same app on one level with the autopilot on.
pub def mo_venture_autopilot (lv : Level) : App := mo_venture_levels_autopilot [lv]
