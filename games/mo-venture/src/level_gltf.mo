// Mo Venture: a level as a glTF 2.0 scene, and back.
//
// EXPORT writes every piece of the level as a node with a real mesh, so the
// file opens in Blender or any glTF viewer looking like the level:
// platforms and walls are scaled cubes, sparks small cubes, posts and the
// goal cylinders, switches spheres. What the game needs and a mesh cannot
// say goes in each node's `extras` (`{"mo": "plat", "kind": 2, ...}`) and in
// the scene's (`name`, `kill_y`, the autopilot's `route`, the `sky`).
//
// IMPORT reads those extras back (a node's TRANSLATION and SCALE are the
// truth for its position and size, so moving a platform in Blender moves it
// in the game). A glTF that never came from here still imports: every mesh
// node becomes a static platform the size of its world-space bounds, the
// start is on top of the first one and the goal on the farthest one, so any
// scene of boxes is a playable level.

use std::derive {}

use init::copy {Copy}
use init::shared {Shared}
use init::clone {Clone}
use forge_math {
    Vec3, vec3, v3_add, v3_sub, v3_scale, v3_length, Quat, quat, quat_identity, Mat4, Mat4Trs, mat4_to_trs,
    f64_abs,
    mat4_transform_point, mat4_translation, mat4_col_x, mat4_col_y, mat4_col_z, Vec4
}
use forge_render {mesh_cube, mesh_sphere, mesh_cylinder}
use forge_gltf {
    Jv, jv_num, jv_int, jv_str, jv_bool, jv_arr, jv_obj, jv_nums, kv, jv_get, jv_items, jv_as_num,
    jv_num_or, jv_int_or, jv_str_or, jv_bool_or, jv_nums_of, jv_list_of,
    GltfOut, gltf_empty, Added, gltf_node_count, gltf_add_mesh, gltf_add_material, gltf_node, gltf_add_node,
    gltf_text, gltf_glb, gltf_read_buf,
    GltfIn, gltf_read, gltf_doc, gltf_nodes, NodeIn, node_mesh, node_extras, node_local, gltf_scene_extras,
    gltf_world_matrices, gltf_material_color, gltf_mesh
}
use lib::level {
    Level, Plat, plat, mover, plat_full, Way, way, Switch, switch_at, Gate, gate_box, LevelSky, level_sky_new,
    level_new, level_puzzles, level_with_sky, sky_noon, sky_space, kind_grass, kind_stone, kind_wood, kind_gold, kind_climb,
    kind_crumble, Hazard, hazard, hazard_at, hazard_half, hazard_to, Sign, sign, sign_at, sign_title, sign_body,
    level_obstacles, Planet, planet, EnemySpec, enemy_spec, Cannon, cannon, PropSpec, prop,
    level_with_world, level_planets, level_enemies, level_cannons, level_props, level_void_fall,
    BoxSpec, box_at, box_extents, box_center, box_spec
}
use std::buf {Buf}

// ── Export ──────────────────────────────────────────────────────────

/// The palette (the same colours as `look.mo`), in material order:
/// grass, stone, wood, gold, climb, spark, post, goal, gate, switch, box.
def palette : List (List F64) :=
    [ [0.36, 0.74, 0.32], [0.62, 0.63, 0.68], [0.72, 0.52, 0.32], [0.95, 0.78, 0.26], [0.35, 0.85, 0.35],
      [1.0, 0.92, 0.35], [0.97, 0.97, 0.97], [0.45, 0.95, 1.0], [0.62, 0.63, 0.68], [0.45, 0.95, 1.0],
      [0.72, 0.52, 0.32], [0.78, 0.66, 0.48], [1.0, 0.32, 0.22], [0.93, 0.88, 0.72] ]

def mat_spark : I64 := 5
def mat_post : I64 := 6
def mat_goal : I64 := 7
def mat_gate : I64 := 8
def mat_switch : I64 := 9
def mat_box : I64 := 10
def mat_crumble : I64 := 11
def mat_hazard : I64 := 12
def mat_board : I64 := 13

