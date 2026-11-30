// forge-studio-native: text through a corrected glyph mask.
//
// Why this exists: at the pinned canopy (and still at the `85b011a7` pin),
// `canopy_raster::raster.mask_row` conses a row's coverage left-to-right and
// returns the accumulator without reversing it, so every glyph mask is
// mirrored inside its box. The fix is one line upstream (and lives on an
// unmerged canopy branch), but Forge cannot edit a git mote; this module
// builds the mask from canopy_text's outlines and the public coverage helpers
// with the row in the order `Canvas.blend` expects.
//
// Painting mirrors canopy's text walk (`shape` -> per-glyph mask -> coverage
// blend) but owns the mask cache, so a frame does not re-rasterize glyphs. The
// font is parsed once by the shell and threaded through `StudioTextRenderer`.

use std::list {}
use init::shared {Shared}
use canopy_layout {Point}
use canopy_paint {Color, Color.rgb, Color.to_bytes, ColorBytes, PathCmd}
use canopy {Primitive}
use canopy_text {
    Font, Font.outline, Font.units_per_em, Font.glyph, Outline, outline_at,
    Glyph, Glyph.gid, Glyph.x, Shaped, Shaped.glyphs, shape
}
use canopy_raster {
    Canvas, Canvas.blend, Canvas.clear, Canvas.pixel,
    State, State.start, State.clip, State.push, State.pop,
    Clip, Clip.covers, Clip.full, Rings, draw_one, shifted,
    bounds_of, bounds_x0, bounds_y0, bounds_x1, bounds_y1,
    rings_of, pixel_coverage, coverage_byte, coverage_frac
}

// ── The mask ─────────────────────────────────────────────────────────

/// One rasterized glyph at one pixel size, in glyph space: the baseline is
/// `(0, 0)`, `x0`/`y0` are the outline's top-left bearing, and `mask` is
/// `w * h` coverage bytes read left-to-right, top-to-bottom.
pub struct TextGlyphMask {
    gid : I64,
    px : F64,
    x0 : I64,
    y0 : I64,
    w : I64,
    h : I64,
    mask : List U8
}

/// The mask is immutable; the identity copy lets the blit walk read its fields
/// across rows (the `List` is shared, never mutated).
pub instance Copy TextGlyphMask {
    def copy (m : TextGlyphMask) : Pair TextGlyphMask TextGlyphMask := Pair.pair m m
}

/// One row's coverage bytes, LEFT TO RIGHT.
///
/// This is `canopy_raster`'s `mask_row` with the missing `List.reverse`: the
/// recursion conses from `dx = 0` upward, so `acc` is reversed until the base
/// case flips it back. Without that flip every glyph is mirrored.
#[terminating]
def text_mask_row (rings : Rings) (x0 : I64) (y : I64) (w : I64)
    (dx : I64) (acc : List U8) : List U8 :=
    if I64.lt (I64.sub w 1i64) dx
    then List.reverse acc
    else
        let cov : F64 :=
            pixel_coverage rings (I64.to_f64 (I64.add x0 dx)) (I64.to_f64 y) in
        text_mask_row rings x0 y w (I64.add dx 1i64)
            (List.cons (coverage_byte cov) acc)

/// Rows top to bottom, each row left to right.
#[terminating]
def text_mask_rows (rings : Rings) (x0 : I64) (y0 : I64) (w : I64) (h : I64)
    (dy : I64) (acc : List U8) : List U8 :=
    if I64.lt (I64.sub h 1i64) dy
    then acc
    else text_mask_rows rings x0 y0 w h (I64.add dy 1i64)
        (List.append acc (text_mask_row rings x0 (I64.add y0 dy) w 0i64 List.empty))

