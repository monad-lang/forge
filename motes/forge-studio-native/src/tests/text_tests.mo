// The corrected glyph path: row orientation, coverage, cache, clips and the
// end-to-end painter. SDL-free: Canvas + canopy_text/raster only.

use std::list {}
use init::shared {Shared}
use canopy_layout {Point}
use canopy_paint {Color, Color.rgb, PathCmd}
use canopy {Primitive, FontId, FontId.of_id}
use canopy_text {
    Font, Font.glyph, Font.outline, Font.units_per_em, font, outline_at
}
use canopy_raster {
    Canvas, Canvas.new, Canvas.clear, Canvas.pixel, Clip, Clip.none, Clip.full,
    rings_of, pixel_coverage, coverage_byte
}
use lib::studio_text {
    StudioTextRenderer, TextGlyphMask, TextMaskCache,
    TextMaskCache.empty, TextMaskCache.add, TextMaskCache.find,
    studio_text_glyph_mask, studio_text_coverage, text_probe_pixel,
    studio_text_renderer_make, studio_text_run, studio_text_paint, studio_text_probe
}

/// Dark pixels in a canvas rect.
#[terminating]
def text_dark_go (c : Canvas) (x0 : I64) (y0 : I64) (w : I64) (h : I64)
    (dx : I64) (dy : I64) (acc : I64) : I64 :=
    if I64.lt (I64.sub h 1i64) dy
    then acc
    else if I64.lt (I64.sub w 1i64) dx
    then text_dark_go c x0 y0 w h 0i64 (I64.add dy 1i64) acc
    else
        let px := Canvas.pixel c (I64.add x0 dx) (I64.add y0 dy) in
        let ink : I64 := if I64.lt (U8.to_i64 px.r) 128i64 then 1i64 else 0i64 in
        text_dark_go c x0 y0 w h (I64.add dx 1i64) dy (I64.add acc ink)

def text_dark_in (c : Canvas) (x0 : I64) (y0 : I64) (w : I64) (h : I64) : I64 :=
    text_dark_go c x0 y0 w h 0i64 0i64 0i64

/// The `F` glyph id at this font.
def text_f_gid (f : Shared Font) : I64 := Font.glyph (Shared.get f) 70i64

// ── Mask orientation and coverage ────────────────────────────────────

/// A fully covered pixel whose horizontal mirror is empty can only exist when
/// the row runs left to right; a mirrored builder puts it on the other side.
#[test]
def test_text_mask_has_an_asymmetric_pixel : Bool :=
    let f : Shared Font := Shared.of (font unit) in
    let m : TextGlyphMask := studio_text_glyph_mask f (text_f_gid f) 48.0 in
    match text_probe_pixel m {
        Option.none => false,
        Option.some p =>
            match p {
                Pair.pair dx dy =>
                    Bool.and
                        (I64.beq (studio_text_coverage m dx dy) 255i64)
                        (I64.beq
                            (studio_text_coverage m (I64.sub (I64.sub m.w 1i64) dx) dy)
                            0i64)
            }
    }

/// The mask byte is the same coverage the public rasterizer computes for that
/// pixel, so the mask is not a different rendering.
#[test]
def test_text_mask_byte_matches_pixel_coverage : Bool :=
    let f : Shared Font := Shared.of (font unit) in
    let gid : I64 := text_f_gid f in
    let m : TextGlyphMask := studio_text_glyph_mask f gid 48.0 in
    let cmds : Shared (List PathCmd) := Shared.of
        (outline_at (Font.outline (Shared.get f) gid) 0.0 0.0 48.0
            (Font.units_per_em (Shared.get f))) in
    let rings := rings_of (Shared.get cmds) in
    let want : I64 := U8.to_i64
        (coverage_byte (pixel_coverage rings (I64.to_f64 m.x0) (I64.to_f64 m.y0))) in
    I64.beq (studio_text_coverage m 0i64 0i64) want

// ── Cache ────────────────────────────────────────────────────────────

#[test]
def test_mask_cache_keys_on_glyph_and_size : Bool :=
    let f : Shared Font := Shared.of (font unit) in
    let gid : I64 := text_f_gid f in
    let m : TextGlyphMask := studio_text_glyph_mask f gid 48.0 in
    let c0 : TextMaskCache := TextMaskCache.empty in
    let c1 : TextMaskCache := TextMaskCache.add c0 m in
    match TextMaskCache.find c1 gid 48.0 {
        Option.none => false,
        Option.some _ =>
            match TextMaskCache.find c1 gid 32.0 {
                Option.some _ => false,
                Option.none =>
                    match TextMaskCache.find c1 (I64.add gid 1i64) 48.0 {
                        Option.some _ => false,
                        Option.none => true
                    }
            }
    }

// ── The painter ──────────────────────────────────────────────────────

/// End to end: paint `F` and assert the covered stem pixel is dark while its
/// mirror is still the white background.
#[test]
def test_painter_draws_upright : IO Bool :=
    studio_text_probe (Shared.of (font unit)) 48.0

/// The painter leaves the canvas untouched under an empty clip and paints
/// under a full one.
#[test]
def test_text_run_respects_the_clip : IO Bool := do {
    let f : Shared Font := Shared.of (font unit);
    let origin : Point := { x := 24.0, y := 120.0 };
    let r : StudioTextRenderer := studio_text_renderer_make f;
    let c1 <- Canvas.new 240i64 160i64;
    Canvas.clear c1 (Color.rgb 255 255 255);
    let r2 <- studio_text_run r c1 origin 48.0 "F" (Color.rgb 0 0 0) Clip.none;
    let none_ink : I64 := text_dark_in c1 0i64 0i64 240i64 160i64;
    let c2 <- Canvas.new 240i64 160i64;
    Canvas.clear c2 (Color.rgb 255 255 255);
    let _ <- studio_text_run r2 c2 origin 48.0 "F" (Color.rgb 0 0 0) (Clip.full c2);
    let full_ink : I64 := text_dark_in c2 0i64 0i64 240i64 160i64;
    IO.pure (Bool.and (I64.beq none_ink 0i64) (I64.gt full_ink 0i64))
}

/// One paint of `"FF"` rasterizes one mask, and the walker intercepts the
/// `text_run` primitive (the cache only grows through our path).
#[test]
def test_paint_caches_one_mask_per_glyph : IO Bool := do {
    let f : Shared Font := Shared.of (font unit);
    let c <- Canvas.new 240i64 160i64;
    let r : StudioTextRenderer := studio_text_renderer_make f;
    let origin : Point := { x := 24.0, y := 120.0 };
    let prims : List Primitive :=
        [Primitive.text_run origin (FontId.of_id 0i64) 48.0 "FF" (Color.rgb 0 0 0)];
    let r2 <- studio_text_paint r c (Color.rgb 255 255 255) prims;
    IO.pure (I64.beq (List.length r2.cache.entries) 1i64)
}