#[terminating]
def add_palette (g : GltfOut) (cs : List (List F64)) (i : I64) : GltfOut :=
    match cs {
        List.empty => g,
        List.cons c rest =>
            let sc : Shared (List F64) := Shared.of c in
            let r : F64 := nth0 sc 0 in
            let gr : F64 := nth0 sc 1 in
            let b : F64 := nth0 sc 2 in
            let a : Added := gltf_add_material g (String.concat "mo " (I64.to_string i)) r gr b 1.0 (i == mat_goal || i == mat_switch || i == mat_hazard) 0.85 in
            add_palette a.g rest (i + 1)
    }

def nth0 (s : Shared (List F64)) (i : I64) : F64 :=
    match List.get i (Shared.get s) { Option.some v => v, Option.none => 0.0 }

/// Meshes, one per (shape, material): cubes in materials 0..10 (indices
/// 0..10), then a cylinder for posts (11), one for the goal (12) and a
/// sphere for switches (13).
#[terminating]
def add_cubes (g : GltfOut) (i : I64) : GltfOut :=
    if i > 10 then g
    else
        let a : Added := gltf_add_mesh g (String.concat "cube " (I64.to_string i)) (mesh_cube 0.5) i in
        add_cubes a.g (i + 1)

def mesh_post : I64 := 11
def mesh_goal : I64 := 12
def mesh_switch : I64 := 13
def mesh_crumble : I64 := 14
def mesh_hazard : I64 := 15
def mesh_board : I64 := 16

def base_doc : GltfOut :=
    let g0 : GltfOut := add_cubes (add_palette gltf_empty palette 0) 0 in
    let a1 : Added := gltf_add_mesh g0 "post" (mesh_cylinder 0.5 1.0 16) mat_post in
    let a2 : Added := gltf_add_mesh a1.g "goal" (mesh_cylinder 0.5 1.0 16) mat_goal in
    let a3 : Added := gltf_add_mesh a2.g "switch" (mesh_sphere 0.5 10 16) mat_switch in
    let a4 : Added := gltf_add_mesh a3.g "crumble" (mesh_cube 0.5) mat_crumble in
    let a5 : Added := gltf_add_mesh a4.g "hazard" (mesh_cube 0.5) mat_hazard in
    let a6 : Added := gltf_add_mesh a5.g "board" (mesh_cube 0.5) mat_board in
    a6.g

/// A level's positions and directions are stored to 1e-6. A normalized
/// vector's full `F64.to_string` can be a 17-digit decimal that the
/// toolchain's write/parse pair moves by an ulp, which makes an
/// export -> import -> export trip differ in the last digits (the round-trip
/// test compares the text). Rounding first makes the file stable, and 1e-6 is
/// far below the game's scale.
def num6 (x : F64) : F64 := F64.round (x * 1000000.0) / 1000000.0

def v3j (v : Vec3) : Jv := jv_nums [num6 v.x, num6 v.y, num6 v.z]

/// `v` with each component quantized to 1e-6 (see `num6`).
def v3_6 (v : Vec3) : Vec3 := vec3 (num6 v.x) (num6 v.y) (num6 v.z)

/// A rotation quantized to 1e-6 and in canonical sign: a matrix decomposes to
/// `q` or `-q`, and the same rotation must export to the same text either way.
def q4_6 (q : Quat) : Quat :=
    let flip : Bool :=
        if f64_abs q.x > 0.000001 then q.x < 0.0
        else if f64_abs q.y > 0.000001 then q.y < 0.0
        else if f64_abs q.z > 0.000001 then q.z < 0.0
        else q.w < 0.0 in
    let s : F64 := if flip then 0.0 - 1.0 else 1.0 in
    quat (num6 (q.x * s)) (num6 (q.y * s)) (num6 (q.z * s)) (num6 (q.w * s))

def one : Vec3 := vec3 1.0 1.0 1.0

/// Add one node; the builder threads through. The node's transform (which the
/// glTF writer stores directly, not through `v3j`) is quantized too.
def put_rot (g : GltfOut) (name : String) (mesh : I64) (at : Vec3) (rot : Quat) (scale : Vec3) (extras : Jv) : GltfOut :=
    let a : Added := gltf_add_node g (gltf_node name mesh (v3_6 at) (q4_6 rot) (v3_6 scale) List.empty extras) in
    a.g

