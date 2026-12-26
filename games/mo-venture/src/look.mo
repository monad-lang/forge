// Mo Venture: what things look like, and spawning a level into a world.
//
// Three unit meshes (a cube, a sphere, a cylinder) are scaled per entity by
// its `NodeTransform`; colliders carry their own sizes, so a platform's box
// collider and its scaled cube always agree because both come from the
// same `Plat`.
//
// Movers, the checkpoint flags and the goal gem move by forge-animate clips;
// the sun is an unlit disc kept far off along the light (`game.mo` moves
// it). Every level entity has a transform, so a level is cleared by
// despawning the transformed entities (`clear_level`).

use std::derive {}
use init::copy {Copy}
use forge_core::ecs {World, Entity, Spawned, empty_world, insert_component, despawn}
use forge_core::query {query_entities}
use forge_math {
    Vec3, vec3, v3_add, v3_scale, v3_cross, v3_length, v3_normalize, v3_up,
    Quat, quat_identity, quat_mul, quat_from_axis_angle, f64_of_i64
}
use forge_scene {
    transform_new, transform_name, spawn_transform, spawn_transform_child, set_name, children_of, find_named
}
use forge_animate {
    Easing, Property, key_vec3, key_quat, track, anim_channel, AnimClip, anim_clip, clip_timed, animator, animator_at,
    LoopMode, set_animator
}
use forge_render {
    RenderColor, color_rgb, Assets, assets_empty, MeshAdded, MaterialAdded, TextureAdded,
    assets_add_mesh, assets_add_material, assets_add_texture, texture_desc,
    filter_linear, wrap_repeat, material_textured_tiled,
    mesh_cube, mesh_sphere, mesh_cylinder, material_flat, material_unlit, material_textured,
    material_with_specular,
    MeshHandle, MaterialHandle, MeshComponent, mesh_component, set_mesh
}
use forge_collide {
    collider, collider_trigger, collider_with_layers, layer_all, shape_box, shape_sphere, set_collider
}
use forge_gravity {GravitySource, sources_of, world_set_sources, default_uniform}
use forge_physics {RigidBody, body_from_collider, spawn_rigid_body}
use lib::level {
    Level, Plat, Planet, PropSpec, EnemySpec, Cannon, Switch, Gate, Hazard, Sign, BoxSpec, box_at, box_extents,
    hazard_at, hazard_half, hazard_to, sign_at,
    plat_top, kind_grass, kind_stone, kind_wood, kind_gold, kind_climb, kind_crumble,
    mover_dwell, mover_travel, level_plats, level_climbs, level_boxes, level_switches, level_gates,
    switch_pos, switch_gate, gate_pos, gate_half, gate_id, level_up_at, level_planets, level_props,
    level_enemies, level_cannons, level_gravity_sources, planet_centre, planet_radius, prop_at, prop_half,
    enemy_at, enemy_axis, enemy_kind, cannon_at, cannon_dir
}
use lib::tune {tune, mo_stand}
use lib::enemy {Enemy, enemy_name, enemy_shape, enemy_from_spec, layer_enemy}
use lib::hero {hero_xiaozhu, hero_xiaomao, hero_next, hero_name}
use lib::model {
    Models, Model, ModelPart, models_empty, models_of_glb, models_list, find_model, model_parts,
    part_name, part_at, part_rot, part_scale, part_mesh, part_material
}
use lib::mo {
    MoState, mo_rest_up_for, set_mo, mo_shape, mo_move_layers, look_quat, look_facing, mo_with_facing,
    carrier_name, carrier_at,
    player_name, companion_name, layer_world, layer_climb, layer_prop
}

// ── Assets ──────────────────────────────────────────────────────────

/// Handles into the game's asset tables. `Copy`.
pub struct Looks {
    cube : MeshHandle,
    sphere : MeshHandle,
    cylinder : MeshHandle,
    grass : MaterialHandle,
    stone : MaterialHandle,
    wood : MaterialHandle,
    gold : MaterialHandle,
    pink : MaterialHandle,
    snout : MaterialHandle,
    ginger : MaterialHandle,
    ginger_dark : MaterialHandle,
    green : MaterialHandle,
    white : MaterialHandle,
    dark : MaterialHandle,
    spark : MaterialHandle,
    flag_off : MaterialHandle,
    flag_on : MaterialHandle,
    beacon : MaterialHandle,
    sun : MaterialHandle,
    crumble : MaterialHandle,
    hazard : MaterialHandle,
    board : MaterialHandle,
    planet : MaterialHandle,
    /// The character/object model library (`models.glb`); empty until the
    /// file is loaded.
    models : Models
}

pub instance Copy Looks {
    def copy (l : Looks) : Pair Looks Looks := Pair.pair l l
}

/// The asset tables and the palette handles (which carry the model
/// library). `Copy`.
pub struct Loaded {
    assets : Assets,
    looks : Looks
}