/// `gid` at `px`, rasterized in glyph space. The commands are shared because
/// both the bounds pass and the coverage pass consume a `List PathCmd`; the
/// font is shared because several passes read it.
pub def studio_text_glyph_mask (font : Shared Font) (gid : I64) (px : F64)
    : TextGlyphMask :=
    let outline : Outline := Font.outline (Shared.get font) gid in
    let cmds : Shared (List PathCmd) := Shared.of
        (outline_at outline 0.0 0.0 px (Font.units_per_em (Shared.get font))) in
    let b := bounds_of (Shared.get cmds) in
    let x0 : I64 := bounds_x0 b in
    let y0 : I64 := bounds_y0 b in
    let w : I64 := I64.sub (bounds_x1 b) x0 in
    let h : I64 := I64.sub (bounds_y1 b) y0 in
    let rings : Rings := rings_of (Shared.get cmds) in
    let mask : List U8 :=
        if Bool.or (I64.lt w 1i64) (I64.lt h 1i64)
        then List.empty
        else text_mask_rows rings x0 y0 w h 0i64 List.empty in
    let m : TextGlyphMask :=
        { gid := gid, px := px, x0 := x0, y0 := y0, w := w, h := h, mask := mask } in
    m

/// A mask byte; 0 outside the list.
pub def studio_text_coverage (m : TextGlyphMask) (dx : I64) (dy : I64) : I64 :=
    match (List.get (I64.add (I64.mul dy m.w) dx) m.mask) {
        Option.some b => U8.to_i64 b,
        Option.none => 0i64
    }

// ── The cache ────────────────────────────────────────────────────────

/// Corrected masks, newest first. One renderer carries one face, so the key is
/// `(gid, px)`; the pen is applied at blit time and never affects the mask.
pub struct TextMaskCache {
    entries : List TextGlyphMask
}

/// Immutable (masks are never mutated), so the identity copy is safe and makes
/// a cache value usable across the find/add/return paths without re-wrapping.
pub instance Copy TextMaskCache {
    def copy (c : TextMaskCache) : Pair TextMaskCache TextMaskCache := Pair.pair c c
}

pub def TextMaskCache.empty : TextMaskCache :=
    let c : TextMaskCache := { entries := List.empty } in c

#[terminating]
def text_cache_find_go (es : List TextGlyphMask) (gid : I64) (px : F64)
    : Option TextGlyphMask :=
    match es {
        List.empty => Option.none,
        List.cons m rest =>
            if Bool.and (I64.beq m.gid gid) (F64.beq m.px px)
            then Option.some m
            else text_cache_find_go rest gid px
    }

pub def TextMaskCache.find (c : TextMaskCache) (gid : I64) (px : F64)
    : Option TextGlyphMask :=
    text_cache_find_go c.entries gid px

pub def TextMaskCache.add (c : TextMaskCache) (m : TextGlyphMask) : TextMaskCache :=
    { c with entries := List.cons m c.entries }

// ── The renderer ─────────────────────────────────────────────────────

pub struct StudioTextRenderer {
    font : Shared Font,
    cache : TextMaskCache
}

/// Immutable: the font is shared and the cache only grows by replacement.
pub instance Copy StudioTextRenderer {
    def copy (r : StudioTextRenderer)
        : Pair StudioTextRenderer StudioTextRenderer := Pair.pair r r
}

pub def studio_text_renderer_make (font : Shared Font) : StudioTextRenderer :=
    let r : StudioTextRenderer := { font := font, cache := TextMaskCache.empty } in r

#[terminating]
def studio_text_blit_cols (c : Canvas) (m : TextGlyphMask) (ox : I64) (oy : I64)
    (px : ColorBytes) (k : Clip) (dy : I64) (dx : I64) : IO Unit :=
    if I64.lt (I64.sub m.w 1i64) dx
    then IO.pure Unit.unit
    else
        let i : I64 := I64.add (I64.mul dy m.w) dx in
        match (List.get i m.mask) {
            Option.none => studio_text_blit_cols c m ox oy px k dy (I64.add dx 1i64),
            Option.some cov =>
                let x : I64 := I64.add ox dx in
                let y : I64 := I64.add oy dy in
                if Bool.or (I64.beq (U8.to_i64 cov) 0i64)
                    (Bool.not (Clip.covers k x y))
                then studio_text_blit_cols c m ox oy px k dy (I64.add dx 1i64)
                else do {
                    let _ <- Canvas.blend c x y px (coverage_frac (U8.to_i64 cov));
                    studio_text_blit_cols c m ox oy px k dy (I64.add dx 1i64)
                }
        }

