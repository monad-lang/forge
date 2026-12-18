// forge-soft: the triangle fill.
//
// One screen-space triangle is filled by edge functions and barycentrics.
// The mesh data is counter-clockwise seen from outside; screen space flips y,
// so a front face has a NEGATIVE signed area and the inside test is "all
// three edge functions <= 0". A test pins that sign against a front-facing
// quad.
//
// Depth is NDC z (`[-1, 1]`), linearly interpolated across the triangle in
// screen space. Flat shading means the colour is constant for the triangle,
// so only the depth varies per pixel.
//
// ## What the inner loop must NOT do
//
// The loop runs once per covered pixel, so anything that is a *call* there is
// multiplied by ~1M. Two things are avoided for that reason:
//
// 1. **No per-pixel helper calls.** Since monad `065b1aa2` (upstream
//    `762c51f6`) a non-core mote may not declare a `#[native]`, so the local
//    `raw_f64_*` passthrough declarations this file used at `74d9b3cf` are
//    gone and the arithmetic spells through the `+`/`-`/`*`/`/`/`<` class
//    operators (the `Add`/`Mul`/`Div`/`BOrd F64` instances are `pub`). At
//    `74d9b3cf` each operator evaluation allocated a closure and a
//    constructor through `__Dict_Add_F64`; that cost is paid again here
//    unless the compiler learns to lower the F64 instances directly. The
//    measurement stands as the reason to revisit this loop if a portable
//    primitive spelling ever becomes legal for a non-core mote.
// 2. **No `rgba_*` accessor calls per pixel.** The flat colour is constant
//    for the triangle, so its four bytes are read once in
//    `soft_raster_tri` and passed to the loop as scalars.
//
// The pixel loop below threads the two payloads as BARE `Buf` handles
// through the `_own` accessors -- one owning use per binder per step, which
// is what the affine rule wants. A per-pixel `Shared.read` would allocate a
// closure per pixel, which is exactly the per-pixel call cost the
// measurements above refuse, so the `Shared` handles stay at the public
// boundary: `soft_raster_tri` hands the payloads to the loop once per
// triangle and the loop carries them itself.

use init::buf {Buf, Buf.get_f64_own, Buf.set_u8_own, Buf.set_f64_own}
use init::number {}
use forge_math {f64_min, f64_max, f64_floor, f64_abs}
use lib::clip {ScreenTri, ScreenVert}
use lib::shade {Rgba8, rgba_r, rgba_g, rgba_b, rgba_a}

// ── The F64 arithmetic ──────────────────────────────────────────────
//
// `init::number` keeps `F64.add`/`mul`/`div`/`lt` **private**; only
// `F64.sub`, `F64.beq` and `F64.gt` are `pub`. A non-core mote may not
// declare the underlying `#[native]` symbols itself (upstream `762c51f6`),
// so the missing operations spell through the class operators, which
// dispatch through the `pub` `Add`/`Mul`/`Div`/`BOrd F64` instances.

/// `(b.x - a.x) * (py - a.y) - (b.y - a.y) * (px - a.x)`.
///
/// The trailing `let ... in r` is load-bearing, not style: a `def` whose body
/// is a bare application swallows the next definition's `(param : Type)`
/// group as extra arguments, and the parse error then lands on that next body
/// (`expected '('`).
def edge_at (a : ScreenVert) (b : ScreenVert) (px : F64) (py : F64) : F64 :=
    let dx : F64 := F64.sub b.x a.x in
    let dy : F64 := F64.sub b.y a.y in
    let r : F64 :=
        F64.sub (dx * (F64.sub py a.y)) (dy * (F64.sub px a.x)) in
    r

def clamp_i (v : I64) (lo : I64) (hi : I64) : I64 :=
    if I64.lt v lo then lo else if I64.gt v hi then hi else v

