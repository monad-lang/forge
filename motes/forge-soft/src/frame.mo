// forge-soft: the rendered frame and the byte conversions every stage shares.
//
// The pixel buffer is `width * height * 4` bytes of R G B A with straight
// alpha -- exactly `canopy_raster::Image`'s layout, so a shell wraps it with
// `Image.of_parts` and does not convert.

use init::buf {Buf}
use forge_math {f64_clamp, f64_round}

/// One rendered viewport: RGBA8 pixels plus the size they describe.
pub struct SoftFrame {
    width : I64,
    height : I64,
    pixels : Shared (Buf U8)
}

pub instance Copy SoftFrame {
    def copy (f : SoftFrame) : Pair SoftFrame SoftFrame := Pair.pair f f
}

pub def soft_frame_width (f : SoftFrame) : I64 := f.width
pub def soft_frame_height (f : SoftFrame) : I64 := f.height
pub def soft_frame_pixels (f : SoftFrame) : Shared (Buf U8) := f.pixels

/// A linear `[0, 1]` channel as one byte. The mask is load-bearing: `(n : U8)`
/// is the conversion, but it wraps an out-of-range value, so clamp and mask
/// first.
pub def soft_u8 (v : F64) : U8 :=
    let c : F64 := f64_clamp 0.0 1.0 v in
    let n : I64 := I64.and (F64.to_i64 (f64_round (c * 255.0))) 255 in
    (n : U8)