#[terminating]
def studio_text_blit_rows (c : Canvas) (m : TextGlyphMask) (ox : I64) (oy : I64)
    (px : ColorBytes) (k : Clip) (dy : I64) : IO Unit :=
    if I64.lt (I64.sub m.h 1i64) dy
    then IO.pure Unit.unit
    else do {
        let _ <- studio_text_blit_cols c m ox oy px k dy 0i64;
        studio_text_blit_rows c m ox oy px k (I64.add dy 1i64)
    }

/// One mask at the pen position, baselined at `baseline` (canopy's
/// `Primitive.text_run` origin is already the baseline).
def studio_text_blit (c : Canvas) (m : TextGlyphMask) (pen_x : F64)
    (baseline : F64) (col : Color) (k : Clip) : IO Unit :=
    let px : ColorBytes := Color.to_bytes col in
    let ox : I64 := I64.add (F64.to_i64 (F64.round pen_x)) m.x0 in
    let oy : I64 := I64.add (F64.to_i64 (F64.round baseline)) m.y0 in
    studio_text_blit_rows c m ox oy px k 0i64

#[terminating]
def studio_text_glyphs (r : StudioTextRenderer) (c : Canvas) (gs : List Glyph)
    (origin : Point) (col : Color) (px : F64) (k : Clip)
    : IO StudioTextRenderer :=
    match gs {
        List.empty => IO.pure r,
        List.cons g rest => do {
            let gid : I64 := Glyph.gid g;
            let pen_x : F64 := origin.x + Glyph.x g;
            match (TextMaskCache.find r.cache gid px) {
                Option.some m => do {
                    let _ <- studio_text_blit c m pen_x origin.y col k;
                    studio_text_glyphs r c rest origin col px k
                },
                Option.none => do {
                    let m : TextGlyphMask := studio_text_glyph_mask r.font gid px;
                    let _ <- studio_text_blit c m pen_x origin.y col k;
                    let r2 : StudioTextRenderer :=
                        { r with cache := TextMaskCache.add r.cache m };
                    studio_text_glyphs r2 c rest origin col px k
                }
            }
        }
    }

pub def studio_text_run (r : StudioTextRenderer) (c : Canvas) (origin : Point)
    (px : F64) (text : String) (col : Color) (k : Clip) : IO StudioTextRenderer := do {
    let sh : Shaped := shape (Shared.get r.font) text px;
    studio_text_glyphs r c (Shaped.glyphs sh) origin col px k
}

/// `p` shifted by `(dx, dy)` for `draw_one`; the identity when there is no
/// offset (canopy emits no `translate` today, so this is the common path).
def text_offset_prim (p : Primitive) (dx : F64) (dy : F64) : Primitive :=
    if Bool.and (F64.beq dx 0.0) (F64.beq dy 0.0)
    then p
    else Primitive.translate dx dy (List.cons p List.empty)

/// Draw `prims` with text runs drawn from corrected masks and every other
/// primitive delegated to `canopy_raster::draw_one`. The returned renderer
/// carries the grown mask cache.
#[terminating]
def studio_text_walk (r : StudioTextRenderer) (c : Canvas) (prims : List Primitive)
    (dx : F64) (dy : F64) (s : State) : IO (Pair StudioTextRenderer State) :=
    match prims {
        List.empty => IO.pure (Pair.pair r s),
        List.cons p rest =>
            match p {
                Primitive.text_run origin _ px text col => do {
                    let o : Point := { x := origin.x + dx, y := origin.y + dy };
                    let r2 <- studio_text_run r c o px text col (State.clip s);
                    studio_text_walk r2 c rest dx dy s
                },
                Primitive.push_clip rect =>
                    studio_text_walk r c rest dx dy (State.push s (shifted rect dx dy)),
                Primitive.pop_clip =>
                    studio_text_walk r c rest dx dy (State.pop s),
                Primitive.translate tdx tdy body => do {
                    let inner <- studio_text_walk r c body (dx + tdx) (dy + tdy) s;
                    match inner {
                        Pair.pair r2 s2 => studio_text_walk r2 c rest dx dy s2
                    }
                },
                Primitive.fill_rect rr radius col => do {
                    let s2 <- draw_one c
                        (text_offset_prim (Primitive.fill_rect rr radius col) dx dy) s;
                    studio_text_walk r c rest dx dy s2
                },
                Primitive.stroke_rect rr radius w col => do {
                    let s2 <- draw_one c
                        (text_offset_prim (Primitive.stroke_rect rr radius w col) dx dy) s;
                    studio_text_walk r c rest dx dy s2
                },
                Primitive.fill_path cmds col => do {
                    let s2 <- draw_one c
                        (text_offset_prim (Primitive.fill_path cmds col) dx dy) s;
                    studio_text_walk r c rest dx dy s2
                },
                Primitive.image rr handle => do {
                    let s2 <- draw_one c
                        (text_offset_prim (Primitive.image rr handle) dx dy) s;
                    studio_text_walk r c rest dx dy s2
                }
            }
    }

