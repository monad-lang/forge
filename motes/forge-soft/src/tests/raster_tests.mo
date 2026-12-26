// Native tests for the fill loop: front-face orientation, the depth test and
// backface culling. The screen-space sign is pinned here.

use std::list {}
use init::buf {Buf, Buf.get_u8, Buf.get_f64, Buf.new_f64, Buf.new_u8, Buf.set_f64, Buf.set_u8,
    Buf.set_f64_own, Buf.set_u8_own, Buf.get_f64_own}
use forge_math {f64_min, f64_max, f64_floor, f64_abs}
use lib::clip {ScreenTri, ScreenVert, screen_tri, screen_vert}
use lib::raster {soft_raster_tri}
use lib::shade {rgba8, Rgba8, rgba_r, rgba_g, rgba_b, rgba_a}

def size : I64 := 16
def pixels : I64 := 256

#[partial]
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

#[partial]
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

// ── Differential: the incremental fill against a direct reference ────
//
// `soft_raster_tri` walks a triangle incrementally (raster.mo's header
// explains the design); the reference below is the direct algorithm it
// replaced: every pixel evaluates its three edge functions and its
// barycentric depth from scratch. The fast fill must agree with the
// reference on coverage -- the colour bytes compare EXACTLY -- and stay
// within float noise on the interpolated depth, because an incremented
// value rounds at every step where the direct evaluation rounded once.

def raster_ref_clamp (v : I64) (lo : I64) (hi : I64) : I64 :=
    if I64.lt v lo then lo else if I64.gt v hi then hi else v

def raster_ref_edge (a : ScreenVert) (b : ScreenVert) (px : F64) (py : F64) : F64 :=
    let dx : F64 := F64.sub b.x a.x in
    let dy : F64 := F64.sub b.y a.y in
    let r : F64 := F64.sub (dx * (F64.sub py a.y)) (dy * (F64.sub px a.x)) in
    r

#[partial]
def raster_ref_cols (cs : Buf U8) (ds : Buf F64) (w : I64)
    (a : ScreenVert) (b : ScreenVert) (c : ScreenVert) (area : F64)
    (cr : U8) (cg : U8) (cb : U8) (ca : U8)
    (y : I64) (x : I64) (x1 : I64) : Pair (Buf U8) (Buf F64) :=
    if I64.gt x x1
    then Pair.pair cs ds
    else
        let px : F64 := (I64.to_f64 x) + 0.5 in
        let py : F64 := (I64.to_f64 y) + 0.5 in
        let w0 : F64 := raster_ref_edge b c px py in
        let w1 : F64 := raster_ref_edge c a px py in
        let w2 : F64 := raster_ref_edge a b px py in
        if F64.gt w0 0.0 || F64.gt w1 0.0 || F64.gt w2 0.0
        then raster_ref_cols cs ds w a b c area cr cg cb ca y (I64.add x 1) x1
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
                        raster_ref_cols cs4 ds2 w a b c area cr cg cb ca y (I64.add x 1) x1
                    else raster_ref_cols cs ds1 w a b c area cr cg cb ca y (I64.add x 1) x1
            }

#[partial]
def raster_ref_rows (cs : Buf U8) (ds : Buf F64) (w : I64)
    (a : ScreenVert) (b : ScreenVert) (c : ScreenVert) (area : F64)
    (cr : U8) (cg : U8) (cb : U8) (ca : U8)
    (y : I64) (y1 : I64) (x0 : I64) (x1 : I64) : IO Unit :=
    if I64.gt y y1
    then IO.pure unit
    else
        match (raster_ref_cols cs ds w a b c area cr cg cb ca y x0 x1) {
            Pair.pair cs1 ds1 =>
                raster_ref_rows cs1 ds1 w a b c area cr cg cb ca (I64.add y 1) y1 x0 x1
        }

/// The reference fill: the same cull, bounding box and colour read as
/// `soft_raster_tri`, but every pixel is evaluated directly.
def raster_ref_tri (cs : Shared (Buf U8)) (ds : Shared (Buf F64))
    (w : I64) (h : I64) (tri : ScreenTri) (rgba : Rgba8) : IO Unit :=
    let a : ScreenVert := tri.a in
    let b : ScreenVert := tri.b in
    let c : ScreenVert := tri.c in
    let area : F64 := raster_ref_edge a b c.x c.y in
    if F64.gt area 0.0 || f64_abs area < 0.000001
    then IO.pure unit
    else do {
        let x0 : I64 := raster_ref_clamp (F64.to_i64 (f64_floor (f64_min a.x (f64_min b.x c.x)))) 0 (I64.sub w 1);
        let y0 : I64 := raster_ref_clamp (F64.to_i64 (f64_floor (f64_min a.y (f64_min b.y c.y)))) 0 (I64.sub h 1);
        let x1 : I64 := raster_ref_clamp (I64.add (F64.to_i64 (f64_floor (f64_max a.x (f64_max b.x c.x)))) 1) 0 (I64.sub w 1);
        let y1 : I64 := raster_ref_clamp (I64.add (F64.to_i64 (f64_floor (f64_max a.y (f64_max b.y c.y)))) 1) 0 (I64.sub h 1);
        let cr : U8 := rgba_r rgba;
        let cg : U8 := rgba_g rgba;
        let cb : U8 := rgba_b rgba;
        let ca : U8 := rgba_a rgba;
        Shared.read cs (fn cbuf => Shared.read ds (fn dbuf =>
            raster_ref_rows cbuf dbuf w a b c area cr cg cb ca y0 y1 x0 x1))
    }

