// forge-soft's index: one `pub use` per module, so `monad check` verifies
// every public name the mote offers.

pub use lib::frame {
    SoftFrame, soft_frame_width, soft_frame_height, soft_frame_pixels, soft_u8
}
pub use lib::kernel {soft_transform_block}
pub use lib::clip {
    SoftClipPoly, clip_poly_count, clip_poly_at, clip_near,
    ScreenVert, ScreenTri, screen_vert, screen_tri, project
}
pub use lib::shade {Rgba8, rgba8, rgba_r, rgba_g, rgba_b, rgba_a, shade_flat}
pub use lib::raster {soft_raster_tri}
pub use lib::overlay {
    soft_text, soft_i64_text, glyph_width, glyph_height, glyph_advance
}
pub use lib::render {soft_render_plan}
