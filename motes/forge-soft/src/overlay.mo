// forge-soft: a headless text overlay.
//
// The native Mo Venture host has no font path: `canopy_raster` cannot be
// linked beside `parsec` at monad `74d9b3cf` (PLAN.md G41), and the glyph
// blit is deferred because a `#[kernel]` has no `U8`<->`I64` casts (G37). So
// this is the smallest thing that puts readable numbers on a frame: a 3x5
// bitmap face for `0`-`9`, `:` and `/`, drawn straight into the RGBA8
// buffer.
//
// It is deliberately not a text layout engine: no measurement, no wrapping,
// no kerning. A caller picks a scale and an origin and gets digits. That
// keeps it out of the deferred glyph-blit work and out of Canopy's way.
//
// Every pixel goes through the same rule as `raster.mo`: direct `F64`/`I64`
// primitives where an operator would class-dispatch (see AGENTS.md). The
// loops here are tiny compared to the triangle fill, but the idiom should not
// be learned wrong from this file.

use init::buf {Buf, Buf.set_u8_own}
use init::number {}

/// A 3x5 glyph, one `I64` per row, bit 2 = leftmost column. Rows are
/// top-down. Only the characters an overlay needs are here.
///
/// Each row is `0bXYZ` written in decimal: 7 = `111` (all three columns),
/// 5 = `101`, 2 = `010`.
def glyph_rows (ch : String) : List I64 :=
    if ch == "0" then [7, 5, 5, 5, 7]
    else if ch == "1" then [2, 6, 2, 2, 7]
    else if ch == "2" then [7, 1, 7, 4, 7]
    else if ch == "3" then [7, 1, 7, 1, 7]
    else if ch == "4" then [5, 5, 7, 1, 1]
    else if ch == "5" then [7, 4, 7, 1, 7]
    else if ch == "6" then [7, 4, 7, 5, 7]
    else if ch == "7" then [7, 1, 2, 2, 2]
    else if ch == "8" then [7, 5, 7, 5, 7]
    else if ch == "9" then [7, 5, 7, 1, 7]
    else if ch == ":" then [0, 2, 0, 2, 0]
    else if ch == "/" then [1, 1, 2, 4, 4]
    else if ch == "." then [0, 0, 0, 0, 2]
    else []

/// The glyph box: 3 columns wide, 5 rows tall, before scaling.
pub def glyph_width : I64 := 3

pub def glyph_height : I64 := 5

/// Advance per character in unscaled cells: the glyph plus one blank column.
pub def glyph_advance : I64 := 4

/// Write one opaque pixel, clamped to the frame. The bounds check is what
/// keeps an overlay at the frame edge from writing past the buffer.
def put_pixel (buf : Buf U8) (w : I64) (h : I64) (x : I64) (y : I64)
    (r : U8) (g : U8) (b : U8) : Buf U8 :=
    if I64.lt x 0 || I64.lt y 0 || Bool.not (I64.lt x w) || Bool.not (I64.lt y h)
    then buf
    else
        let idx : I64 := I64.add (I64.mul y w) x in
        let at : I64 := I64.mul idx 4 in
        let b1 : Buf U8 := Buf.set_u8_own buf at r in
        let b2 : Buf U8 := Buf.set_u8_own b1 (I64.add at 1) g in
        let b3 : Buf U8 := Buf.set_u8_own b2 (I64.add at 2) b in
        Buf.set_u8_own b3 (I64.add at 3) 255u8

/// Is column `c` of `row` set in glyph `g`? Bit 2 is the leftmost column.
def bit_at (g : I64) (c : I64) : Bool :=
    let shift : I64 := I64.sub 2 c in
    I64.beq (I64.and (I64.shr g shift) 1) 1