def put (g : GltfOut) (name : String) (mesh : I64) (at : Vec3) (scale : Vec3) (extras : Jv) : GltfOut :=
    put_rot g name mesh at quat_identity scale extras

def kind_mesh (k : I64) : I64 := if k == kind_crumble then mesh_crumble else if k >= 0 && k <= 4 then k else 0

#[terminating]
def put_plats (g : GltfOut) (ps : List Plat) (tag : String) (i : I64) : GltfOut :=
    match ps {
        List.empty => g,
        List.cons p rest =>
            let q : Quat := q4_6 p.rot in
            let ex : Jv := jv_obj [kv "mo" (jv_str tag), kv "kind" (jv_int p.kind), kv "moves" (jv_bool p.moves),
                                   kv "to" (v3j p.to), kv "rot" (jv_nums [q.x, q.y, q.z, q.w])] in
            put_plats (put_rot g (String.concat tag (I64.to_string i)) (kind_mesh p.kind) p.center p.rot
                           (v3_scale p.half 2.0) ex) rest tag (i + 1)
    }

#[terminating]
def put_points (g : GltfOut) (ps : List Vec3) (tag : String) (mesh : I64) (scale : Vec3) (i : I64) : GltfOut :=
    match ps {
        List.empty => g,
        List.cons p rest =>
            put_points (put g (String.concat tag (I64.to_string i)) mesh p scale (jv_obj [kv "mo" (jv_str tag)])) rest tag mesh scale (i + 1)
    }

#[terminating]
def put_switches (g : GltfOut) (ss : List Switch) (i : I64) : GltfOut :=
    match ss {
        List.empty => g,
        List.cons s rest =>
            put_switches (put g (String.concat "switch" (I64.to_string i)) mesh_switch s.at (vec3 0.9 0.9 0.9)
                              (jv_obj [kv "mo" (jv_str "switch"), kv "gate" (jv_int s.gate)])) rest (i + 1)
    }

#[terminating]
def put_gates (g : GltfOut) (gs : List Gate) (i : I64) : GltfOut :=
    match gs {
        List.empty => g,
        List.cons gt rest =>
            put_gates (put g (String.concat "gate" (I64.to_string i)) mat_gate gt.at (v3_scale gt.half 2.0)
                           (jv_obj [kv "mo" (jv_str "gate"), kv "gate" (jv_int gt.gate)])) rest (i + 1)
    }

#[terminating]
def range_from (i : I64) (n : I64) : List I64 := if i >= n then List.empty else List.cons i (range_from (i + 1) n)

#[terminating]
def put_hazards (g : GltfOut) (hs : List Hazard) (i : I64) : GltfOut :=
    match hs {
        List.empty => g,
        List.cons h rest =>
            put_hazards (put g (String.concat "hazard" (I64.to_string i)) mesh_hazard (hazard_at h) (v3_scale (hazard_half h) 2.0)
                             (jv_obj [kv "mo" (jv_str "hazard"), kv "to" (v3j (hazard_to h))])) rest (i + 1)
    }

#[terminating]
def put_signs (g : GltfOut) (ss : List Sign) (i : I64) : GltfOut :=
    match ss {
        List.empty => g,
        List.cons sg rest =>
            put_signs (put g (String.concat "sign" (I64.to_string i)) mesh_board (sign_at sg) (vec3 1.1 0.7 0.08)
                           (jv_obj [kv "mo" (jv_str "sign"), kv "title" (jv_str (sign_title sg)), kv "body" (jv_str (sign_body sg))])) rest (i + 1)
    }

def sky_jv (s : LevelSky) : Jv :=
    jv_obj [kv "sun" (v3j s.sun), kv "tint" (v3j s.tint), kv "sky" (v3j s.sky), kv "ground" (v3j s.ground),
            kv "fog" (jv_nums [s.fog_near, s.fog_far]),
            kv "horizon" (v3j s.horizon), kv "zenith" (v3j s.zenith), kv "planet_dir" (v3j s.planet_dir),
            kv "planet_color" (v3j s.planet_color), kv "planet_size" (jv_num s.planet_size)]

