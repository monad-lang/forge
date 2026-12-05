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
// The hot loop allocates nothing per pixel: the depth read is the pure
// `Buf.get_f64` on the `Shared` handle, the writes are the pin's pure `_own`
// setters on the same handle (the returned handle is the same buffer, so it is
// dropped), and the edge functions take scalars instead of building a
// `ScreenVert`. The first cut built a struct per pixel and used an `IO` bind per
// store; this is the measurable fix.

use init::buf {Buf, Buf.get_f64, Buf.set_u8_own, Buf.set_f64_own}
use forge_math {f64_min, f64_max, f64_floor, f64_abs}
use lib::clip {ScreenTri, ScreenVert}
use lib::shade {Rgba8, rgba_r, rgba_g, rgba_b, rgba_a}

def edge_at (a : ScreenVert) (b : ScreenVert) (px : F64) (py : F64) : F64 :=
    (b.x - a.x) * (py - a.y) - (b.y - a.y) * (px - a.x)

def clamp_i (v : I64) (lo : I64) (hi : I64) : I64 :=
    if I64.lt v lo then lo else if I64.gt v hi then hi else v

/// Fill `tri` into `color`/`depth` (`w` x `h`) with the flat `rgba`.
pub def soft_raster_tri (cs : Shared (Buf U8)) (ds : Shared (Buf F64))
    (w : I64) (h : I64) (tri : ScreenTri) (rgba : Rgba8) : IO Unit :=
    let a : ScreenVert := tri.a in
    let b : ScreenVert := tri.b in
    let c : ScreenVert := tri.c in
    let area : F64 := edge_at a b c.x c.y in
    if area >= 0.0 || f64_abs area < 0.000001
    then IO.pure unit
    else do {
        let x0 : I64 := clamp_i (F64.to_i64 (f64_floor (f64_min a.x (f64_min b.x c.x)))) 0 (w - 1);
        let y0 : I64 := clamp_i (F64.to_i64 (f64_floor (f64_min a.y (f64_min b.y c.y)))) 0 (h - 1);
        let x1 : I64 := clamp_i (I64.add (F64.to_i64 (f64_floor (f64_max a.x (f64_max b.x c.x)))) 1) 0 (w - 1);
        let y1 : I64 := clamp_i (I64.add (F64.to_i64 (f64_floor (f64_max a.y (f64_max b.y c.y)))) 1) 0 (h - 1);
        rows cs ds w h a b c area rgba y0 y1 x0 x1
    }

#[terminating]
def rows (cs : Shared (Buf U8)) (ds : Shared (Buf F64)) (w : I64) (h : I64)
    (a : ScreenVert) (b : ScreenVert) (c : ScreenVert) (area : F64) (rgba : Rgba8)
    (y : I64) (y1 : I64) (x0 : I64) (x1 : I64) : IO Unit :=
    if I64.gt y y1
    then IO.pure unit
    else do {
        let _ <- cols cs ds w h a b c area rgba y x0 x1;
        rows cs ds w h a b c area rgba (y + 1) y1 x0 x1
    }

#[terminating]
def cols (cs : Shared (Buf U8)) (ds : Shared (Buf F64)) (w : I64) (h : I64)
    (a : ScreenVert) (b : ScreenVert) (c : ScreenVert) (area : F64) (rgba : Rgba8)
    (y : I64) (x : I64) (x1 : I64) : IO Unit :=
    if I64.gt x x1
    then IO.pure unit
    else
        let px : F64 := I64.to_f64 x + 0.5 in
        let py : F64 := I64.to_f64 y + 0.5 in
        let w0 : F64 := edge_at b c px py in
        let w1 : F64 := edge_at c a px py in
        let w2 : F64 := edge_at a b px py in
        if w0 <= 0.0 && w1 <= 0.0 && w2 <= 0.0
        then
            let z : F64 := (w0 * a.z + w1 * b.z + w2 * c.z) / area in
            let idx : I64 := y * w + x in
            if z < Buf.get_f64 ds idx
            then do {
                let at : I64 := idx * 4;
                let _1 : Buf U8 := Buf.set_u8_own (Shared.get cs) at (rgba_r rgba);
                let _2 : Buf U8 := Buf.set_u8_own (Shared.get cs) (at + 1) (rgba_g rgba);
                let _3 : Buf U8 := Buf.set_u8_own (Shared.get cs) (at + 2) (rgba_b rgba);
                let _4 : Buf U8 := Buf.set_u8_own (Shared.get cs) (at + 3) (rgba_a rgba);
                let _5 : Buf F64 := Buf.set_f64_own (Shared.get ds) idx z;
                cols cs ds w h a b c area rgba y (x + 1) x1
            }
            else cols cs ds w h a b c area rgba y (x + 1) x1
        else cols cs ds w h a b c area rgba y (x + 1) x1
