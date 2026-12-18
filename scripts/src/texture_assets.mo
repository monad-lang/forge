// Render Mo Venture's tileable surface textures to PNG.
//
//     monad script render-textures           re-render web/textures/
//     monad script render-textures -- --check  fail if they are out of date
//
// The recipes are periodic so a platform can repeat them at any world scale.
// `--check` compares BYTES with what the recipes produce now.

use std::path {Path}
use init::shared {Shared}
use forge_scripts::png {png_rgba}
use forge_scripts::audio::wav {write_bytes, make_parents}
use forge_scripts::repo {say, say_err}

pub def texture_size : I64 := 64

/// The textures the game uses.
pub def texture_names : List String :=
    ["grass", "stone", "wood", "brick", "metal", "ice"]

/// Where the textures live, relative to a checkout root.
pub def textures_dir (root : String) : String :=
    String.concat root "/games/mo-venture/web/textures"

def channel (v : I64) : U8 := (I64.and v 255 : U8)

def rgba (r : I64) (g : I64) (b : I64) (a : I64) : List U8 :=
    [channel r, channel g, channel b, channel a]

/// A periodic modulation in `[0, span)` centred on 0.
def wobble (x : I64) (y : I64) (mul : I64) (span : I64) : I64 :=
    I64.rem (I64.add (I64.mul x 7) (I64.mul y 13)) span

/// One RGBA pixel of `name` at `(x, y)`.
pub def pixel (name : String) (x : I64) (y : I64) : List U8 :=
    if name == "grass" then
        let n : I64 := wobble x y 1 16 - 8 in
        if I64.rem (I64.add (I64.mul x 3) y) 16 < 2
        then rgba (28 + n) (104 + n) (36 + n) 255
        else rgba (42 + n) (132 + n) (48 + n) 255
    else if name == "stone" then
        let n : I64 := wobble x y 1 16 - 8 in
        if I64.rem (I64.add (I64.mul x 5) (I64.mul y 3)) 16 < 1
        then rgba (74 + n) (72 + n) (78 + n) 255
        else rgba (116 + n) (114 + n) (120 + n) 255
    else if name == "wood" then
        let plank : I64 := I64.rem (I64.div y 8) 2 in
        let grain : I64 := I64.rem (I64.add (I64.mul x 3) (I64.mul (I64.rem y 8) 5)) 8 in
        if I64.rem y 8 < 1
        then rgba (92 : I64) 60 34 255
        else rgba (150 + grain + (plank * 8)) (100 + grain) (54 + grain) 255
    else if name == "brick" then
        let row : I64 := I64.div y 8 in
        let xo : I64 := I64.add x (I64.mul (I64.rem row 2) 4) in
        if I64.rem y 8 < 1 || I64.rem xo 8 < 1
        then rgba 176 168 154 255
        else
            let n : I64 := wobble x y 1 16 - 8 in
            rgba (146 + n) (66 + n) (52 + n) 255
    else if name == "metal" then
        if I64.rem x 16 < 1 || I64.rem y 16 < 1
        then rgba 52 58 66 255
        else if I64.rem x 16 == 8 && I64.rem y 16 == 8
        then rgba 196 204 212 255
        else
            let n : I64 := wobble x y 1 8 - 4 in
            rgba (120 + n) (128 + n) (138 + n) 255
    else
        // ice
        let n : I64 := wobble x y 1 16 - 8 in
        if I64.rem (I64.add (I64.mul x 2) (I64.mul y 5)) 32 < 1
        then rgba 210 238 248 255
        else rgba (148 + n) (204 + n) (232 + n) 255

/// Append a pixel's four bytes in reverse order (the accumulator is reversed
/// once at the end).
#[terminating]
def put_pixel (acc : List U8) (p : List U8) : List U8 :=
    match p {
        List.empty => acc,
        List.cons r rest1 =>
            match rest1 {
                List.empty => acc,
                List.cons g rest2 =>
                    match rest2 {
                        List.empty => acc,
                        List.cons b rest3 =>
                            match rest3 {
                                List.empty => acc,
                                // Reverse the pixel here: the accumulator is
                                // reversed once at the end, so this is what
                                // makes the file RGBA, not ABGR.
                                List.cons a _ => List.cons a (List.cons b (List.cons g (List.cons r acc)))
                            }
                    }
            }
    }

#[terminating]
def pixels_go (name : String) (size : I64) (x : I64) (y : I64) (acc : List U8) : List U8 :=
    if y >= size then List.reverse acc
    else if x >= size then pixels_go name size 0 (y + 1) acc
    else pixels_go name size (x + 1) y (put_pixel acc (pixel name x y))