def route_jv (r : List Way) : Jv :=
    jv_arr (List.map (fn (w : Way) => jv_nums [num6 w.at.x, num6 w.at.y, num6 w.at.z, I64.to_f64 w.act]) r)

#[terminating]
def put_planets (g : GltfOut) (ps : List Planet) (i : I64) : GltfOut :=
    match ps {
        List.empty => g,
        List.cons p rest =>
            let r : F64 := p.radius in
            let ex : Jv := jv_obj [kv "mo" (jv_str "planet"), kv "radius" (jv_num r),
                                   kv "surface_g" (jv_num p.surface_g), kv "field_radius" (jv_num p.field_radius)] in
            put_planets (put g (String.concat "planet" (I64.to_string i)) mesh_switch p.centre
                             (vec3 (r * 2.0) (r * 2.0) (r * 2.0)) ex) rest (i + 1)
    }

#[terminating]
def put_enemies (g : GltfOut) (es : List EnemySpec) (i : I64) : GltfOut :=
    match es {
        List.empty => g,
        List.cons e rest =>
            let ex : Jv := jv_obj [kv "mo" (jv_str "enemy"), kv "axis" (v3j e.axis), kv "range" (jv_num e.range),
                                   kv "speed" (jv_num e.speed), kv "chase" (jv_num e.chase), kv "kind" (jv_int e.kind)] in
            put_enemies (put g (String.concat "enemy" (I64.to_string i)) mesh_switch e.at (vec3 0.8 0.8 0.8) ex) rest (i + 1)
    }

#[terminating]
def put_cannons (g : GltfOut) (cs : List Cannon) (i : I64) : GltfOut :=
    match cs {
        List.empty => g,
        List.cons c rest =>
            let ex : Jv := jv_obj [kv "mo" (jv_str "cannon"), kv "dir" (v3j c.dir), kv "speed" (jv_num c.speed)] in
            put_cannons (put g (String.concat "cannon" (I64.to_string i)) mesh_post c.at (vec3 0.5 1.0 0.5) ex) rest (i + 1)
    }

#[terminating]
def put_props (g : GltfOut) (ps : List PropSpec) (i : I64) : GltfOut :=
    match ps {
        List.empty => g,
        List.cons p rest =>
            let ex : Jv := jv_obj [kv "mo" (jv_str "prop"), kv "half" (v3j p.half), kv "kind" (jv_int p.kind)] in
            put_props (put g (String.concat "prop" (I64.to_string i)) mat_box p.at (v3_scale p.half 2.0) ex) rest (i + 1)
    }

#[terminating]
def put_boxes (g : GltfOut) (bs : List BoxSpec) (i : I64) : GltfOut :=
    match bs {
        List.empty => g,
        List.cons b rest =>
            put_boxes (put g (String.concat "box" (I64.to_string i)) mat_box (box_center b)
                           (v3_scale (box_extents b) 2.0) (jv_obj [kv "mo" (jv_str "box")])) rest (i + 1)
    }

/// The level's nodes and scene extras, before serialization.
def level_built (lv : Level) : Pair GltfOut Jv :=
    let g1 : GltfOut := put_plats base_doc lv.plats "plat" 0 in
    let g2 : GltfOut := put_plats g1 lv.climbs "climb" 0 in
    let g3 : GltfOut := put_boxes g2 lv.boxes 0 in
    let g4 : GltfOut := put_switches g3 lv.switches 0 in
    let g5 : GltfOut := put_gates g4 lv.gates 0 in
    let g6 : GltfOut := put_points g5 lv.sparks "spark" mat_spark (vec3 0.32 0.32 0.32) 0 in
    let g7 : GltfOut := put_points g6 lv.posts "post" mesh_post (vec3 0.12 2.0 0.12) 0 in
    let g8 : GltfOut := put g7 "goal" mesh_goal lv.goal (vec3 2.2 0.1 2.2) (jv_obj [kv "mo" (jv_str "goal")]) in
    let g8h : GltfOut := put_hazards g8 lv.hazards 0 in
    let g8s : GltfOut := put_signs g8h lv.signs 0 in
    let g8p : GltfOut := put_planets g8s lv.planets 0 in
    let g8e : GltfOut := put_enemies g8p lv.enemies 0 in
    let g8c : GltfOut := put_cannons g8e lv.cannons 0 in
    let g8r : GltfOut := put_props g8c lv.props 0 in
    let g9 : GltfOut := put g8r "start" (0 - 1) lv.start one (jv_obj [kv "mo" (jv_str "start")]) in
    let extras : Jv := jv_obj [kv "mo_level" (jv_int 1), kv "name" (jv_str lv.name), kv "kill_y" (jv_num lv.kill_y),
                               kv "route" (route_jv lv.route), kv "sky" (sky_jv lv.sky),
                               kv "void" (jv_bool lv.void_fall)] in
    Pair.pair g9 extras

