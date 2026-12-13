// forge-soft: the clip-space -> screen-space stage.
//
// Clip space is forge_math's OpenGL convention: a vertex is in front of the
// camera when `w > 0`, and NDC is `x/w`, `y/w` with `z/w` in `[-1, 1]`.
// A triangle that straddles the camera plane cannot be projected (the divide
// flips sign), so it is clipped against `w = eps` first; the resulting 3- or
// 4-gon is fan-triangulated by the renderer.
//
// Screen space is `x` left-to-right and `y` top-to-bottom, matching an RGBA8
// row-major image and `canopy_raster::Canvas`.

use std::derive {derive_copy, derive_clone}
use forge_math {Vec4, v4_add, v4_sub, v4_scale, v4_zero}

/// Anything with `w <= eps` is behind or on the camera plane.
def near_eps : F64 := 0.000001

def in_front (v : Vec4) : Bool := v.w > near_eps

/// The point on `a`-`b` where `w` crosses the near plane.
def crossing (a : Vec4) (b : Vec4) : Vec4 :=
    let t : F64 := (near_eps - a.w) / (b.w - a.w) in
    v4_add a (v4_scale (v4_sub b a) t)

/// A triangle clipped to the near plane: 0, 3 or 4 vertices.
///
/// `SoftClipPoly`, not `ClipPoly`: `forge-physics`' contact module declares
/// its own private `ClipPoly`, and a whole-program binary that links both
/// (the native game host) cannot elaborate either under one bare name.
/// This is the G12 family of cross-mote collisions.
#[derive Copy Clone]
pub struct SoftClipPoly {
    n : I64,
    p0 : Vec4,
    p1 : Vec4,
    p2 : Vec4,
    p3 : Vec4
}

pub def clip_poly_count (p : SoftClipPoly) : I64 := p.n

/// The `i`-th vertex of a clipped polygon, if it has one.
pub def clip_poly_at (p : SoftClipPoly) (i : I64) : Option Vec4 :=
    if i < 0 then Option.none
    else if I64.beq i 0 then Option.some p.p0
    else if I64.beq i 1 then Option.some p.p1
    else if I64.beq i 2 then Option.some p.p2
    else if I64.beq i 3 then Option.some p.p3
    else Option.none

pub def clip_poly_empty : SoftClipPoly :=
    { n := 0, p0 := v4_zero, p1 := v4_zero, p2 := v4_zero, p3 := v4_zero : SoftClipPoly }

/// Append a vertex to the polygon (the capacity is never exceeded: at most
/// four vertices survive one clip plane).
def push (p : SoftClipPoly) (v : Vec4) : SoftClipPoly :=
    if I64.beq p.n 0 then { p with n := 1, p0 := v }
    else if I64.beq p.n 1 then { p with n := 2, p1 := v }
    else if I64.beq p.n 2 then { p with n := 3, p2 := v }
    else { p with n := 4, p3 := v }

/// One Sutherland-Hodgman edge step against the near plane.
def clip_edge (p : SoftClipPoly) (prev : Vec4) (cur : Vec4) : SoftClipPoly :=
    if in_front cur
    then (if in_front prev then push p cur else push (push p (crossing prev cur)) cur)
    else if in_front prev then push p (crossing prev cur)
    else p

/// Clip triangle `a b c` to the near plane.
pub def clip_near (a : Vec4) (b : Vec4) (c : Vec4) : SoftClipPoly :=
    clip_edge (clip_edge (clip_edge clip_poly_empty a b) b c) c a

// ── Screen space ────────────────────────────────────────────────────

/// A projected vertex: pixels and the NDC depth the depth test compares.
#[derive Copy Clone]
pub struct ScreenVert {
    x : F64,
    y : F64,
    z : F64
}

/// NDC -> pixel centre coordinates. `w`/`h` are the image's size.
pub def project (v : Vec4) (w : I64) (h : I64) : ScreenVert :=
    let inv : F64 := 1.0 / v.w in
    let ndc_x : F64 := v.x * inv in
    let ndc_y : F64 := v.y * inv in
    let ndc_z : F64 := v.z * inv in
    { x := (ndc_x * 0.5 + 0.5) * I64.to_f64 w,
      y := (0.5 - ndc_y * 0.5) * I64.to_f64 h,
      z := ndc_z : ScreenVert }

pub def screen_vert (x : F64) (y : F64) (z : F64) : ScreenVert :=
    { x := x, y := y, z := z : ScreenVert }

/// One projected triangle, ready for the fill loop.
#[derive Copy Clone]
pub struct ScreenTri {
    a : ScreenVert,
    b : ScreenVert,
    c : ScreenVert
}

pub def screen_tri (a : ScreenVert) (b : ScreenVert) (c : ScreenVert) : ScreenTri :=
    { a := a, b := b, c := c : ScreenTri }
