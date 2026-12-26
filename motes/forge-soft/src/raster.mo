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
// ## The inner loop: incremental scanline, public natives only
//
// An edge function is affine in the pixel centre: for the edge p->q,
//
//     w(px, py) = A*px + B*py + C,  A = -(q.y - p.y), B = q.x - p.x.
//
// So the fill walks a row by adding A per pixel and steps to the next row by
// adding B, and the barycentric depth -- itself affine in (px, py) -- by
// adding its own two slopes. The per-triangle setup evaluates the three edge
// functions exactly once, at the first pixel centre, with the same `edge_at`
// the old per-pixel path called for every pixel; every later value is one
// increment away.
//
// The increments are pre-negated so each step spells `F64.sub value neg`,
// and the comparisons spell `F64.gt`: those, the `I64.*` family and the
// `Buf.*_own` accessors are the public natives `init` exports. The class
// operators (`+`, `*`, `/`, `<`) dispatch through `__Dict_*` and allocate a
// closure and a constructor per evaluation -- the old per-pixel `edge_at`
// calls spelled their arithmetic that way and cost 366 ms/frame at 960x540;
// this loop measures 72-76 ms/frame for the same scene (5x), with the game
// step dropping 16 -> 8 ms from the relieved GC pressure -- so the
// per-pixel path contains none of them. The per-triangle setup still uses
// the class operators; that is once per triangle, not once per pixel.
//
// The tradeoff is floating-point drift: an incremented value rounds at every
// step where the direct evaluation rounded once, so a pixel whose exact edge
// function is zero can flip sides of the inside test, and an interpolated
// depth can differ in the last ulps. `tests/raster_tests.mo` runs this fill
// against a direct per-pixel reference over deterministic triangles and pins
// the agreement (colour bytes exactly, depth within float noise).
//
// The pixel loop threads the two payloads as BARE `Buf` handles through the
// `_own` accessors -- one owning use per binder per step, which is what the
// affine rule wants. A per-pixel `Shared.read` would allocate a closure per
// pixel, which is exactly the per-pixel call cost the measurements above
// refuse, so the `Shared` handles stay at the public boundary: `soft_raster_tri`
// hands the payloads to the loop once per triangle and the loop carries them
// itself.

use init::buf {Buf, Buf.get_f64_own, Buf.set_u8_own, Buf.set_f64_own}
use init::number {}
use forge_math {f64_min, f64_max, f64_floor, f64_abs}
use lib::clip {ScreenTri, ScreenVert}
use lib::shade {Rgba8, rgba_r, rgba_g, rgba_b, rgba_a}

// ── The F64 arithmetic ──────────────────────────────────────────────
//
// `init::number` keeps `F64.add`/`mul`/`div`/`lt` **private**; only
// `F64.sub`, `F64.beq` and `F64.gt` are `pub`. A non-core mote may not
// declare the underlying `#[native]` symbols itself (upstream `762b51f6`),
// so any arithmetic that is not `sub`/`beq`/`gt` spells through the class
// operators, which dispatch through the `pub` `Add`/`Mul`/`Div`/`BOrd F64`
// instances. The loop below is spelled so that no class operator is
// evaluated per pixel; the setup below the loop is once per triangle.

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
        // Edge coefficients. w0 is the edge b->c, w1 the edge c->a, w2 the
        // edge a->b (the same pairing `edge_at` uses at the call sites
        // below). A is the per-pixel increment, B the per-row one.
        let ea0 : F64 := F64.sub b.y c.y;
        let ea1 : F64 := F64.sub c.y a.y;
        let ea2 : F64 := F64.sub a.y b.y;
        let eb0 : F64 := F64.sub c.x b.x;
        let eb1 : F64 := F64.sub a.x c.x;
        let eb2 : F64 := F64.sub b.x a.x;
        // Pre-negated increments: stepping adds A, spelled as `sub` of -A.
        let na0 : F64 := F64.sub 0.0 ea0;
        let na1 : F64 := F64.sub 0.0 ea1;
        let na2 : F64 := F64.sub 0.0 ea2;
        let nb0 : F64 := F64.sub 0.0 eb0;
        let nb1 : F64 := F64.sub 0.0 eb1;
        let nb2 : F64 := F64.sub 0.0 eb2;
        // The depth slopes: z = (w0*a.z + w1*b.z + w2*c.z) / area, and each
        // w is affine, so z is affine with these two slopes. Class operators,
        // once per triangle.
        let dzdx : F64 := ((ea0 * a.z) + (ea1 * b.z) + (ea2 * c.z)) / area;
        let dzdy : F64 := ((eb0 * a.z) + (eb1 * b.z) + (eb2 * c.z)) / area;
        let ndx : F64 := F64.sub 0.0 dzdx;
        let ndy : F64 := F64.sub 0.0 dzdy;
        // The anchor: the first pixel centre, evaluated exactly the way the
        // old per-pixel path evaluated every pixel.
        let px0 : F64 := (I64.to_f64 x0) + 0.5;
        let py0 : F64 := (I64.to_f64 y0) + 0.5;
        let w0s : F64 := edge_at b c px0 py0;
        let w1s : F64 := edge_at c a px0 py0;
        let w2s : F64 := edge_at a b px0 py0;
        let zs : F64 := (((w0s * a.z) + (w1s * b.z)) + (w2s * c.z)) / area;
        Shared.read cs (fn cbuf => Shared.read ds (fn dbuf =>
            fill_rows cbuf dbuf w x0 x1 y0 y1 cr cg cb ca
                na0 na1 na2 nb0 nb1 nb2 ndx ndy w0s w1s w2s zs))
    }