pub instance Copy Loaded {
    def copy (l : Loaded) : Pair Loaded Loaded := Pair.pair l l
}

pub def loaded_assets (l : Loaded) : Assets := l.assets

pub def loaded_looks (l : Loaded) : Looks := l.looks

pub def loaded_models (l : Loaded) : Models := l.looks.models

/// A matte-ish surface with a soft sun highlight.
def mat (a : Assets) (r : F64) (g : F64) (b : F64) : MaterialAdded :=
    assets_add_material a (material_with_specular (material_flat (color_rgb r g b)) 0.18 20.0)

/// A polished surface (gold, sparks, eyes): a small, bright highlight.
def shiny (a : Assets) (r : F64) (g : F64) (b : F64) : MaterialAdded :=
    assets_add_material a (material_with_specular (material_flat (color_rgb r g b)) 0.7 56.0)

def load_base : Loaded :=
    let cube : MeshAdded := assets_add_mesh assets_empty (mesh_cube 0.5) in
    let sphere : MeshAdded := assets_add_mesh cube.assets (mesh_sphere 0.5 20 32) in
    let cyl : MeshAdded := assets_add_mesh sphere.assets (mesh_cylinder 0.5 1.0 16) in
    let tex_grass : TextureAdded :=
        assets_add_texture cyl.assets (texture_desc "/textures/grass.png" filter_linear wrap_repeat) in
    let tex_stone : TextureAdded :=
        assets_add_texture tex_grass.assets (texture_desc "/textures/stone.png" filter_linear wrap_repeat) in
    let tex_wood : TextureAdded :=
        assets_add_texture tex_stone.assets (texture_desc "/textures/wood.png" filter_linear wrap_repeat) in
    let tex_brick : TextureAdded :=
        assets_add_texture tex_wood.assets (texture_desc "/textures/brick.png" filter_linear wrap_repeat) in
    let tex_metal : TextureAdded :=
        assets_add_texture tex_brick.assets (texture_desc "/textures/metal.png" filter_linear wrap_repeat) in
    let tex_ice : TextureAdded :=
        assets_add_texture tex_metal.assets (texture_desc "/textures/ice.png" filter_linear wrap_repeat) in
    let grass : MaterialAdded :=
        assets_add_material tex_ice.assets
            (material_textured_tiled tex_grass.handle (color_rgb 1.0 1.0 1.0) 0.5) in
    let stone : MaterialAdded :=
        assets_add_material grass.assets
            (material_textured_tiled tex_stone.handle (color_rgb 1.0 1.0 1.0) 0.5) in
    let wood : MaterialAdded :=
        assets_add_material stone.assets
            (material_textured_tiled tex_wood.handle (color_rgb 1.0 1.0 1.0) 0.5) in
    let gold : MaterialAdded := shiny wood.assets 0.95 0.78 0.26 in
    let pink : MaterialAdded := mat gold.assets 1.0 0.68 0.75 in
    let snout : MaterialAdded := mat pink.assets 0.93 0.5 0.6 in
    let ginger : MaterialAdded := mat snout.assets 1.0 0.6 0.22 in
    let ginger_dark : MaterialAdded := mat ginger.assets 0.78 0.38 0.12 in
    let green : MaterialAdded :=
        assets_add_material ginger_dark.assets
            (material_textured_tiled tex_grass.handle (color_rgb 0.55 0.95 0.55) 0.5) in
    let white : MaterialAdded := mat green.assets 0.97 0.97 0.97 in
    let dark : MaterialAdded := shiny white.assets 0.14 0.15 0.2 in
    let spark : MaterialAdded := shiny dark.assets 1.0 0.92 0.35 in
    let flag_off : MaterialAdded := mat spark.assets 0.85 0.25 0.25 in
    let flag_on : MaterialAdded := mat flag_off.assets 0.25 0.9 0.4 in
    let beacon : MaterialAdded := assets_add_material flag_on.assets (material_unlit (color_rgb 0.45 0.95 1.0)) in
    let sun : MaterialAdded := assets_add_material beacon.assets (material_unlit (color_rgb 1.0 0.96 0.78)) in
    let crumble : MaterialAdded :=
        assets_add_material sun.assets
            (material_textured_tiled tex_wood.handle (color_rgb 0.9 0.76 0.55) 0.5) in
    let hazard : MaterialAdded := assets_add_material crumble.assets (material_unlit (color_rgb 1.0 0.32 0.22)) in
    let board : MaterialAdded := mat hazard.assets 0.93 0.88 0.72 in
    let planet : MaterialAdded :=
        assets_add_material board.assets
            (material_textured tex_stone.handle (color_rgb 1.0 1.0 1.0)) in
    { assets := planet.assets,
      looks := { cube := cube.handle, sphere := sphere.handle, cylinder := cyl.handle,
                 grass := grass.handle, stone := stone.handle, wood := wood.handle, gold := gold.handle,
                 pink := pink.handle, snout := snout.handle, ginger := ginger.handle,
                 ginger_dark := ginger_dark.handle, green := green.handle, white := white.handle, dark := dark.handle,
                 spark := spark.handle, flag_off := flag_off.handle, flag_on := flag_on.handle,
                 beacon := beacon.handle, sun := sun.handle, crumble := crumble.handle, hazard := hazard.handle,
                 board := board.handle, planet := planet.handle, models := models_empty : Looks }
      : Loaded }