/// Clear to `bg`, then paint the frame. Canopy's `paint_font` is replaced
/// because its text path is the mirrored one.
pub def studio_text_paint (r : StudioTextRenderer) (c : Canvas) (bg : Color)
    (prims : List Primitive) : IO StudioTextRenderer := do {
    Canvas.clear c bg;
    let res <- studio_text_walk r c prims 0.0 0.0 (State.start c);
    match res {
        Pair.pair r2 _ => IO.pure r2
    }
}

// ── The orientation gate ─────────────────────────────────────────────

/// A `(dx, dy)` whose pixel is fully covered while its horizontal mirror is
/// empty — a pixel that proves the row's direction.
#[terminating]
def text_probe_pixel_go (m : TextGlyphMask) (dy : I64) (dx : I64)
    : Option (Pair I64 I64) :=
    if I64.lt (I64.sub m.h 1i64) dy
    then Option.none
    else if I64.lt (I64.sub m.w 1i64) dx
    then text_probe_pixel_go m (I64.add dy 1i64) 0i64
    else
        let full : Bool := I64.beq (studio_text_coverage m dx dy) 255i64 in
        let empty : Bool := I64.beq
            (studio_text_coverage m (I64.sub (I64.sub m.w 1i64) dx) dy) 0i64 in
        if Bool.and full empty
        then Option.some (Pair.pair dx dy)
        else text_probe_pixel_go m dy (I64.add dx 1i64)

pub def text_probe_pixel (m : TextGlyphMask) : Option (Pair I64 I64) :=
    text_probe_pixel_go m 0i64 0i64

/// Paint `F` on a white canvas and assert the fully covered stem pixel is dark
/// while its mirror is still white. A mirrored row builder lands the ink on the
/// wrong side.
pub def studio_text_probe (font : Shared Font) (px : F64) : IO Bool := do {
    let c <- Canvas.new 240i64 160i64;
    Canvas.clear c (Color.rgb 255 255 255);
    let r : StudioTextRenderer := studio_text_renderer_make font;
    let origin : Point := { x := 24.0, y := 120.0 };
    let r2 <- studio_text_run r c origin px "F" (Color.rgb 0 0 0)
        (Clip.full c);
    let gid : I64 := Font.glyph (Shared.get r2.font) 70i64;
    let m : TextGlyphMask := studio_text_glyph_mask r2.font gid px;
    match (text_probe_pixel m) {
        Option.none => IO.pure false,
        Option.some p =>
            match p {
                Pair.pair dx dy =>
                    let ox : I64 := I64.add (F64.to_i64 (F64.round origin.x)) m.x0 in
                    let oy : I64 := I64.add (F64.to_i64 (F64.round origin.y)) m.y0 in
                    let ink : ColorBytes := Canvas.pixel c (I64.add ox dx) (I64.add oy dy) in
                    let mirror : ColorBytes := Canvas.pixel c
                        (I64.add ox (I64.sub (I64.sub m.w 1i64) dx))
                        (I64.add oy dy) in
                    IO.pure (Bool.and (I64.lt (U8.to_i64 ink.r) 128i64)
                        (Bool.not (I64.lt (U8.to_i64 mirror.r) 128i64)))
            }
    }
}
