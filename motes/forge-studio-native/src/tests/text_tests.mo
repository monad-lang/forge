// Text rendering through canopy's own raster path.
//
// SDL-free: `canopy_text`'s bundled face, `canopy_raster`'s mask and canvas.
// These two tests pin what the deleted `studio_text` workaround used to own:
// the mask row runs left to right (upstream `mask_row` was fixed at this pin),
// and a painted glyph lands upright.

use std::list {}
use canopy_layout {Point, TextMetrics, TextMetrics.font}
use canopy_paint {Color}
use canopy {Primitive, FontId, FontId.of_id}
use canopy_text {Font, Font.glyph, font, metrics}
use canopy_raster {
    Canvas, Canvas.new, Canvas.clear, Canvas.pixel,
    MaskEntry, glyph_mask,
    State, State.start, State.with_font, draw_with
}

/// `F`'s glyph id in the bundled face.
def text_f_gid (u : Unit) : I64 := Font.glyph (font unit) 70i64

/// One coverage byte, by row-major index.
def mask_byte (m : MaskEntry) (i : I64) : I64 :=
    match List.get i m.mask {
        Option.some b => U8.to_i64 b,
        Option.none => 0i64,
    }

/// Scan row-major for a fully covered byte whose horizontal mirror is empty.
///
/// Answers `(-1, -1)` when there is none. A mirrored rasterizer would put that
/// pixel on the other side of the box, so finding it at all is not enough --
/// the painter test below checks the side.
#[terminating]
def mask_find_asymmetric (m : MaskEntry) (dx : I64) (dy : I64) : Pair I64 I64 :=
    if I64.lt (I64.sub m.h 1i64) dy
    then Pair.pair (0i64 - 1i64) (0i64 - 1i64)
    else if I64.lt (I64.sub m.w 1i64) dx
    then mask_find_asymmetric m 0i64 (I64.add dy 1i64)
    else
        let row : I64 := I64.mul dy m.w in
        let mirror_dx : I64 := I64.sub (I64.sub m.w 1i64) dx in
        if Bool.and
            (I64.beq (mask_byte m (I64.add row dx)) 255i64)
            (I64.beq (mask_byte m (I64.add row mirror_dx)) 0i64)
        then Pair.pair dx dy
        else mask_find_asymmetric m (I64.add dx 1i64) dy

// ── Mask orientation ─────────────────────────────────────────────────

/// `F` at 48 px has at least one fully covered pixel whose mirror is empty.
#[test]
def test_glyph_mask_is_not_mirrored : Bool :=
    let m : MaskEntry := glyph_mask (font unit) (text_f_gid unit) 48.0 0.0 0.0 in
    match mask_find_asymmetric m 0i64 0i64 {
        Pair.pair dx _ => I64.gt dx (0i64 - 1i64)
    }

// ── The painter ──────────────────────────────────────────────────────

/// End to end: paint `F` through canopy's registered font, then assert the
/// asymmetric mask pixel is dark on the canvas while its mirror is still the
/// white background. A mirrored mask fails this (ink on the wrong side).
#[test]
def test_painter_draws_upright : IO Bool := do {
    let m : TextMetrics := metrics unit;
    let fid : FontId := FontId.of_id (TextMetrics.font m);
    let ink : Color := Color.rgb 0 0 0;
    let bg : Color := Color.rgb 255 255 255;
    let gid : I64 := text_f_gid unit;
    let mask : MaskEntry := glyph_mask (font unit) gid 48.0 24.0 96.0;
    let c <- Canvas.new 160i64 120i64;
    Canvas.clear c bg;
    let origin : Point := { x := 24.0, y := 96.0 };
    let prims : List Primitive :=
        [Primitive.text_run origin fid 48.0 "F" ink];
    let st : State := State.with_font (State.start c) fid (font unit);
    draw_with c prims st;
    match mask_find_asymmetric mask 0i64 0i64 {
        Pair.pair dx dy =>
            if I64.lt dx 0i64
            then IO.pure false
            else
                let ox : I64 := I64.add 24i64 mask.x0 in
                let oy : I64 := I64.add 96i64 mask.y0 in
                let x : I64 := I64.add ox dx in
                let y : I64 := I64.add oy dy in
                let mirror_x : I64 := I64.add ox (I64.sub (I64.sub mask.w 1i64) dx) in
                let drawn := Canvas.pixel c x y in
                let mirror := Canvas.pixel c mirror_x y in
                IO.pure (Bool.and
                    (I64.lt (U8.to_i64 drawn.r) 128i64)
                    (I64.gt (U8.to_i64 mirror.r) 128i64))
    }
}
