// Mo Venture's shipped content: the campaign roster (`index.json`) and the
// Binary glTF level files it names. Every test here reads the files the page
// and the game load, so a missing or stale asset fails the native suite.

use std::list {List.all}
use init::shared {Shared}
use lib::{
    Level, Catalog, CatalogEntry, catalog_of_text, catalog_names, content_root, read_rel, load_catalog,
    load_campaign, load_level_bytes, load_models, level_sparks, level_plats, tiny_level, mo_venture_levels,
    put_index, put_level_glb, world_level_names, select_level, world_level,
    Loaded, Looks, load_with_models, loaded_looks, loaded_models, models_list, find_model, spawn_model_at,
    spawn_mo_as, hero_xiaozhu, Model, campaign_put_models, find_mo
}
use forge_core::ecs {World, Spawned, empty_world}
use forge_scene {children_of}
use forge_math {vec3, quat_identity}
use forge_app {app_initial_world}

def names_ok (ns : List String) : Bool :=
    let s : Shared (List String) := Shared.of ns in
    Shared.read s (fn (xs : List String) => List.length xs == 10)
        && Shared.read s (fn (xs : List String) => Bool.not (List.all (fn (x : String) => String.is_empty x) xs))

/// The catalog the asset tool writes: ten named levels, in campaign order.
#[test]
def test_the_shipped_catalog_has_ten_named_levels : IO Bool := do {
    let c <- load_catalog;
    match c {
        Result.err _ => IO.pure false,
        Result.ok c0 =>
            let cat : Catalog := c0 in
            IO.pure (names_ok (catalog_names cat))
    }
}

def level_ok (lv : Level) : Bool := List.length (level_plats lv) > 0

/// Every file the catalog names parses as a playable level.
#[test]
def test_every_shipped_level_loads : IO Bool := do {
    let r <- load_campaign;
    match r {
        Result.err _ => IO.pure false,
        Result.ok ls =>
            let s : Shared (List Level) := Shared.of ls in
            IO.pure (Shared.read s (fn (xs : List Level) => List.length xs == 10)
                && Shared.read s (fn (xs : List Level) => List.all level_ok xs))
    }
}

/// The catalog's own JSON text is what the page hands `put_index`.
#[test]
def test_index_text_has_ten_entries : IO Bool := do {
    let root <- content_root;
    let text <- read_rel root "levels/index.json";
    match text {
        Option.none => IO.pure false,
        Option.some t =>
            match catalog_of_text t {
                Result.err _ => IO.pure false,
                Result.ok c => IO.pure (names_ok (catalog_names c))
            }
    }
}

/// The page's path end to end: a running campaign adopts the roster, then a
/// level put by its `.glb` bytes is the level it plays.
#[test]
def test_the_page_path_puts_index_and_glb_levels : IO Bool := do {
    let root <- content_root;
    let text <- read_rel root "levels/index.json";
    let bytes <- load_level_bytes 2;
    match text {
        Option.none => IO.pure false,
        Option.some idx =>
            match bytes {
                Option.none => IO.pure false,
                Option.some bs =>
                    let w0 : World := app_initial_world (mo_venture_levels [tiny_level]) in
                    let w1 : World := put_index w0 idx in
                    let got : List String := world_level_names w1 in
                    match put_level_glb w1 2 bs {
                        Pair.pair w2 err =>
                            let w3 : World := select_level w2 2 in
                            IO.pure (String.is_empty err
                                     && List.length got == 10
                                     && List.length (level_sparks (world_level w3)) > 0)
                    }
            }
    }
}

/// The model library the asset tool writes: every character and reusable
/// object the game spawns.
#[test]
def test_the_shipped_model_library_has_every_model : IO Bool := do {
    let got <- load_models;
    match got {
        Option.none => IO.pure false,
        Option.some b0 =>
            let bytes : List U8 := b0 in
            let l : Loaded := load_with_models bytes in
            let ms : List Model := models_list (loaded_models l) in
            let want : List String :=
                ["hero_xiaozhu", "hero_xiaomao", "robot_scout", "robot_brute", "crate", "switch",
                 "gate", "spark", "post", "goal", "hazard", "sign", "cannon", "prop"] in
            let s : Shared (List Model) := Shared.of ms in
            IO.pure (Shared.read s (fn (xs : List Model) => List.length xs >= 14)
                     && Shared.read s (fn (xs : List Model) =>
                         List.all (fn (t : String) => mv_model_present xs t) want))
    }
}

def mv_model_present (ms : List Model) (tag : String) : Bool :=
    match find_model ms tag {
        Option.some _ => true,
        Option.none => false
    }

/// Mo spawns the model's parts, not a code-built body: a piggy has a dozen
/// parts under its root.
#[test]
def test_a_hero_spawns_the_model_parts : IO Bool := do {
    let got <- load_models;
    match got {
        Option.none => IO.pure false,
        Option.some b0 =>
            let l : Loaded := load_with_models b0 in
            let root : Spawned := spawn_mo_as (loaded_looks l) hero_xiaozhu empty_world (vec3 0.0 0.0 0.0) in
            IO.pure (List.length (children_of root.world root.entity) > 5)
    }
}

/// A robot model instantiates on its own root, and a missing tag falls back
/// to a visible placeholder rather than nothing.
#[test]
def test_robot_and_placeholder_spawn : IO Bool := do {
    let got <- load_models;
    match got {
        Option.none => IO.pure false,
        Option.some b0 =>
            let l : Loaded := load_with_models b0 in
            let lk : Looks := loaded_looks l in
            let r : Spawned := spawn_model_at lk empty_world "robot_brute" (vec3 0.0 0.0 0.0) quat_identity (vec3 1.0 1.0 1.0) in
            let n : Spawned := spawn_model_at lk empty_world "no_such_model" (vec3 0.0 0.0 0.0) quat_identity (vec3 1.0 1.0 1.0) in
            IO.pure (List.length (children_of r.world r.entity) > 5
                     && List.length (children_of n.world n.entity) == 1)
    }
}

/// The page's model path: `campaign_put_models` installs the library, and a
/// level selected afterwards spawns the model parts (not placeholders).
#[test]
def test_models_reach_the_selected_level : IO Bool := do {
    let got <- load_models;
    match got {
        Option.none => IO.pure false,
        Option.some b0 =>
            let w0 : World := app_initial_world (mo_venture_levels [tiny_level]) in
            match campaign_put_models w0 b0 {
                Pair.pair w1 _assets =>
                    let w2 : World := select_level w1 0 in
                    IO.pure (match find_mo w2 {
                        Option.some e => List.length (children_of w2 e) == 12,
                        Option.none => false
                    })
            }
    }
}