/// The palette with the model library in `bytes` (`web/models/models.glb`).
/// An empty or unreadable file keeps the palette and an empty library, so a
/// spawn falls back to its placeholder.
pub def load_with_models (bytes : List U8) : Loaded :=
    let base : Loaded := load_base in
    let a : Assets := base.assets in
    let lk : Looks := base.looks in
    match models_of_glb a bytes {
        Pair.pair ms assets1 =>
            let lk1 : Looks := { lk with models := ms } in
            { assets := assets1, looks := lk1 : Loaded }
    }

/// The palette and primitive meshes, without model files (the boot level).
pub def load : Loaded := load_with_models List.empty

// ── Tags ────────────────────────────────────────────────────────────

/// A collectable spark. `Copy`.
#[derive Copy Clone]
pub struct Spark {
    value : I64
}

pub def spark_name : String := "mo.spark"

/// A checkpoint trigger: where Mo comes back, its order along the course,
/// and the flag to light when reached. `Copy`.
#[derive Copy Clone]
pub struct Post {
    respawn : Vec3,
    up : Vec3,
    index : I64,
    flag : Entity,
    lit : MeshComponent
}

pub def post_name : String := "mo.checkpoint"

/// The goal trigger. `Copy`.
#[derive Copy Clone]
pub struct Goal {
    reached : Bool
}

pub def goal_name : String := "mo.goal"

/// Spin about +y at `speed` rad/s, after a fixed `tilt`. `Copy`.
#[derive Copy Clone]
pub struct Spin {
    speed : F64,
    tilt : Quat
}

pub def spin_name : String := "mo.spin"

// ── Spawning ────────────────────────────────────────────────────────

/// An entity with a transform and a mesh; the caller adds the rest.
def shown (w : World) (p : Vec3) (r : Quat) (s : Vec3) (m : MeshHandle) (mt : MaterialHandle) : Spawned :=
    let e : Spawned := spawn_transform w (transform_new p r s) in
    { world := set_mesh e.world e.entity (mesh_component m mt), entity := e.entity : Spawned }

#[terminating es]
def despawn_kids (w : World) (es : List Entity) : World :=
    match es {
        List.empty => w,
        List.cons c rest => despawn_kids (despawn_tree w c) rest
    }

#[partial]
pub def despawn_tree (w : World) (e : Entity) : World :=
    despawn (despawn_kids w (children_of w e)) e

// ── Models ──────────────────────────────────────────────────────────

/// The material a model part's palette name means. Names come from
/// `games/mo-venture-assets/src/models.mo`; an unknown one is white.
pub def palette_material (lk : Looks) (name : String) : MaterialHandle :=
    if name == "pink" then lk.pink
    else if name == "snout" then lk.snout
    else if name == "ginger" then lk.ginger
    else if name == "ginger_dark" then lk.ginger_dark
    else if name == "green" then lk.green
    else if name == "white" then lk.white
    else if name == "dark" then lk.dark
    else if name == "spark" then lk.spark
    else if name == "gold" then lk.gold
    else if name == "flag_off" then lk.flag_off
    else if name == "flag_on" then lk.flag_on
    else if name == "beacon" then lk.beacon
    else if name == "sun" then lk.sun
    else if name == "crumble" then lk.crumble
    else if name == "hazard" then lk.hazard
    else if name == "board" then lk.board
    else if name == "stone" then lk.stone
    else if name == "wood" then lk.wood
    else if name == "grass" then lk.grass
    else lk.white

/// One model part under `parent`: its local TRS, mesh and palette material.
def attach_part (lk : Looks) (w : World) (parent : Entity) (p : ModelPart) : World :=
    let e : Spawned := spawn_transform_child w (transform_new (part_at p) (part_rot p) (part_scale p)) parent in
    let meshed : World := set_mesh e.world e.entity (mesh_component (part_mesh p) (palette_material lk (part_material p))) in
    if String.is_empty (part_name p) then meshed else set_name meshed e.entity (part_name p)

#[terminating ps]
def attach_parts (lk : Looks) (w : World) (parent : Entity) (ps : List ModelPart) : World :=
    match ps {
        List.empty => w,
        List.cons p rest => attach_parts lk (attach_part lk w parent p) parent rest
    }