/// `lv` as a `.gltf` document's text.
pub def level_to_gltf (lv : Level) : String :=
    match level_built lv {
        Pair.pair g0 ex =>
            let g : GltfOut := g0 in
            gltf_text g (range_from 0 (gltf_node_count g)) ex
    }

/// `lv` as a Binary glTF file's bytes.
pub def level_to_glb (lv : Level) : List U8 :=
    match level_built lv {
        Pair.pair g0 ex =>
            let g : GltfOut := g0 in
            gltf_glb g (range_from 0 (gltf_node_count g)) ex
    }

// ── Import ──────────────────────────────────────────────────────────

/// The pieces as they are read, collected in reverse.
struct Parts {
    plats : List Plat,
    climbs : List Plat,
    boxes : List BoxSpec,
    switches : List Switch,
    gates : List Gate,
    sparks : List Vec3,
    posts : List Vec3,
    goal : Option Vec3,
    start : Option Vec3,
    hazards : List Hazard,
    signs : List Sign,
    planets : List Planet,
    enemies : List EnemySpec,
    cannons : List Cannon,
    props : List PropSpec,
    void_fall : Bool
}

instance Copy Parts {
    def copy (p : Parts) : Pair Parts Parts := Pair.pair p p
}

def parts_empty : Parts :=
    { plats := List.empty, climbs := List.empty, boxes := List.empty, switches := List.empty, gates := List.empty,
      sparks := List.empty, posts := List.empty, goal := Option.none, start := Option.none,
      hazards := List.empty, signs := List.empty, planets := List.empty, enemies := List.empty,
      cannons := List.empty, props := List.empty, void_fall := false : Parts }

def col_len (c : Vec4) : F64 := v3_length (vec3 c.x c.y c.z)

/// A node's world position and per-axis scale (rotation is ignored: level
/// pieces are axis-aligned boxes).
def scale_of (m : Mat4) : Vec3 :=
    vec3 (col_len (mat4_col_x m)) (col_len (mat4_col_y m)) (col_len (mat4_col_z m))

def v3_of (xs : List F64) (d : Vec3) : Vec3 :=
    let s : Shared (List F64) := Shared.of xs in
    if List.length (Shared.get s) >= 3 then vec3 (nth0 s 0) (nth0 s 1) (nth0 s 2) else d

/// A quaternion from `extras` (a node's written rotation), else `d`.
def q4_of (xs : List F64) (d : Quat) : Quat :=
    let s : Shared (List F64) := Shared.of xs in
    if List.length (Shared.get s) >= 4
    then quat (nth0 s 0) (nth0 s 1) (nth0 s 2) (nth0 s 3)
    else d

