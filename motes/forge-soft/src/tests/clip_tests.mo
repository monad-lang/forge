// Native tests for the clip/projection stage: the near-plane polygon, the
// perspective divide and the pixel mapping, plus the byte clamp.

use std::list {}
use forge_math {Vec4, vec4}
use lib::clip {clip_near, clip_poly_count, clip_poly_at, project}
use lib::frame {soft_u8}

def front (x : F64) (y : F64) : Vec4 := vec4 x y 0.0 1.0
def behind (x : F64) (y : F64) : Vec4 := vec4 x y 0.0 (0.0 - 1.0)

#[test]
def test_a_fully_visible_triangle_stays_three : Bool :=
    clip_poly_count (clip_near (front 0.0 0.0) (front 1.0 0.0) (front 0.0 1.0)) == 3

#[test]
def test_a_fully_behind_triangle_is_empty : Bool :=
    clip_poly_count (clip_near (behind 0.0 0.0) (behind 1.0 0.0) (behind 0.0 1.0)) == 0

#[test]
def test_a_crossing_triangle_keeps_front_vertices_only : Bool :=
    let p := clip_near (front 0.0 0.0) (behind 1.0 0.0) (front 0.0 1.0) in
    let n : I64 := clip_poly_count p in
    match clip_poly_at p 0 {
        Option.none => false,
        Option.some v0 =>
            let a : Vec4 := v0 in
            n >= 3 && a.w > 0.0
    }

#[test]
def test_projection_maps_ndc_centre_to_the_pixel_centre : Bool :=
    let s := project (vec4 0.0 0.0 0.0 1.0) 100i64 50i64 in
    F64.beq s.x 50.0 && F64.beq s.y 25.0 && F64.beq s.z 0.0

#[test]
def test_projection_flips_y_for_screen_space : Bool :=
    let s := project (vec4 0.0 1.0 0.0 1.0) 100i64 50i64 in
    F64.beq s.y 0.0 && F64.beq s.x 50.0

#[test]
def test_soft_u8_clamps_and_rounds : Bool :=
    I64.beq (U8.to_i64 (soft_u8 0.5)) 128
        && I64.beq (U8.to_i64 (soft_u8 (0.0 - 1.0))) 0
        && I64.beq (U8.to_i64 (soft_u8 2.0)) 255