/// The parts of model `tag` under `parent`; a missing model gets a plain
/// cube so the entity is never invisible.
pub def attach_model (lk : Looks) (w : World) (parent : Entity) (tag : String) : World :=
    match (find_model (models_list lk.models) tag) {
        Option.some m => attach_parts lk w parent (model_parts m),
        Option.none =>
            let e : Spawned := spawn_transform_child w (transform_new (vec3 0.0 0.0 0.0) quat_identity (vec3 1.0 1.0 1.0)) parent in
            set_mesh e.world e.entity (mesh_component lk.cube lk.white)
    }

/// A model root at `p` with rotation `r` and scale `s`, its parts below it.
pub def spawn_model_at (lk : Looks) (w : World) (tag : String) (p : Vec3) (r : Quat) (s : Vec3) : Spawned :=
    let root : Spawned := spawn_transform w (transform_new p r s) in
    let rw : World := root.world in
    let re : Entity := root.entity in
    { world := attach_model lk (set_name rw re tag) re tag, entity := re : Spawned }

def plat_material (lk : Looks) (k : I64) : MaterialHandle :=
    if k == kind_stone then lk.stone
    else if k == kind_wood then lk.wood
    else if k == kind_gold then lk.gold
    else if k == kind_climb then lk.green
    else if k == kind_crumble then lk.crumble
    else lk.grass

/// Rest at the centre, travel to `to`, rest there; played ping-pong, so
/// each end rests `2 * mover_dwell` s.
def mover_clip (p : Plat) : AnimClip := shuttle_clip p.center p.to

def shuttle_clip (a : Vec3) (b : Vec3) : AnimClip :=
    clip_timed (mover_dwell + mover_travel + mover_dwell)
        [anim_channel "" (track Property.prop_translation
            [key_vec3 0.0 a Easing.linear, key_vec3 mover_dwell a Easing.linear,
             key_vec3 (mover_dwell + mover_travel) b Easing.sine_in_out])]
        []

/// A crumbling platform's state: its home (to come back to), its size, how
/// long the player has stood on it (-1: not yet), and how long it has been
/// gone (-1: it is there). `rules.mo`'s `crumble_step` runs it. `Copy`.
#[derive Copy Clone]
pub struct Crumble {
    home : Vec3,
    half : Vec3,
    stood : F64,
    gone : F64
}

pub def crumble_name : String := "mo.crumble"

/// A hazard bar (touching it sends the player back). Carries the `Hazard`.
pub def hazard_name : String := "mo.hazard"

/// The collision layer hazards sit on (the bot's probes look for it).
pub def layer_hazard : I64 := 8

/// A tutorial sign. Carries the `Sign`.
pub def sign_name : String := "mo.sign"

def spawn_plat (lk : Looks) (w : World) (p : Plat) : World :=
    let e : Spawned := shown w p.center p.rot (v3_scale p.half 2.0) lk.cube (plat_material lk p.kind) in
    let w1 : World :=
        if p.kind == kind_climb
        then set_collider e.world e.entity
                 (collider_with_layers (collider (shape_box p.half)) (layer_world + layer_climb) layer_all)
        else set_collider e.world e.entity (collider (shape_box p.half)) in
    if p.moves
    then insert_component (set_animator w1 e.entity (animator (mover_clip p) LoopMode.loop_ping_pong))
             e.entity carrier_name (Any.any (carrier_at p.center))
    else if p.kind == kind_crumble
    then insert_component w1 e.entity crumble_name (Any.any { home := p.center, half := p.half, stood := 0.0 - 1.0, gone := 0.0 - 1.0 : Crumble })
    else w1

#[terminating ps]
def spawn_plats (lk : Looks) (w : World) (ps : List Plat) : World :=
    match ps {
        List.empty => w,
        List.cons p rest => spawn_plats lk (spawn_plat lk w p) rest
    }

def spark_tilt : Quat :=
    quat_mul (quat_from_axis_angle (vec3 1.0 0.0 0.0) 0.6154797) (quat_from_axis_angle (vec3 0.0 0.0 1.0) 0.7853982)

/// A spark's index in the level's list (a replay uses it to keep the ones
/// collected before the checkpoint).
pub def spark_index_name : String := "mo.spark_index"

def spawn_spark (lk : Looks) (w : World) (p : Vec3) (i : I64) : World :=
    let e : Spawned := spawn_model_at lk w "spark" p spark_tilt (vec3 0.32 0.32 0.32) in
    let w1 : World := set_collider e.world e.entity (collider_trigger (shape_sphere 0.5)) in
    let w2 : World := insert_component w1 e.entity spin_name (Any.any { speed := 2.5, tilt := spark_tilt : Spin }) in
    let w3 : World := insert_component w2 e.entity spark_name (Any.any { value := 1 : Spark }) in
    insert_component w3 e.entity spark_index_name (Any.any i)