/// One node with `mo` extras into the parts.
def take_tagged (p : Parts) (tag : String) (ex : Jv) (at : Vec3) (half : Vec3) (rot : Quat) : Parts :=
    if tag == "plat" || tag == "climb" then
        let k : I64 := jv_int_or ex "kind" (if tag == "climb" then kind_climb else kind_grass) in
        let moves : Bool := jv_bool_or ex "moves" false in
        let to : Vec3 := if moves then v3_of (jv_nums_of ex "to") at else at in
        let r : Quat := q4_of (jv_nums_of ex "rot") rot in
        let pl : Plat := plat_full at half k to moves r in
        if tag == "plat" then { p with plats := List.cons pl p.plats } else { p with climbs := List.cons pl p.climbs }
    else if tag == "box" then
        { p with boxes := List.cons (box_spec (vec3 at.x (at.y - half.y) at.z) half) p.boxes }
    else if tag == "switch" then { p with switches := List.cons (switch_at at.x at.y at.z (jv_int_or ex "gate" 0)) p.switches }
    else if tag == "gate" then { p with gates := List.cons (gate_box at.x at.y at.z half.x half.y half.z (jv_int_or ex "gate" 0)) p.gates }
    else if tag == "spark" then { p with sparks := List.cons at p.sparks }
    else if tag == "post" then { p with posts := List.cons at p.posts }
    else if tag == "goal" then { p with goal := Option.some at }
    else if tag == "start" then { p with start := Option.some at }
    else if tag == "hazard" then
        let to : Vec3 := v3_of (jv_nums_of ex "to") at in
        { p with hazards := List.cons (hazard at.x at.y at.z half.x half.y half.z to.x to.y to.z) p.hazards }
    else if tag == "sign" then
        { p with signs := List.cons (sign at.x at.y at.z (jv_str_or ex "title" "") (jv_str_or ex "body" "")) p.signs }
    else if tag == "planet" then
        let r : F64 := jv_num_or ex "radius" half.x in
        { p with planets := List.cons
            (planet at (if r > 0.000001 then r else 1.0) (jv_num_or ex "surface_g" 25.0)
                (jv_num_or ex "field_radius" 40.0)) p.planets }
    else if tag == "enemy" then
        let axis : Vec3 := v3_of (jv_nums_of ex "axis") (vec3 0.0 0.0 1.0) in
        { p with enemies := List.cons
            (enemy_spec at axis (jv_num_or ex "range" 2.0) (jv_num_or ex "speed" 1.2)
                (jv_num_or ex "chase" 6.0) (jv_int_or ex "kind" 0)) p.enemies }
    else if tag == "cannon" then
        { p with cannons := List.cons
            (cannon at (v3_of (jv_nums_of ex "dir") (vec3 0.0 0.0 (0.0 - 1.0)))
                (jv_num_or ex "speed" 30.0)) p.cannons }
    else if tag == "prop" then
        { p with props := List.cons
            (prop at (v3_of (jv_nums_of ex "half") half) (jv_int_or ex "kind" 0)) p.props }
    else p

/// A plain mesh node: a static platform the size of its world bounds.
def take_mesh (g : GltfIn) (p : Parts) (mesh : I64) (m : Mat4) : Parts :=
    match mesh_bounds_of g mesh {
        Option.none => p,
        Option.some b =>
            match b {
                Pair.pair lo hi =>
                    let corners : Pair Vec3 Vec3 := world_box m lo hi in
                    match corners {
                        Pair.pair wlo0 whi0 =>
                            let wlo : Vec3 := wlo0 in
                            let whi : Vec3 := whi0 in
                            let c : Vec3 := v3_scale (v3_add wlo whi) 0.5 in
                            let h : Vec3 := v3_scale (v3_sub whi wlo) 0.5 in
                            { p with plats := List.cons (plat c.x c.y c.z h.x h.y h.z (mesh_kind g mesh)) p.plats }
                    }
            }
    }

/// Green-ish meshes are grass, the rest stone.
def mesh_kind (g : GltfIn) (mesh : I64) : I64 :=
    match gltf_mesh g mesh {
        Result.err _ => kind_stone,
        Result.ok mp =>
            match mp {
                Pair.pair _ mat =>
                    let sc : Shared (List F64) := Shared.of (gltf_material_color g mat) in
                    if nth0 sc 1 > nth0 sc 0 && nth0 sc 1 > nth0 sc 2 then kind_grass else kind_stone
            }
    }

