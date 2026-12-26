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
    State, State.start, State.with_font, draw_with
}

/// `F`'s glyph id in the bundled face.
def text_f_gid (u : Unit) : I64 := Font.glyph (font unit) 70i64

// ── Painting ─────────────────────────────────────────────────────────
//
// Both tests assert on the CANVAS, never on `MaskEntry`'s contents. At monad
// `2343fd34` a `Buf` carried back out of an `IO` function through a struct
// field reads as an empty buffer from a caller (`glyph_mask` returns
// `MaskEntry` that way), so a test that inspected `mask.mask` directly would
// be measuring a compiler bug rather than the rasterizer. `Canvas` is built and
// read in the caller's own frame, so `Canvas.pixel` sees the real pixels --
// which is also exactly what the user sees.

/// The number of dark pixels in the painted glyph. The canvas is threaded as
/// a `Shared` handle: the walk reads a pixel and recurses at every step, so a
/// bare `Canvas` parameter would be used twice per step. The index walk counts
/// up toward `w`/`h`, so `#[partial]` is the honest label.
#[partial]
def ink_count (sc : Shared Canvas) (w : I64) (h : I64) (dx : I64) (dy : I64) : I64 :=
    if I64.lt (I64.sub h 1i64) dy
    then 0i64
    else if I64.lt (I64.sub w 1i64) dx
    then ink_count sc w h 0i64 (I64.add dy 1i64)
    else
        let p := Shared.read sc (fn c => Canvas.pixel c dx dy) in
        let dark : I64 := if I64.lt (U8.to_i64 p.r) 128i64 then 1i64 else 0i64 in
        I64.add dark (ink_count sc w h (I64.add dx 1i64) dy)

/// The x centroid of the painted ink, and the count, so a mirrored glyph can be
/// told from an upright one: `F`'s ink leans left of its box's centre.
#[partial]
def ink_sum_x (sc : Shared Canvas) (w : I64) (h : I64) (dx : I64) (dy : I64) : I64 :=
    if I64.lt (I64.sub h 1i64) dy
    then 0i64
    else if I64.lt (I64.sub w 1i64) dx
    then ink_sum_x sc w h 0i64 (I64.add dy 1i64)
    else
        let p := Shared.read sc (fn c => Canvas.pixel c dx dy) in
        let x : I64 := if I64.lt (U8.to_i64 p.r) 128i64 then dx else 0i64 in
        I64.add x (ink_sum_x sc w h (I64.add dx 1i64) dy)

// ── The painter ──────────────────────────────────────────────────────

/// End to end: paint `F` through canopy's registered font and assert real ink
/// landed on the canvas. A mirrored rasterizer changes where, so the second
/// test pins the side.
#[test]
def test_painter_draws_ink : IO Bool := do {
    let m : TextMetrics := metrics unit;
    let sm : Shared TextMetrics := Shared.of m;
    let fid : FontId := FontId.of_id (Shared.read sm (fn mm => TextMetrics.font mm));
    let ink : Color := Color.rgb 0 0 0;
    let bg : Color := Color.rgb 255 255 255;
    let c <- Canvas.new 160i64 120i64;
    let sc : Shared Canvas := Shared.of c;
    Shared.read sc (fn c => Canvas.clear c bg);
    let origin : Point := { x := 24.0, y := 96.0 };
    let prims : List Primitive :=
        [Primitive.text_run origin fid 48.0 "F" ink];
    let st : State := Shared.read sc (fn c => State.with_font (State.start c)
        (FontId.of_id (Shared.read sm (fn mm => TextMetrics.font mm))) (font unit));
    Shared.read sc (fn c => draw_with c prims st);
    let dark : I64 := ink_count sc 160i64 120i64 0i64 0i64;
    IO.pure (I64.gt dark 40i64)
}

/// `F` is not mirrored: its ink sits in the LEFT half of its 48 px advance.
///
/// `F`'s stem is on the left, so an upright glyph puts most ink left of the
/// box's centre; a mirrored one puts it right. Counting the canvas is what the
/// reader sees, and it does not depend on reading a `Buf` back out of a struct.
#[test]
def test_painter_is_not_mirrored : IO Bool := do {
    let m : TextMetrics := metrics unit;
    let sm : Shared TextMetrics := Shared.of m;
    let fid : FontId := FontId.of_id (Shared.read sm (fn mm => TextMetrics.font mm));
    let ink : Color := Color.rgb 0 0 0;
    let bg : Color := Color.rgb 255 255 255;
    let c <- Canvas.new 160i64 120i64;
    let sc : Shared Canvas := Shared.of c;
    Shared.read sc (fn c => Canvas.clear c bg);
    let origin : Point := { x := 24.0, y := 96.0 };
    let prims : List Primitive :=
        [Primitive.text_run origin fid 48.0 "F" ink];
    let st : State := Shared.read sc (fn c => State.with_font (State.start c)
        (FontId.of_id (Shared.read sm (fn mm => TextMetrics.font mm))) (font unit));
    Shared.read sc (fn c => draw_with c prims st);
    let dark : I64 := ink_count sc 160i64 120i64 0i64 0i64;
    let sum_x : I64 := ink_sum_x sc 160i64 120i64 0i64 0i64;
    let advance : I64 := 48i64;
    // Mean ink x is left of the advance's midpoint (pen x 24 + advance/2).
    if I64.lt dark 40i64
    then IO.pure false
    else IO.pure (I64.lt (I64.mul sum_x 2i64) (I64.mul dark (I64.add (I64.mul 2i64 24i64) advance)))
}