#[terminating ps]
def spawn_sparks (lk : Looks) (w : World) (ps : List Vec3) (i : I64) : World :=
    match ps {
        List.empty => w,
        List.cons p rest => spawn_sparks lk (spawn_spark lk w p i) rest (i + 1)
    }

/// A checkpoint at platform-top point `p`: a trigger across the platform,
/// a post 1.8 to the side with a flag that lights when reached.
def spawn_post (lk : Looks) (w : World) (p : Vec3) (up0 : Vec3) (index : I64) : World :=
    let ul : F64 := v3_length up0 in
    let up : Vec3 := if ul < 0.000001 then v3_up else v3_scale up0 (1.0 / ul) in
    let side : Vec3 := v3_normalize (v3_cross up (vec3 0.0 0.0 1.0)) in
    let rot : Quat := look_quat up side in
    let root : Spawned := spawn_model_at lk w "post" p rot (vec3 1.0 1.0 1.0) in
    let rw : World := root.world in
    let re : Entity := root.entity in
    let flag_e : Entity :=
        match find_named rw re "flag" {
            Option.some f => f,
            Option.none => re
        } in
    let wf : World := set_animator rw flag_e (animator_at (animator flag_wave LoopMode.loop_ping_pong) (f64_of_i64 index * 0.37)) in
    let trig : Spawned := spawn_transform wf (transform_new (v3_add p (v3_scale up 1.0)) quat_identity (vec3 1.0 1.0 1.0)) in
    let w1 : World := set_collider trig.world trig.entity (collider_trigger (shape_box (vec3 2.5 1.0 0.6))) in
    let post : Post := { respawn := v3_add p (v3_scale up (mo_stand + 0.01)), up := up,
                         index := index, flag := flag_e,
                         lit := mesh_component lk.cube lk.flag_on : Post } in
    insert_component w1 trig.entity post_name (Any.any post)

#[terminating ps]
def spawn_posts (lk : Looks) (w : World) (ps : List Vec3) (lv : Level) (index : I64) : World :=
    match ps {
        List.empty => w,
        List.cons p rest =>
            spawn_posts lk (spawn_post lk w p (level_up_at lv p) index) rest lv (index + 1)
    }

/// A flag swinging a little about its pole (y), there and back.
def flag_wave : AnimClip :=
    anim_clip [anim_channel "" (track Property.prop_rotation
            [key_quat 0.0 (quat_from_axis_angle (vec3 0.0 1.0 0.0) (0.0 - 0.3)) Easing.linear,
             key_quat 0.8 (quat_from_axis_angle (vec3 0.0 1.0 0.0) 0.3) Easing.sine_in_out])]
         []

/// The gem part bobs between 2.0 and 2.35 along the goal root's local +y
/// (the root's rotation maps that to the surface normal).
def gem_bob_local : AnimClip :=
    anim_clip [anim_channel "" (track Property.prop_translation
            [key_vec3 0.0 (vec3 0.0 2.0 0.0) Easing.linear,
             key_vec3 0.9 (vec3 0.0 2.35 0.0) Easing.sine_in_out])]
         []

/// The goal at platform-top point `p`: a glowing pad, a gold cube spinning
/// and bobbing above it, and a trigger around both.
def spawn_goal_up (lk : Looks) (w : World) (p : Vec3) (up0 : Vec3) : World :=
    let ul : F64 := v3_length up0 in
    let up : Vec3 := if ul < 0.000001 then v3_up else v3_scale up0 (1.0 / ul) in
    let side : Vec3 := v3_normalize (v3_cross up (vec3 0.0 0.0 1.0)) in
    let rot : Quat := look_quat up side in
    let root : Spawned := spawn_model_at lk w "goal" p rot (vec3 1.0 1.0 1.0) in
    let rw : World := root.world in
    let re : Entity := root.entity in
    let w0 : World :=
        match find_named rw re "gem" {
            Option.none => rw,
            Option.some gem0 =>
                let gem : Entity := gem0 in
                let w1 : World := set_animator rw gem (animator gem_bob_local LoopMode.loop_ping_pong) in
                insert_component w1 gem spin_name (Any.any { speed := 1.5, tilt := spark_tilt : Spin })
        } in
    let trig : Spawned := spawn_transform w0 (transform_new (v3_add p (v3_scale up 1.5)) quat_identity (vec3 1.0 1.0 1.0)) in
    let w2 : World := set_collider trig.world trig.entity (collider_trigger (shape_box (vec3 1.2 1.5 1.2))) in
    insert_component w2 trig.entity goal_name (Any.any { reached := false : Goal })

/// The goal on a flat platform (`+y`).
def spawn_goal (lk : Looks) (w : World) (p : Vec3) : World :=
    spawn_goal_up lk w p v3_up