/// A 31-bit LCG: the multiplier keeps `s * 1103515245` below 2^62 (no I64
/// overflow) and the mask keeps the state in [0, 2^31). The trailing
/// `let ... in r` is load-bearing: a def whose body is a bare application
/// swallows the next definition's parameter group.
def raster_lcg_next (s : I64) : I64 :=
    let r : I64 := I64.and (I64.add (I64.mul s 1103515245) 12345) 2147483647 in
    r

/// The state mapped into [lo, hi).
def raster_lcg_f64 (s : I64) (lo : F64) (hi : F64) : F64 :=
    let span : F64 := F64.sub hi lo in
    let r : F64 := lo + span * (I64.to_f64 s / 2147483648.0) in
    r

/// A random front-facing triangle inside [0,wf) x [0,hf) with depths in
/// [-1, 1], paired with the next seed. Front-facing (negative area) so both
/// fills actually rasterize it; the vertex order is flipped when the draw
/// came out back-facing.
def raster_random_tri (s0 : I64) (wf : F64) (hf : F64) : Pair ScreenTri I64 :=
    let s1 : I64 := raster_lcg_next s0 in
    let s2 : I64 := raster_lcg_next s1 in
    let s3 : I64 := raster_lcg_next s2 in
    let s4 : I64 := raster_lcg_next s3 in
    let s5 : I64 := raster_lcg_next s4 in
    let s6 : I64 := raster_lcg_next s5 in
    let s7 : I64 := raster_lcg_next s6 in
    let s8 : I64 := raster_lcg_next s7 in
    let s9 : I64 := raster_lcg_next s8 in
    let s10 : I64 := raster_lcg_next s9 in
    let ax : F64 := raster_lcg_f64 s1 0.0 wf in
    let ay : F64 := raster_lcg_f64 s2 0.0 hf in
    let az : F64 := raster_lcg_f64 s3 (F64.sub 0.0 1.0) 1.0 in
    let bx : F64 := raster_lcg_f64 s4 0.0 wf in
    let by : F64 := raster_lcg_f64 s5 0.0 hf in
    let bz : F64 := raster_lcg_f64 s6 (F64.sub 0.0 1.0) 1.0 in
    let cx : F64 := raster_lcg_f64 s7 0.0 wf in
    let cy : F64 := raster_lcg_f64 s8 0.0 hf in
    let cz : F64 := raster_lcg_f64 s9 (F64.sub 0.0 1.0) 1.0 in
    let a : ScreenVert := screen_vert ax ay az in
    let b : ScreenVert := screen_vert bx by bz in
    let c : ScreenVert := screen_vert cx cy cz in
    let area : F64 := raster_ref_edge a b cx cy in
    let tri : ScreenTri :=
        if F64.gt area 0.0
        then screen_tri a c b
        else screen_tri a b c in
    let r : Pair ScreenTri I64 := Pair.pair tri s10 in
    r

/// Hand-built triangles with integer and half-integer coordinates: the
/// cases where an edge passes exactly through pixel centres and the exact
/// evaluation returns a signed zero the incremental walk must not lose.
def raster_nice_tris : List ScreenTri := [
    screen_tri (screen_vert 0.0 0.0 0.0) (screen_vert 0.0 16.0 0.5) (screen_vert 16.0 0.0 0.25),
    screen_tri (screen_vert 2.0 2.0 0.0) (screen_vert 2.0 14.0 0.0) (screen_vert 14.0 2.0 0.0),
    screen_tri (screen_vert 1.5 1.5 0.0) (screen_vert 1.5 20.5 0.0) (screen_vert 20.5 1.5 0.0),
    screen_tri (screen_vert 0.0 0.0 0.0) (screen_vert 0.0 30.0 0.0) (screen_vert 40.0 0.0 0.0),
    screen_tri (screen_vert 5.0 5.0 0.9) (screen_vert 20.0 25.0 0.1) (screen_vert 35.0 5.0 0.5),
    screen_tri (screen_vert 0.5 0.5 0.0) (screen_vert 0.5 29.5 0.0) (screen_vert 39.5 0.5 0.0)
]

/// The depth tolerance: an incremented depth rounds per step, so it can
/// differ from the direct evaluation in the last ulps. 1e-6 is far above
/// that drift and far below any depth gap that could flip a depth test
/// between two randomly drawn triangles.
def raster_depth_tol : F64 := 0.000001