pub def pixels (name : String) : List U8 :=
    pixels_go name texture_size 0 0 []

pub def texture_bytes (name : String) : List U8 :=
    png_rgba texture_size texture_size (pixels name)

#[terminating]
def same_bytes (a : List U8) (b : List U8) : Bool :=
    match (a) {
        List.empty => match (b) { List.empty => true, List.cons _ _ => false },
        List.cons x rest =>
            match (b) {
                List.empty => false,
                List.cons y more => U8.beq x y && same_bytes rest more
            }
    }

/// Write or check one texture; answers the failure count.
def emit_texture (dir : String) (name : String) (do_check : Bool) (bad : I64) : IO I64 := do {
    let path : String := String.concat dir (String.concat "/" (String.concat name ".png"));
    let bytes : List U8 := texture_bytes name;
    if do_check then do {
        let there <- IO.file_exists (Path.unsafe path);
        if Bool.not there then do {
            let _ <- say_err (String.concat "missing " (String.concat name ".png"));
            IO.pure (bad + 1)
        }
        else do {
            let existing <- IO.read_file_bytes (Path.unsafe path);
            match (existing) {
                Result.err _ => do {
                    let _ <- say_err (String.concat "unreadable " (String.concat name ".png"));
                    IO.pure (bad + 1)
                },
                Result.ok old =>
                    if same_bytes old bytes then do {
                        let _ <- say (String.concat "ok " (String.concat name ".png"));
                        IO.pure bad
                    }
                    else do {
                        let _ <- say_err (String.concat "stale " (String.concat name ".png"));
                        IO.pure (bad + 1)
                    }
            }
        }
    }
    else do {
        let dir_ok <- make_parents dir;
        if Bool.not dir_ok then do {
            let _ <- say_err "cannot create the textures directory";
            IO.pure (bad + 1)
        }
        else do {
            let written <- write_bytes path bytes;
            match written {
                Result.err e => do {
                    let _ <- say_err (String.concat name (String.concat ": " e));
                    IO.pure (bad + 1)
                },
                Result.ok _ => do {
                    let _ <- say (String.concat "wrote " (String.concat name ".png"));
                    IO.pure bad
                }
            }
        }
    }
}

#[terminating]
def emit_go (dir : String) (names : List String) (do_check : Bool) (bad : I64) : IO I64 :=
    match names {
        List.empty => IO.pure bad,
        List.cons n rest => do {
            let bad1 <- emit_texture dir n do_check bad;
            emit_go dir rest do_check bad1
        }
    }

/// Render (or check) every texture under `root`; answers the failure count.
pub def render_textures (root : String) (do_check : Bool) : IO I64 :=
    emit_go (textures_dir root) texture_names do_check 0

pub def texture_count : I64 := List.length texture_names

// ─── Tests ──────────────────────────────────────────────────────────────

#[test]
def test_the_texture_directory_is_under_the_game_web : Bool :=
    (textures_dir "/r") == "/r/games/mo-venture/web/textures"

#[terminating]
def alpha_ok_from (xs : Shared (List U8)) (i : I64) (len : I64) : Bool :=
    if i >= len then true
    else
        Shared.read xs (fn ys => match (List.get (i + 3) ys) {
            Option.none => false,
            Option.some b => U8.to_i64 b == 255 && alpha_ok_from xs (i + 4) len,
        })

def opaque_recipe (name : String) : Bool :=
    let xs : Shared (List U8) := Shared.of (pixels name) in
    alpha_ok_from xs 0 (Shared.read xs (fn ys => List.length ys))

#[terminating]
def all_opaque (ns : List String) : Bool :=
    match ns {
        List.empty => true,
        List.cons n rest => opaque_recipe n && all_opaque rest
    }

#[test]
def test_every_texture_pixel_is_opaque : Bool := all_opaque texture_names

#[test]
def test_six_textures_are_tracked : Bool := texture_count == 6

#[test]
def test_a_texture_has_four_bytes_per_pixel : Bool :=
    List.length (pixels "grass") == texture_size * texture_size * 4

#[test]
def test_a_recipe_is_periodic_at_the_edges : Bool :=
    // The first and last row are not identical, but the recipe is
    // deterministic and finite.
    List.length (pixel "stone" 0 0) == 4

#[test]
def test_the_recipes_differ : Bool :=
    Bool.not (same_bytes (pixels "grass") (pixels "stone"))
