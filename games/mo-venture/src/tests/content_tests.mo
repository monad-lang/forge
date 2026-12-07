// Mo Venture's shipped content: the campaign roster (`index.json`) and the
// Binary glTF level files it names. Every test here reads the files the page
// and the game load, so a missing or stale asset fails the native suite.

use std::list {List.all}
use init::shared {Shared}
use lib::{
    Level, Catalog, CatalogEntry, catalog_of_text, catalog_names, content_root, read_rel, load_catalog,
    load_campaign, load_level_bytes, level_sparks, level_plats, tiny_level, mo_venture_levels,
    put_index, put_level_glb, world_level_names, select_level, world_level
}
use forge_core::ecs {World}
use forge_app {app_initial_world}

def names_ok (ns : List String) : Bool :=
    let s : Shared (List String) := Shared.of ns in
    List.length (Shared.get s) == 10 && Bool.not (List.all (fn (x : String) => String.is_empty x) (Shared.get s))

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
            IO.pure (List.length (Shared.get s) == 10 && List.all level_ok (Shared.get s))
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