/// Blit one scaled glyph row: `scale` x `scale` pixels per set cell.
#[terminating]
def blit_cells (buf : Buf U8) (w : I64) (h : I64)
    (x0 : I64) (y0 : I64) (scale : I64) (g : I64) (r : U8) (gr : U8) (b : U8)
    (c : I64) (sx : I64) : Buf U8 :=
    if Bool.not (I64.lt c glyph_width)
    then buf
    else if Bool.not (I64.lt sx scale)
    then blit_cells buf w h x0 y0 scale g r gr b (I64.add c 1) 0
    else
        let set : Bool := bit_at g c in
        let x1 : I64 := I64.add x0 (I64.add (I64.mul c scale) sx) in
        let buf1 : Buf U8 :=
            if set then put_pixel buf w h x1 y0 r gr b else buf in
        blit_cells buf1 w h x0 y0 scale g r gr b c (I64.add sx 1)

/// Blit one scaled glyph column-group: `scale` rows per set cell, walking the
/// glyph's five rows.
#[terminating]
def blit_rows (buf : Buf U8) (w : I64) (h : I64)
    (x0 : I64) (y0 : I64) (scale : I64) (g : I64) (r : U8) (gr : U8) (b : U8)
    (row : I64) (sy : I64) : Buf U8 :=
    if Bool.not (I64.lt row glyph_height)
    then buf
    else if Bool.not (I64.lt sy scale)
    then blit_rows buf w h x0 y0 scale g r gr b (I64.add row 1) 0
    else
        let row_bits : I64 :=
            match (List.get row (glyph_rows_of g)) { Option.some v => v, Option.none => 0 }
        in
        let y1 : I64 := I64.add y0 (I64.add (I64.mul row scale) sy) in
        let buf1 : Buf U8 := blit_cells buf w h x0 y1 scale row_bits r gr b 0 0 in
        blit_rows buf1 w h x0 y0 scale g r gr b row (I64.add sy 1)

/// The glyph table indexed by character. `glyph_rows` takes the character,
/// so this reconstructs the table for the blitter, which works from a digit.
def glyph_rows_of (g : I64) : List I64 :=
    glyph_rows (String.slice "0123456789:/." g 1)

/// Draw `text` at `(x, y)` in `scale`-sized cells, opaque.
pub def soft_text (buf : Buf U8) (w : I64) (h : I64)
    (x : I64) (y : I64) (scale : I64) (text : String)
    (r : U8) (g : U8) (b : U8) : Buf U8 :=
    text_chars buf w h x y scale text (String.length text) r g b 0

/// The number `n` (>= 0) in decimal, so a host can format an FPS counter
/// without pulling a formatter into a mote that only needs digits.
pub def soft_i64_text (n : I64) : String :=
    let s : String := i64_text_go n "" in
    s

#[terminating]
def i64_text_go (n : I64) (acc : String) : String :=
    let q : I64 := I64.div n 10 in
    let r : I64 := I64.rem n 10 in
    let acc1 : String := String.concat (String.slice "0123456789" r 1) acc in
    if I64.lt q 1 then acc1 else i64_text_go q acc1

#[terminating]
def text_chars (buf : Buf U8) (w : I64) (h : I64)
    (x : I64) (y : I64) (scale : I64) (text : String) (len : I64)
    (r : U8) (g : U8) (b : U8) (i : I64) : Buf U8 :=
    if Bool.not (I64.lt i len)
    then buf
    else
        let ch : String := String.slice text i 1 in
        let cx : I64 := I64.add x (I64.mul (I64.mul i glyph_advance) scale) in
        let buf1 : Buf U8 := draw_one buf w h cx y scale ch r g b in
        text_chars buf1 w h x y scale text len r g b (I64.add i 1)

/// Draw one character by index into the glyph table.
def draw_one (buf : Buf U8) (w : I64) (h : I64)
    (x : I64) (y : I64) (scale : I64) (ch : String)
    (r : U8) (g : U8) (b : U8) : Buf U8 :=
    let g0 : I64 := glyph_index ch in
    if I64.lt g0 0
    then buf
    else blit_rows buf w h x y scale g0 r g b 0 0

/// A character's position in the glyph table, or -1 when it has no glyph.
def glyph_index (ch : String) : I64 :=
    glyph_index_go ch 0

#[terminating]
def glyph_index_go (ch : String) (i : I64) : I64 :=
    if Bool.not (I64.lt i 13)
    then 0 - 1
    else
        let table : String := "0123456789:/." in
        if ch == String.slice table i 1
        then i
        else glyph_index_go ch (I64.add i 1)