def raster_depth_close (za : F64) (zb : F64) : Bool :=
    let r : Bool := Bool.not (F64.gt (f64_abs (F64.sub za zb)) raster_depth_tol) in
    r

/// One pixel compared: the four colour bytes EXACTLY, the depth within
/// `raster_depth_tol`.
def raster_pixel_same (ca : Shared (Buf U8)) (da : Shared (Buf F64))
    (cb : Shared (Buf U8)) (db : Shared (Buf F64)) (i : I64) : Bool :=
    let r : Bool :=
        Shared.read ca (fn ba => Shared.read cb (fn bb =>
            Shared.read da (fn da2 => Shared.read db (fn db2 =>
                let at : I64 := I64.mul i 4 in
                I64.beq (U8.to_i64 (Buf.get_u8 ba at)) (U8.to_i64 (Buf.get_u8 bb at))
                    && I64.beq (U8.to_i64 (Buf.get_u8 ba (I64.add at 1))) (U8.to_i64 (Buf.get_u8 bb (I64.add at 1)))
                    && I64.beq (U8.to_i64 (Buf.get_u8 ba (I64.add at 2))) (U8.to_i64 (Buf.get_u8 bb (I64.add at 2)))
                    && I64.beq (U8.to_i64 (Buf.get_u8 ba (I64.add at 3))) (U8.to_i64 (Buf.get_u8 bb (I64.add at 3)))
                    && raster_depth_close (Buf.get_f64 da2 i) (Buf.get_f64 db2 i)))))
    in
    r

#[partial]
def raster_diff_go (ca : Shared (Buf U8)) (da : Shared (Buf F64))
    (cb : Shared (Buf U8)) (db : Shared (Buf F64)) (i : I64) (n : I64) : IO Bool :=
    if I64.gt i (I64.sub n 1)
    then IO.pure true
    else do {
        let same : Bool := raster_pixel_same ca da cb db i;
        if same
        then raster_diff_go ca da cb db (I64.add i 1) n
        else IO.pure false
    }

/// A fresh `w` x `h` target pair: black opaque colour, depth 2.0.
def raster_new_target (w : I64) (h : I64) : IO (Pair (Shared (Buf U8)) (Shared (Buf F64))) := do {
    let n : I64 := I64.mul w h;
    let c0 <- Buf.new_u8 (I64.mul n 4);
    let d0 <- Buf.new_f64 n;
    let cs : Shared (Buf U8) := Shared.of c0;
    let ds : Shared (Buf F64) := Shared.of d0;
    let _b <- blank cs 0 n;
    let _d <- clear_depth ds 0 n;
    IO.pure (Pair.pair cs ds)
}

/// Fill one triangle into two fresh targets, the reference into the first
/// and the incremental fill into the second, and compare every pixel.
def raster_diff_one (w : I64) (h : I64) (tri : ScreenTri) : IO Bool := do {
    let ta <- raster_new_target w h;
    let tb <- raster_new_target w h;
    match ta {
        Pair.pair csA0 dsA0 => match tb {
            Pair.pair csB0 dsB0 => do {
                let csA : Shared (Buf U8) := csA0;
                let dsA : Shared (Buf F64) := dsA0;
                let csB : Shared (Buf U8) := csB0;
                let dsB : Shared (Buf F64) := dsB0;
                let _fa <- raster_ref_tri csA dsA w h tri green;
                let _fb <- soft_raster_tri csB dsB w h tri green;
                raster_diff_go csA dsA csB dsB 0 (I64.mul w h)
            }
        }
    }
}

#[partial]
def raster_diff_triangles (w : I64) (h : I64) (wf : F64) (hf : F64)
    (k : I64) (n : I64) (seed : I64) : IO Bool :=
    if I64.gt k (I64.sub n 1)
    then IO.pure true
    else do {
        match (raster_random_tri seed wf hf) {
            Pair.pair tri seed1 => do {
                let same <- raster_diff_one w h tri;
                if same
                then raster_diff_triangles w h wf hf (I64.add k 1) n seed1
                else IO.pure false
            }
        }
    }

#[terminating]
def raster_diff_list (w : I64) (h : I64) (tris : List ScreenTri) : IO Bool :=
    match tris {
        List.empty => IO.pure true,
        List.cons t rest => do {
            let same <- raster_diff_one w h t;
            if same
            then raster_diff_list w h rest
            else IO.pure false
        }
    }

#[test]
def test_the_incremental_fill_matches_the_reference_on_random_triangles : IO Bool := do {
    let w : I64 := 40;
    let h : I64 := 30;
    raster_diff_triangles w h (I64.to_f64 w) (I64.to_f64 h) 0 96 12345
}

#[test]
def test_the_incremental_fill_matches_the_reference_on_nice_triangles : IO Bool := do {
    let w : I64 := 40;
    let h : I64 := 30;
    raster_diff_list w h raster_nice_tris
}