/// POSITION's min/max for a mesh's first primitive.
def mesh_bounds_of (g : GltfIn) (mesh : I64) : Option (Pair Vec3 Vec3) :=
    match List.get mesh (jv_list_of (gltf_doc g) "meshes") {
        Option.none => Option.none,
        Option.some m =>
            match List.first (jv_list_of m "primitives") {
                Option.none => Option.none,
                Option.some prim =>
                    match jv_get prim "attributes" {
                        Option.none => Option.none,
                        Option.some attrs =>
                            let ai : I64 := jv_int_or attrs "POSITION" (0 - 1) in
                            match List.get ai (jv_list_of (gltf_doc g) "accessors") {
                                Option.none => Option.none,
                                Option.some acc0 =>
                                    let acc : Jv := acc0 in
                                    let lo : Vec3 := v3_of (jv_nums_of acc "min") (vec3 (0.0 - 0.5) (0.0 - 0.5) (0.0 - 0.5)) in
                                    let hi : Vec3 := v3_of (jv_nums_of acc "max") (vec3 0.5 0.5 0.5) in
                                    Option.some (Pair.pair lo hi)
                            }
                    }
            }
    }

def mn (a : F64) (b : F64) : F64 := if a < b then a else b

def mx (a : F64) (b : F64) : F64 := if a > b then a else b

/// The world-space box around the 8 transformed corners of `lo..hi`.
def world_box (m : Mat4) (lo : Vec3) (hi : Vec3) : Pair Vec3 Vec3 :=
    world_box_go m lo hi 0 (vec3 1000000000.0 1000000000.0 1000000000.0) (vec3 (0.0 - 1000000000.0) (0.0 - 1000000000.0) (0.0 - 1000000000.0))

#[terminating]
def world_box_go (m : Mat4) (lo : Vec3) (hi : Vec3) (i : I64) (a : Vec3) (b : Vec3) : Pair Vec3 Vec3 :=
    if i >= 8 then Pair.pair a b
    else
        let c : Vec3 := vec3 (if I64.rem i 2 == 0 then lo.x else hi.x)
                             (if I64.rem (I64.div i 2) 2 == 0 then lo.y else hi.y)
                             (if I64.rem (I64.div i 4) 2 == 0 then lo.z else hi.z) in
        let w : Vec3 := mat4_transform_point m c in
        world_box_go m lo hi (i + 1) (vec3 (mn a.x w.x) (mn a.y w.y) (mn a.z w.z)) (vec3 (mx b.x w.x) (mx b.y w.y) (mx b.z w.z))

#[terminating]
def gather_parts (g : GltfIn) (nodes : Shared (List NodeIn)) (ws : List (Pair I64 Mat4)) (p : Parts) : Parts :=
    match ws {
        List.empty => p,
        List.cons pr rest =>
            match pr {
                Pair.pair i m0 =>
                    let m : Mat4 := m0 in
                    match List.get i (Shared.get nodes) {
                        Option.none => gather_parts g nodes rest p,
                        Option.some n0 =>
                            let n : NodeIn := n0 in
                            let tag : String := jv_str_or (node_extras n) "mo" "" in
                            let tr : Mat4Trs := mat4_to_trs m in
                            let p1 : Parts :=
                                if String.is_empty tag
                                then (if node_mesh n >= 0 then take_mesh g p (node_mesh n) m else p)
                                else take_tagged p tag (node_extras n) tr.translation (v3_scale tr.scale 0.5) tr.rotation in
                            gather_parts g nodes rest p1
                    }
            }
    }

def sky_of (j : Jv) : LevelSky :=
    match jv_get j "sky" {
        Option.none => sky_noon,
        Option.some s0 =>
            let s : Jv := s0 in
            let d : LevelSky := sky_noon in
            let fog : Shared (List F64) := Shared.of (jv_nums_of s "fog") in
            sky_space
                (level_sky_new (v3_of (jv_nums_of s "sun") d.sun) (v3_of (jv_nums_of s "tint") d.tint)
                    (v3_of (jv_nums_of s "sky") d.sky) (v3_of (jv_nums_of s "ground") d.ground)
                    (if List.length (Shared.get fog) >= 2 then nth0 fog 0 else 45.0)
                    (if List.length (Shared.get fog) >= 2 then nth0 fog 1 else 140.0))
                (v3_of (jv_nums_of s "horizon") d.horizon) (v3_of (jv_nums_of s "zenith") d.zenith)
                (v3_of (jv_nums_of s "planet_dir") d.planet_dir) (v3_of (jv_nums_of s "planet_color") d.planet_color)
                (jv_num_or s "planet_size" d.planet_size)
    }