// ── Mo: Xiaozhu (a piggy) or Xiaomao (a kitty) ──────────────────────
//
// Hero identity and ability constants are in `hero.mo`.

/// Hero `h`'s parts under Mo's root `e`: the model file, not a part table.
pub def dress_mo (lk : Looks) (h : I64) (w : World) (e : Entity) : World :=
    attach_model lk w e (if h == hero_xiaomao then "hero_xiaomao" else "hero_xiaozhu")

/// Mo `e` re-dressed as hero `h`, in place: the old parts go, the new ones
/// are added. The root (capsule, state, position) is untouched, so a switch
/// mid-level keeps the run.
pub def redress_mo (lk : Looks) (h : I64) (w : World) (e : Entity) : World :=
    dress_mo lk h (despawn_all w (children_of w e)) e

/// Mo as hero `h` at ground point `p`, facing -z. The root carries the
/// capsule and the state; the look is children (`dress_mo`).
pub def spawn_mo_as_up (lk : Looks) (h : I64) (w : World) (p : Vec3) (up : Vec3) : Spawned :=
    let face : Vec3 := vec3 0.0 0.0 (0.0 - 1.0) in
    let facing : Vec3 := look_facing up face in
    let stand : Vec3 := v3_add p (v3_scale up (mo_stand + 0.01)) in
    let root : Spawned := spawn_transform w (transform_new stand (look_quat up face) (vec3 1.0 1.0 1.0)) in
    let e : Entity := root.entity in
    let s0 : MoState := mo_with_facing (mo_rest_up_for h up) facing in
    let w1 : World := set_mo (set_collider root.world e (mo_move_layers mo_shape)) e s0 in
    { world := dress_mo lk h w1 e, entity := e : Spawned }

pub def spawn_mo_as (lk : Looks) (h : I64) (w : World) (p : Vec3) : Spawned :=
    spawn_mo_as_up lk h w p v3_up

/// Xiaozhu Mo at `p`.
pub def spawn_mo (lk : Looks) (w : World) (p : Vec3) : Spawned := spawn_mo_as lk hero_xiaozhu w p

// ── Puzzle props ────────────────────────────────────────────────────

/// A breakable box (Xiaozhu's slam). Marker component, `Copy`.
pub def box_name : String := "mo.box"

/// A spin-trip switch (Xiaomao). Carries a `Switch`.
pub def switch_name : String := "mo.switch"

/// A gate a switch opens. Carries a `Gate`.
pub def gate_name : String := "mo.gate"

/// A box's half extents: 2.2 wide, 3.6 tall, 1.2 deep. Three side by side
/// wall off the 6-wide corridor, and 3.6 is above the ~3.1 a double jump
/// plus the air dash can reach -- the slam is the only way through.
pub def crate_half : Vec3 := vec3 1.1 1.8 0.6

/// A crate standing on `bs.at`: a wooden cube with a solid collider.
def spawn_box (lk : Looks) (w : World) (bs : BoxSpec) : World :=
    let half : Vec3 := box_extents bs in
    let centre : Vec3 := v3_add (box_at bs) (vec3 0.0 half.y 0.0) in
    let e : Spawned := spawn_model_at lk w "crate" centre quat_identity (v3_scale half 2.0) in
    insert_component (set_collider e.world e.entity (collider (shape_box half))) e.entity box_name (Any.any true)

#[terminating ps]
def spawn_boxes (lk : Looks) (w : World) (ps : List BoxSpec) : World :=
    match ps {
        List.empty => w,
        List.cons p rest => spawn_boxes lk (spawn_box lk w p) rest
    }

/// A switch at ground point `p`: a small pad with a glowing orb, and a
/// trigger the spin reaches.
def spawn_switch (lk : Looks) (w : World) (sw : Switch) : World :=
    let p : Vec3 := switch_pos sw in
    let root : Spawned := spawn_model_at lk w "switch" p quat_identity (vec3 1.0 1.0 1.0) in
    let trig : Spawned := spawn_transform root.world (transform_new (v3_add p (vec3 0.0 0.9 0.0)) quat_identity (vec3 1.0 1.0 1.0)) in
    let w1 : World := set_collider trig.world trig.entity (collider_trigger (shape_sphere 1.0)) in
    insert_component w1 trig.entity switch_name (Any.any sw)

#[terminating sws]
def spawn_switches (lk : Looks) (w : World) (sws : List Switch) : World :=
    match sws {
        List.empty => w,
        List.cons sw rest => spawn_switches lk (spawn_switch lk w sw) rest
    }

/// A gate: a tall bar with a solid collider, tagged with its switch id.
def spawn_gate (lk : Looks) (w : World) (g : Gate) : World :=
    let e : Spawned := spawn_model_at lk w "gate" (gate_pos g) quat_identity (v3_scale (gate_half g) 2.0) in
    let w1 : World := set_collider e.world e.entity (collider (shape_box (gate_half g))) in
    insert_component w1 e.entity gate_name (Any.any g)

