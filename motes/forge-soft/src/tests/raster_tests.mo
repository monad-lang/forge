// Native tests for the fill loop: front-face orientation, the depth test and
// backface culling. The screen-space sign is pinned here.

use std::list {}
use init::buf {Buf, Buf.get_u8, Buf.new_f64, Buf.new_u8, Buf.set_f64, Buf.set_u8,
    Buf.set_f64_own, Buf.set_u8_own}
use lib::clip {ScreenTri, screen_tri, screen_vert}
use lib::raster {soft_raster_tri}
use lib::shade {rgba8, Rgba8}

def size : I64 := 16
def pixels : I64 := 256

#[terminating]
def blank (cs : Shared (Buf U8)) (i : I64) (n : I64) : IO Unit :=
    if I64.gt i (n - 1)
    then IO.pure unit
    else do {
        let at : I64 := i * 4;
        let _ <- Shared.read cs (fn buf => do {
            let buf1 : Buf U8 := Buf.set_u8_own buf at 0u8;
            let buf2 : Buf U8 := Buf.set_u8_own buf1 (at + 1) 0u8;
            let buf3 : Buf U8 := Buf.set_u8_own buf2 (at + 2) 0u8;
            let _buf4 : Buf U8 := Buf.set_u8_own buf3 (at + 3) 255u8;
            IO.pure unit
        });
        blank cs (i + 1) n
    }

#[terminating]
def clear_depth (ds : Shared (Buf F64)) (i : I64) (n : I64) : IO Unit :=
    if I64.gt i (n - 1)
    then IO.pure unit
    else do {
        let _ <- Shared.read ds (fn buf => Buf.set_f64 buf i 2.0);
        clear_depth ds (i + 1) n
    }

def channel (cs : Shared (Buf U8)) (x : I64) (y : I64) (k : I64) : I64 :=
    Shared.read cs (fn buf => U8.to_i64 (Buf.get_u8 buf ((y * size + x) * 4 + k)))

def is_pixel (cs : Shared (Buf U8)) (x : I64) (y : I64) (r : I64) (g : I64) (b : I64) : Bool :=
    I64.beq (channel cs x y 0) r
        && I64.beq (channel cs x y 1) g
        && I64.beq (channel cs x y 2) b

def new_target (u : Unit) : IO (Pair (Shared (Buf U8)) (Shared (Buf F64))) := do {
    let c0 <- Buf.new_u8 (pixels * 4);
    let d0 <- Buf.new_f64 pixels;
    let cs : Shared (Buf U8) := Shared.of c0;
    let ds : Shared (Buf F64) := Shared.of d0;
    let _b <- blank cs 0 pixels;
    let _d <- clear_depth ds 0 pixels;
    IO.pure (Pair.pair cs ds)
}

/// A front-facing (negative-area) triangle covering x + y <= 16.
def front (z : F64) : ScreenTri :=
    screen_tri (screen_vert 0.0 0.0 z) (screen_vert 0.0 16.0 z) (screen_vert 16.0 0.0 z)

def back : ScreenTri :=
    screen_tri (screen_vert 0.0 0.0 0.0) (screen_vert 16.0 0.0 0.0)
        (screen_vert 0.0 16.0 0.0)

def green : Rgba8 := rgba8 0u8 255u8 0u8 255u8
def red : Rgba8 := rgba8 255u8 0u8 0u8 255u8
def blue : Rgba8 := rgba8 0u8 0u8 255u8 255u8

#[test]
def test_a_front_triangle_fills_the_inside_only : IO Bool := do {
    let t <- new_target unit;
    match t {
        Pair.pair cs0 ds0 => do {
            let cs : Shared (Buf U8) := cs0;
            let ds : Shared (Buf F64) := ds0;
            let _ <- soft_raster_tri cs ds size size (front 0.0) green;
            IO.pure (is_pixel cs 4 4 0 255 0 && is_pixel cs 1 1 0 255 0
                && is_pixel cs 12 12 0 0 0)
        }
    }
}

#[test]
def test_a_back_face_is_culled : IO Bool := do {
    let t <- new_target unit;
    match t {
        Pair.pair cs0 ds0 => do {
            let cs : Shared (Buf U8) := cs0;
            let ds : Shared (Buf F64) := ds0;
            let _ <- soft_raster_tri cs ds size size back green;
            IO.pure (is_pixel cs 4 4 0 0 0)
        }
    }
}

#[test]
def test_the_nearer_triangle_wins : IO Bool := do {
    let t <- new_target unit;
    match t {
        Pair.pair cs0 ds0 => do {
            let cs : Shared (Buf U8) := cs0;
            let ds : Shared (Buf F64) := ds0;
            let _f <- soft_raster_tri cs ds size size (front 1.0) red;
            let _n <- soft_raster_tri cs ds size size (front 0.0) blue;
            let _a <- soft_raster_tri cs ds size size (front 1.0) red;
            IO.pure (is_pixel cs 4 4 0 0 255)
        }
    }
}