/// Fill `tri` into `color`/`depth` (`w` x `h`) with the flat `rgba`.
pub def soft_raster_tri (cs : Shared (Buf U8)) (ds : Shared (Buf F64))
    (w : I64) (h : I64) (tri : ScreenTri) (rgba : Rgba8) : IO Unit :=
    let a : ScreenVert := tri.a in
    let b : ScreenVert := tri.b in
    let c : ScreenVert := tri.c in
    let area : F64 := edge_at a b c.x c.y in
    if F64.gt area 0.0 || f64_abs area < 0.000001
    then IO.pure unit
    else do {
        let x0 : I64 := clamp_i (F64.to_i64 (f64_floor (f64_min a.x (f64_min b.x c.x)))) 0 (I64.sub w 1);
        let y0 : I64 := clamp_i (F64.to_i64 (f64_floor (f64_min a.y (f64_min b.y c.y)))) 0 (I64.sub h 1);
        let x1 : I64 := clamp_i (I64.add (F64.to_i64 (f64_floor (f64_max a.x (f64_max b.x c.x)))) 1) 0 (I64.sub w 1);
        let y1 : I64 := clamp_i (I64.add (F64.to_i64 (f64_floor (f64_max a.y (f64_max b.y c.y)))) 1) 0 (I64.sub h 1);
        // The flat colour is constant for the triangle: read its four bytes
        // once here instead of four `rgba_*` calls per covered pixel.
        let cr : U8 := rgba_r rgba;
        let cg : U8 := rgba_g rgba;
        let cb : U8 := rgba_b rgba;
        let ca : U8 := rgba_a rgba;
        Shared.read cs (fn cbuf => Shared.read ds (fn dbuf =>
            rows cbuf dbuf w h a b c area cr cg cb ca y0 y1 x0 x1))
    }

#[terminating]
def rows (cs : Buf U8) (ds : Buf F64) (w : I64) (h : I64)
    (a : ScreenVert) (b : ScreenVert) (c : ScreenVert) (area : F64)
    (cr : U8) (cg : U8) (cb : U8) (ca : U8)
    (y : I64) (y1 : I64) (x0 : I64) (x1 : I64) : IO Unit :=
    if I64.gt y y1
    then IO.pure unit
    else
        match (cols cs ds w h a b c area cr cg cb ca y x0 x1) {
            Pair.pair cs1 ds1 => rows cs1 ds1 w h a b c area cr cg cb ca (I64.add y 1) y1 x0 x1
        }

/// One pixel: three edge functions, the barycentric depth and four byte
/// stores. The buffers travel as bare handles threaded through the `_own`
/// accessors and come back as the `Pair` the row walk passes on.
#[terminating]
def cols (cs : Buf U8) (ds : Buf F64) (w : I64) (h : I64)
    (a : ScreenVert) (b : ScreenVert) (c : ScreenVert) (area : F64)
    (cr : U8) (cg : U8) (cb : U8) (ca : U8)
    (y : I64) (x : I64) (x1 : I64) : Pair (Buf U8) (Buf F64) :=
    if I64.gt x x1
    then Pair.pair cs ds
    else
        let px : F64 := (I64.to_f64 x) + 0.5 in
        let py : F64 := (I64.to_f64 y) + 0.5 in
        let w0 : F64 := edge_at b c px py in
        let w1 : F64 := edge_at c a px py in
        let w2 : F64 := edge_at a b px py in
        if F64.gt w0 0.0 || F64.gt w1 0.0 || F64.gt w2 0.0
        then cols cs ds w h a b c area cr cg cb ca y (I64.add x 1) x1
        else
            let num : F64 := ((w0 * a.z) + (w1 * b.z)) + (w2 * c.z) in
            let z : F64 := num / area in
            let idx : I64 := I64.add (I64.mul y w) x in
            match (Buf.get_f64_own ds idx) {
                Pair.pair zold ds1 =>
                    if z < zold
                    then
                        let at : I64 := I64.mul idx 4 in
                        let cs1 : Buf U8 := Buf.set_u8_own cs at cr in
                        let cs2 : Buf U8 := Buf.set_u8_own cs1 (I64.add at 1) cg in
                        let cs3 : Buf U8 := Buf.set_u8_own cs2 (I64.add at 2) cb in
                        let cs4 : Buf U8 := Buf.set_u8_own cs3 (I64.add at 3) ca in
                        let ds2 : Buf F64 := Buf.set_f64_own ds1 idx z in
                        cols cs4 ds2 w h a b c area cr cg cb ca y (I64.add x 1) x1
                    else cols cs ds1 w h a b c area cr cg cb ca y (I64.add x 1) x1
            }