#[terminating gs]
def spawn_gates (lk : Looks) (w : World) (gs : List Gate) : World :=
    match gs {
        List.empty => w,
        List.cons g rest => spawn_gates lk (spawn_gate lk w g) rest
    }

/// A hazard bar: glowing (unlit), shuttling like a mover, a trigger on
/// `layer_hazard`.
def spawn_hazard (lk : Looks) (w : World) (h : Hazard) : World :=
    let e : Spawned := spawn_model_at lk w "hazard" (hazard_at h) quat_identity (v3_scale (hazard_half h) 2.0) in
    let w1 : World := set_collider e.world e.entity
                          (collider_with_layers (collider_trigger (shape_box (hazard_half h))) layer_hazard layer_all) in
    let w2 : World := set_animator w1 e.entity (animator (shuttle_clip (hazard_at h) (hazard_to h)) LoopMode.loop_ping_pong) in
    insert_component w2 e.entity hazard_name (Any.any h)

#[terminating hs]
def spawn_hazards (lk : Looks) (w : World) (hs : List Hazard) : World :=
    match hs {
        List.empty => w,
        List.cons h rest => spawn_hazards lk (spawn_hazard lk w h) rest
    }

/// A tutorial sign: a post, a board facing the path (+z, toward the
/// player arriving from the start) and a small glowing marker above.
def spawn_sign (lk : Looks) (w : World) (sg : Sign) : World :=
    let p : Vec3 := sign_at sg in
    let root : Spawned := spawn_model_at lk w "sign" p quat_identity (vec3 1.0 1.0 1.0) in
    let rw : World := root.world in
    let re : Entity := root.entity in
    let w1 : World :=
        match find_named rw re "mark" {
            Option.none => rw,
            Option.some mark0 =>
                let mark : Entity := mark0 in
                insert_component rw mark spin_name (Any.any { speed := 1.5, tilt := spark_tilt : Spin })
        } in
    match find_named w1 re "board" {
        // A placeholder model has no named board: the root carries the sign.
        Option.none => insert_component w1 re sign_name (Any.any sg),
        Option.some board0 =>
            let board : Entity := board0 in
            insert_component w1 board sign_name (Any.any sg)
    }

#[terminating ss]
def spawn_signs (lk : Looks) (w : World) (ss : List Sign) : World :=
    match ss {
        List.empty => w,
        List.cons sg rest => spawn_signs lk (spawn_sign lk w sg) rest
    }

/// The sun's disc, tagged so `game.mo` can keep it out along the light.
pub def sun_name : String := "mo.sun"

def spawn_sun (lk : Looks) (w : World) : World :=
    let s : Spawned := shown w (vec3 0.0 60.0 (0.0 - 40.0)) quat_identity (vec3 7.0 7.0 7.0) lk.sphere lk.sun in
    insert_component s.world s.entity sun_name (Any.any true)

/// A spherical planetoid: a scaled sphere mesh and a solid sphere collider at
/// its gravity centre.
def spawn_planet (lk : Looks) (w : World) (p : Planet) : World :=
    let r : F64 := planet_radius p in
    let e : Spawned :=
        shown w (planet_centre p) quat_identity (vec3 (r * 2.0) (r * 2.0) (r * 2.0)) lk.sphere lk.planet in
    set_collider e.world e.entity (collider (shape_sphere r))

#[terminating ps]
def spawn_planets (lk : Looks) (w : World) (ps : List Planet) : World :=
    match ps {
        List.empty => w,
        List.cons p rest => spawn_planets lk (spawn_planet lk w p) rest
    }

/// A dynamic rigid-body prop. The body and the mesh share one entity.
def spawn_prop (lk : Looks) (w : World) (p : PropSpec) : World :=
    let half : Vec3 := prop_half p in
    let c := collider_with_layers (collider (shape_box half)) layer_prop layer_all in
    let b : RigidBody := body_from_collider c 1.0 in
    let s : Spawned := spawn_rigid_body w (transform_new (prop_at p) quat_identity (v3_scale half 2.0)) b in
    let w1 : World := set_collider s.world s.entity c in
    attach_model lk w1 s.entity "prop"

#[terminating ps]
def spawn_props (lk : Looks) (w : World) (ps : List PropSpec) : World :=
    match ps {
        List.empty => w,
        List.cons p rest => spawn_props lk (spawn_prop lk w p) rest
    }

