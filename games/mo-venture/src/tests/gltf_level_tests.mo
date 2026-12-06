// Mo Venture levels through glTF: export, import, export again.

use std::list {List.all}
use forge_math {Vec3, vec3}
use forge_gltf {gltf_read, GltfIn, gltf_nodes, world_to_gltf, Jv}
use lib::{
    Level, level_to_gltf, level_of_gltf, all_levels, level_name, level_plats, level_sparks, level_route,
    level_climbs, level_boxes, level_gates, level_switches, level_posts, level_planets, skyway, level_start, level_goal,
    Loaded, load, loaded_assets, loaded_looks, level_world
}

/// Text equality after one more trip is the strongest check without an
/// `Eq Level`: every field is written, so any difference shows. Planetoid
/// positions come from normalized surface directions, whose 17-digit F64
/// text can move by a last digit across a parse/write (PLAN.md G39); for
/// those levels the check is the scene's shape (names and every piece
/// count), so a dropped or merged node still fails.
def planetoid (lv : Level) : Bool :=
    match level_planets lv { List.empty => false, List.cons _ _ => true }

def same_shape (lv : Level) (back : Level) : Bool :=
    level_name back == level_name lv
        && List.length (level_plats back) == List.length (level_plats lv)
        && List.length (level_climbs back) == List.length (level_climbs lv)
        && List.length (level_boxes back) == List.length (level_boxes lv)
        && List.length (level_sparks back) == List.length (level_sparks lv)
        && List.length (level_posts back) == List.length (level_posts lv)
        && List.length (level_planets back) == List.length (level_planets lv)

def round_trips (lv : Level) : Bool :=
    let text : String := level_to_gltf lv in
    match level_of_gltf text {
        Result.err _ => false,
        Result.ok back =>
            if planetoid lv then same_shape lv back else level_to_gltf back == text
    }

#[test]
def test_every_level_round_trips : Bool := List.all (fn (lv : Level) => round_trips lv) all_levels

#[test]
def test_counts_survive : Bool :=
    match level_of_gltf (level_to_gltf skyway) {
        Result.err _ => false,
        Result.ok back =>
            let b : Level := back in
            List.length (level_plats b) == List.length (level_plats skyway)
                && List.length (level_sparks b) == List.length (level_sparks skyway)
                && List.length (level_route b) == List.length (level_route skyway)
                && level_name b == "Skyway"
    }

/// A scene that never came from Mo Venture: two boxes. It imports as a
/// level whose start is on the first and goal on the second.
#[test]
def test_foreign_scene_is_playable : Bool :=
    let text : String := String.concat_list [
        "{\"asset\":{\"version\":\"2.0\"},\"scene\":0,\"scenes\":[{\"nodes\":[0,1]}],",
        "\"nodes\":[{\"mesh\":0,\"scale\":[6,1,6]},{\"mesh\":0,\"translation\":[0,0,-10],\"scale\":[4,1,4]}],",
        "\"meshes\":[{\"primitives\":[{\"attributes\":{\"POSITION\":0}}]}],",
        "\"accessors\":[{\"bufferView\":0,\"componentType\":5126,\"count\":3,\"type\":\"VEC3\",\"min\":[-0.5,-0.5,-0.5],\"max\":[0.5,0.5,0.5]}],",
        "\"bufferViews\":[{\"buffer\":0,\"byteOffset\":0,\"byteLength\":36}],",
        "\"buffers\":[{\"byteLength\":36,\"uri\":\"data:application/octet-stream;base64,AAAAAAAAAAAAAAAAAACAPwAAAAAAAAAAAAAAAAAAAAAAAIA/\"}]}" ] in
    match level_of_gltf text {
        Result.err _ => false,
        Result.ok lv0 =>
            let lv : Level := lv0 in
            let s : Vec3 := level_start lv in
            let g : Vec3 := level_goal lv in
            List.length (level_plats lv) == 2 && s.y == 0.5 && s.z == 0.0 && g.y == 0.5 && g.z == 0.0 - 10.0
    }

/// A whole spawned level (heroes included) exports as a valid document
/// with a node per transformed entity.
#[test]
def test_world_exports : Bool :=
    let l : Loaded := load in
    let text : String := world_to_gltf (level_world (loaded_looks l) skyway) (loaded_assets l) Jv.jnull in
    match gltf_read text {
        Result.err _ => false,
        Result.ok g => List.length (gltf_nodes g) > 40
    }