#[terminating]
def route_of (xs : List Jv) : List Way :=
    match xs {
        List.empty => List.empty,
        List.cons w rest =>
            let s : Shared (List F64) := Shared.of (nums_of_items (jv_items w)) in
            if List.length (Shared.get s) >= 4
            then List.cons (way (nth0 s 0) (nth0 s 1) (nth0 s 2) (F64.to_i64 (nth0 s 3))) (route_of rest)
            else route_of rest
    }

#[terminating]
def nums_of_items (xs : List Jv) : List F64 :=
    match xs {
        List.empty => List.empty,
        List.cons x rest => match jv_as_num x { Option.some n => List.cons n (nums_of_items rest), Option.none => nums_of_items rest }
    }

def plat_top_at (p : Plat) : Vec3 := vec3 p.center.x (p.center.y + p.half.y) p.center.z

/// The platform top farthest from `s` (the default goal).
#[terminating]
def farthest (ps : List Plat) (s : Vec3) (best : Vec3) (d : F64) : Vec3 :=
    match ps {
        List.empty => best,
        List.cons p rest =>
            let t : Vec3 := plat_top_at p in
            let dd : F64 := v3_length (v3_sub t s) in
            if dd > d then farthest rest s t dd else farthest rest s best d
    }

#[terminating]
def lowest (ps : List Plat) (y : F64) : F64 :=
    match ps {
        List.empty => y,
        List.cons p rest => lowest rest (mn y (p.center.y - p.half.y))
    }

/// A `.gltf` document's text as a level (see the header for what a foreign
/// file becomes).
pub def level_of_gltf (text : String) : Result String Level :=
    match gltf_read text {
        Result.err e => Result.err e,
        Result.ok g => level_of_in g
    }

/// A Binary glTF file's bytes as a level.
pub def level_of_glb_buf (b : Shared (Buf U8)) : Result String Level :=
    match gltf_read_buf b {
        Result.err e => Result.err e,
        Result.ok g => level_of_in g
    }

/// A parsed document as a level.
pub def level_of_in (g : GltfIn) : Result String Level :=
            let p : Parts := gather_parts g (Shared.of (gltf_nodes g)) (List.reverse (gltf_world_matrices g)) parts_empty in
            let plats : Shared (List Plat) := Shared.of (List.reverse p.plats) in
            let first_opt : Option Plat := List.first (Shared.get plats) in
            let firsts : Shared (Option Plat) := Shared.of first_opt in
            let has_first : Bool :=
                match (Shared.get firsts) { Option.some _ => true, Option.none => false } in
            let has_planets : Bool :=
                match p.planets { List.empty => false, List.cons _ _ => true } in
            let has_any : Bool := has_first || has_planets in
            if Bool.not has_any
            then Result.err "the scene has no platforms or planetoids (no mesh nodes)"
            else
                let ex : Jv := gltf_scene_extras g in
                let start : Vec3 :=
                    match p.start {
                        Option.some s => s,
                        Option.none =>
                            match (Shared.get firsts) {
                                Option.some f => plat_top_at f,
                                Option.none => vec3 0.0 0.0 0.0
                            }
                    } in
                let goal : Vec3 :=
                    match p.goal {
                        Option.some s => s,
                        Option.none => farthest (Shared.get plats) start start 0.0
                    } in
                let kill : F64 := jv_num_or ex "kill_y" (lowest (Shared.get plats) 0.0 - 8.0) in
                let base : Level :=
                    level_new (jv_str_or ex "name" "Imported level") (Clone.clone plats) (List.reverse p.sparks)
                        (List.reverse p.posts) goal start kill (route_of (jv_list_of ex "route")) in
                let full : Level :=
                    level_puzzles base (List.reverse p.climbs) (List.reverse p.boxes) (List.reverse p.switches) (List.reverse p.gates) in
                let withw : Level :=
                    level_with_world full (List.reverse p.planets) (List.reverse p.enemies)
                        (List.reverse p.cannons) (List.reverse p.props) (jv_bool_or ex "void" false) in
                Result.ok (level_obstacles (level_with_sky withw (sky_of ex)) (List.reverse p.hazards) (List.reverse p.signs))