/// An enemy at its ground point, standing 0.7 along the local up.
def spawn_enemy (lk : Looks) (w : World) (spec : EnemySpec) (up : Vec3) : World :=
    let at : Vec3 := enemy_at spec in
    let centre : Vec3 := v3_add at (v3_scale up 0.7) in
    let e : Spawned := spawn_transform w (transform_new centre (look_quat up (enemy_axis spec)) (vec3 1.0 1.0 1.0)) in
    let w1 : World := set_collider e.world e.entity
        (collider_with_layers (collider_trigger enemy_shape) layer_enemy layer_all) in
    let w2 : World := insert_component w1 e.entity enemy_name (Any.any (enemy_from_spec spec up)) in
    attach_model lk w2 e.entity (if enemy_kind spec == 1 then "robot_brute" else "robot_scout")

#[terminating es]
def spawn_enemies (lk : Looks) (w : World) (lv : Level) (es : List EnemySpec) : World :=
    match es {
        List.empty => w,
        List.cons spec rest =>
            let at : Vec3 := enemy_at spec in
            spawn_enemies lk (spawn_enemy lk w spec (level_up_at lv at)) lv rest
    }

/// A cannon marker. Touching its pad and pressing jump fires it.
pub def cannon_name : String := "mo.cannon"

def spawn_cannon (lk : Looks) (w : World) (c : Cannon) (up : Vec3) : World :=
    let at : Vec3 := cannon_at c in
    let root : Spawned := spawn_model_at lk w "cannon" at (look_quat up (cannon_dir c)) (vec3 1.0 1.0 1.0) in
    insert_component root.world root.entity cannon_name (Any.any c)

#[terminating cs]
def spawn_cannons (lk : Looks) (w : World) (lv : Level) (cs : List Cannon) : World :=
    match cs {
        List.empty => w,
        List.cons c rest =>
            spawn_cannons lk (spawn_cannon lk w c (level_up_at lv (cannon_at c))) lv rest
    }

/// The level's source list, or the flat campaign's uniform gravity when it
/// has no planetoids.
def sources_with_default (ss : List GravitySource) : List GravitySource :=
    match (ss) {
        List.empty => [default_uniform tune.gravity],
        List.cons x rest => List.cons x rest
    }

/// A whole level spawned into `w`, with Mo (as hero `h`) at the start.
pub def spawn_level_as (lk : Looks) (h : I64) (w : World) (lv : Level) : World :=
    let w0 : World := spawn_planets lk (spawn_props lk w (level_props lv)) (level_planets lv) in
    let srcs : List GravitySource := sources_with_default (level_gravity_sources lv) in
    let w1 : World := world_set_sources w0 (sources_of srcs) in
    let wp0 : World := spawn_plats lk w1 lv.plats in
    let w2 : World := spawn_plats lk wp0 lv.climbs in
    let w3 : World := spawn_boxes lk w2 lv.boxes in
    let w4 : World := spawn_switches lk w3 lv.switches in
    let w5 : World := spawn_gates lk w4 lv.gates in
    let w6 : World := spawn_sparks lk w5 lv.sparks 0 in
    let w7 : World := spawn_posts lk w6 lv.posts lv 1 in
    let w8 : World := spawn_goal_up lk w7 lv.goal (level_up_at lv lv.goal) in
    let w8h : World := spawn_hazards lk w8 lv.hazards in
    let w8s : World := spawn_signs lk w8h lv.signs in
    let w9 : World := spawn_sun lk w8s in
    let wc : World := spawn_cannons lk w9 lv (level_cannons lv) in
    let we : World := spawn_enemies lk wc lv (level_enemies lv) in
    let up0 : Vec3 := level_up_at lv lv.start in
    let player : Spawned := spawn_mo_as_up lk h we lv.start up0 in
    let wp : World := insert_component player.world player.entity player_name (Any.any true) in
    let side0 : Vec3 := v3_cross (vec3 1.0 0.0 0.0) up0 in
    let side1 : Vec3 :=
        if v3_length side0 < 0.0001
        then v3_cross (vec3 0.0 0.0 1.0) up0
        else side0 in
    let beside : Vec3 := v3_add lv.start (v3_scale (v3_normalize side1) 1.2) in
    let friend : Spawned := spawn_mo_as_up lk (hero_next h) wp beside (level_up_at lv beside) in
    insert_component friend.world friend.entity companion_name (Any.any true)

/// `spawn_level_as` with Xiaozhu.
pub def spawn_level (lk : Looks) (w : World) (lv : Level) : World := spawn_level_as lk hero_xiaozhu w lv

/// A whole level in a fresh world, with Mo at the start.
pub def level_world (lk : Looks) (lv : Level) : World := spawn_level lk empty_world lv

#[terminating es]
def despawn_all (w : World) (es : List Entity) : World :=
    match es {
        List.empty => w,
        List.cons e rest => despawn_all (despawn w e) rest
    }

/// Every level entity gone (they all have transforms; resources do not).
pub def clear_level (w : World) : World := despawn_all w (query_entities w [transform_name] [])
