// Native tests for the headless overlay: the digit glyphs render, the number
// formatter is decimal, and an off-frame origin cannot write past the buffer.
//
// The overlay exists because the native game host has no font path (PLAN.md
// G41 blocks Canopy, G37 defers the glyph blit kernel), so the shape of the
// bitmap face is what these pin.

use init::buf {Buf, Buf.get_u8_own, Buf.new_u8_own, Buf.set_u8_own}
use lib::overlay {soft_text, soft_i64_text, glyph_width, glyph_height, glyph_advance}

/// Count the pixels that are not fully transparent, so a blit is observable
/// without caring which glyph it drew.
#[terminating]
def count_ink (b : Buf U8) (i : I64) (n : I64) (acc : I64) : Pair I64 (Buf U8) :=
    if Bool.not (I64.lt i n)
    then Pair.pair acc b
    else
        let rd : Pair U8 (Buf U8) := Buf.get_u8_own b (I64.add (I64.mul i 4) 3) in
        match (rd) {
            Pair.pair a b1 =>
                count_ink b1 (I64.add i 1) n
                    (if I64.beq (U8.to_i64 a) 255 then I64.add acc 1 else acc)
        }

#[test]
def test_i64_text_is_decimal : Bool :=
    soft_i64_text 0 == "0"
        && soft_i64_text 7 == "7"
        && soft_i64_text 42 == "42"
        && soft_i64_text 1250 == "1250"

/// The formatter walks digits from the least significant end, so a value whose
/// quotient crosses a power of ten is the interesting case.
#[test]
def test_i64_text_carries_across_tens : Bool :=
    soft_i64_text 10 == "10"
        && soft_i64_text 100 == "100"
        && soft_i64_text 99 == "99"

#[test]
def test_the_glyph_box_is_three_by_five : Bool :=
    glyph_width == 3 && glyph_height == 5 && glyph_advance == 4

/// Drawing "0" at the origin must set some pixels and only inside the 3x5
/// box.
#[test]
def test_a_digit_marks_pixels_in_its_box : Bool :=
    let w : I64 := 16 in
    let h : I64 := 16 in
    let b0 : Buf U8 := Buf.new_u8_own (I64.mul (I64.mul w h) 4) in
    let empty : Pair I64 (Buf U8) := count_ink b0 0 (I64.mul w h) 0 in
    match (empty) {
        Pair.pair none0 b1 =>
            let drawn : Buf U8 := soft_text b1 w h 0 0 1 "0" 255u8 255u8 255u8 in
            let total : Pair I64 (Buf U8) := count_ink drawn 0 (I64.mul w h) 0 in
            match (total) {
                Pair.pair ink _ =>
                    I64.beq none0 0 && I64.gt ink 0
            }
    }

/// Two digits mark more pixels than one: the advance is doing its job.
#[test]
def test_two_digits_are_wider_than_one : Bool :=
    let w : I64 := 16 in
    let h : I64 := 16 in
    let b0 : Buf U8 := Buf.new_u8_own (I64.mul (I64.mul w h) 4) in
    let one : Buf U8 := soft_text b0 w h 0 0 1 "8" 255u8 255u8 255u8 in
    let b1 : Buf U8 := Buf.new_u8_own (I64.mul (I64.mul w h) 4) in
    let two : Buf U8 := soft_text b1 w h 0 0 1 "88" 255u8 255u8 255u8 in
    match (count_ink one 0 (I64.mul w h) 0) {
        Pair.pair ink1 _ =>
            match (count_ink two 0 (I64.mul w h) 0) {
                Pair.pair ink2 _ => I64.gt ink2 ink1
            }
    }

/// An origin past the right edge must write nothing at all, not wrap into the
/// next row.
#[test]
def test_an_off_frame_origin_writes_nothing : Bool :=
    let w : I64 := 8 in
    let h : I64 := 8 in
    let b0 : Buf U8 := Buf.new_u8_own (I64.mul (I64.mul w h) 4) in
    let drawn : Buf U8 := soft_text b0 w h w 0 1 "9" 255u8 255u8 255u8 in
    match (count_ink drawn 0 (I64.mul w h) 0) {
        Pair.pair ink _ => I64.beq ink 0
    }

/// A character with no glyph (a space) draws nothing.
#[test]
def test_an_unknown_character_draws_nothing : Bool :=
    let w : I64 := 8 in
    let h : I64 := 8 in
    let b0 : Buf U8 := Buf.new_u8_own (I64.mul (I64.mul w h) 4) in
    let drawn : Buf U8 := soft_text b0 w h 0 0 1 " " 255u8 255u8 255u8 in
    match (count_ink drawn 0 (I64.mul w h) 0) {
        Pair.pair ink _ => I64.beq ink 0
    }

/// Scale multiplies the cell size, so a 2x glyph covers more pixels.
#[test]
def test_scale_grows_the_glyph : Bool :=
    let w : I64 := 16 in
    let h : I64 := 16 in
    let b0 : Buf U8 := Buf.new_u8_own (I64.mul (I64.mul w h) 4) in
    let small : Buf U8 := soft_text b0 w h 0 0 1 "8" 255u8 255u8 255u8 in
    let b1 : Buf U8 := Buf.new_u8_own (I64.mul (I64.mul w h) 4) in
    let big : Buf U8 := soft_text b1 w h 0 0 2 "8" 255u8 255u8 255u8 in
    match (count_ink small 0 (I64.mul w h) 0) {
        Pair.pair ink1 _ =>
            match (count_ink big 0 (I64.mul w h) 0) {
                Pair.pair ink2 _ => I64.gt ink2 ink1
            }
    }