/// The row walk. `w0s`/`w1s`/`w2s`/`zs` are the edge functions and the depth
/// at the row's FIRST pixel centre; each row steps them by the pre-negated
/// row increments. `idx0` is the row's first pixel index (`y * w + x0`).
#[partial]
def fill_rows (cs : Buf U8) (ds : Buf F64) (w : I64)
    (x0 : I64) (x1 : I64) (y : I64) (y1 : I64)
    (cr : U8) (cg : U8) (cb : U8) (ca : U8)
    (na0 : F64) (na1 : F64) (na2 : F64)
    (nb0 : F64) (nb1 : F64) (nb2 : F64)
    (ndx : F64) (ndy : F64)
    (w0s : F64) (w1s : F64) (w2s : F64) (zs : F64) : IO Unit :=
    if I64.gt y y1
    then IO.pure unit
    else
        let idx0 : I64 := I64.add (I64.mul y w) x0 in
        match (fill_cols cs ds idx0 x0 x1 cr cg cb ca na0 na1 na2 ndx w0s w1s w2s zs) {
            Pair.pair cs1 ds1 =>
                fill_rows cs1 ds1 w x0 x1 (I64.add y 1) y1 cr cg cb ca
                    na0 na1 na2 nb0 nb1 nb2 ndx ndy
                    (F64.sub w0s nb0) (F64.sub w1s nb1) (F64.sub w2s nb2)
                    (F64.sub zs ndy)
        }

/// One pixel: the inside test on the three carried edge functions, the depth
/// test against the buffer, and four byte stores plus one depth store when
/// the pixel wins. Every arithmetic step is a public native (`F64.sub`,
/// `F64.gt`, `I64.add`, `I64.mul`, the `Buf.*_own` accessors); no class
/// operator is evaluated here. The buffers travel as bare handles threaded
/// through the `_own` accessors and come back as the `Pair` the row walk
/// passes on.
#[partial]
def fill_cols (cs : Buf U8) (ds : Buf F64)
    (idx : I64) (x : I64) (x1 : I64)
    (cr : U8) (cg : U8) (cb : U8) (ca : U8)
    (na0 : F64) (na1 : F64) (na2 : F64) (ndx : F64)
    (w0 : F64) (w1 : F64) (w2 : F64) (z : F64) : Pair (Buf U8) (Buf F64) :=
    if I64.gt x x1
    then Pair.pair cs ds
    else if F64.gt w0 0.0 || F64.gt w1 0.0 || F64.gt w2 0.0
    then fill_cols cs ds (I64.add idx 1) (I64.add x 1) x1 cr cg cb ca
            na0 na1 na2 ndx
            (F64.sub w0 na0) (F64.sub w1 na1) (F64.sub w2 na2) (F64.sub z ndx)
    else
        match (Buf.get_f64_own ds idx) {
            Pair.pair zold ds1 =>
                if F64.gt zold z
                then
                    let at : I64 := I64.mul idx 4 in
                    let cs1 : Buf U8 := Buf.set_u8_own cs at cr in
                    let cs2 : Buf U8 := Buf.set_u8_own cs1 (I64.add at 1) cg in
                    let cs3 : Buf U8 := Buf.set_u8_own cs2 (I64.add at 2) cb in
                    let cs4 : Buf U8 := Buf.set_u8_own cs3 (I64.add at 3) ca in
                    let ds2 : Buf F64 := Buf.set_f64_own ds1 idx z in
                    fill_cols cs4 ds2 (I64.add idx 1) (I64.add x 1) x1 cr cg cb ca
                        na0 na1 na2 ndx
                        (F64.sub w0 na0) (F64.sub w1 na1) (F64.sub w2 na2) (F64.sub z ndx)
                else fill_cols cs ds1 (I64.add idx 1) (I64.add x 1) x1 cr cg cb ca
                        na0 na1 na2 ndx
                        (F64.sub w0 na0) (F64.sub w1 na1) (F64.sub w2 na2) (F64.sub z ndx)
        }
