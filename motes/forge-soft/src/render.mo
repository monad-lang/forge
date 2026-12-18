// forge-soft: execute a `FramePlan` into an RGBA8 image.
//
// The draws are `forge_render`'s resolved ones (mesh, material, model matrix);
// this file makes no higher-level decisions. For each draw it packs the
// vertices into flat `Buf F64`s, runs the per-block vertex kernel, and turns
// every triangle into screen space through `lib::clip` and `lib::raster`.
//
// The pixel path is ordinary Monad, not a kernel: a `Buf`'s memref shape comes
// from call-site literals, so a runtime-sized canvas cannot be one, and the
// subset has no U8<->I64 casts (PLAN.md G37). The vertex transform is the part
// that fits the kernel ABI, so it is the first `#[kernel]`.

use std::list {}
use init::buf {
    Buf, Buf.new_f64, Buf.new_u8, Buf.get_f64, Buf.set_f64, Buf.set_u8, Buf.copy_into,
    Buf.set_f64_own, Buf.set_u8_own
}
use forge_math {
    Mat4, Vec3, Vec4, vec3, vec4, v3_sub, v3_cross, v3_dot, v3_normalize,
    mat4_mul, mat4_transform_dir, mat4_to_list
}
use forge_render {
    Assets, assets_mesh,
    FramePlan, plan_view_projection, plan_clear_color, plan_draws, plan_light,
    DrawCall, draw_call_mesh, draw_call_model,
    RenderColor, color_r, color_g, color_b, color_a,
    MeshData, mesh_vertices, mesh_indices, mesh_vertex_count,
    Light
}
use lib::frame {SoftFrame, soft_u8}
use lib::kernel {soft_transform_block}
use lib::clip {
    SoftClipPoly, clip_poly_count, clip_poly_at, clip_near,
    ScreenVert, ScreenTri, screen_tri, project
}
use lib::raster {soft_raster_tri}
use lib::shade {Rgba8, shade_flat}

// ── Buffer fills ────────────────────────────────────────────────────

/// First row of the colour clear: `w` pixels of `r g b a`.
#[terminating]
def soft_fill_u8_row (row : Shared (Buf U8)) (i : I64) (w : I64)
    (r : U8) (g : U8) (b : U8) (a : U8) : IO Unit :=
    if I64.gt i (w - 1)
    then IO.pure unit
    else do {
        let at : I64 := i * 4;
        let _ <- Shared.read row (fn buf => do {
            let buf1 : Buf U8 := Buf.set_u8_own buf at r;
            let buf2 : Buf U8 := Buf.set_u8_own buf1 (at + 1) g;
            let buf3 : Buf U8 := Buf.set_u8_own buf2 (at + 2) b;
            let _buf4 : Buf U8 := Buf.set_u8_own buf3 (at + 3) a;
            IO.pure unit
        });
        soft_fill_u8_row row (i + 1) w r g b a
    }

/// First row of the depth clear (`2.0` is behind every projected fragment).
#[terminating]
def soft_fill_f64_row (row : Shared (Buf F64)) (i : I64) (w : I64) : IO Unit :=
    if I64.gt i (w - 1)
    then IO.pure unit
    else do {
        let _ <- Shared.read row (fn buf => Buf.set_f64 buf i 2.0);
        soft_fill_f64_row row (i + 1) w
    }

/// Copy the prepared colour row into every row. One native `memmove` per row
/// instead of four byte stores per pixel -- the clear was a measurable share of
/// a first frame.
#[terminating]
def soft_copy_u8_rows (cs : Shared (Buf U8)) (row : Shared (Buf U8))
    (i : I64) (h : I64) (stride : I64) : IO Unit :=
    if I64.gt i (h - 1)
    then IO.pure unit
    else do {
        let _ <- Shared.read cs (fn dst => Shared.read row (fn src =>
            Buf.copy_into dst (i * stride) src));
        soft_copy_u8_rows cs row (i + 1) h stride
    }

#[terminating]
def soft_copy_f64_rows (ds : Shared (Buf F64)) (row : Shared (Buf F64))
    (i : I64) (h : I64) (w : I64) : IO Unit :=
    if I64.gt i (h - 1)
    then IO.pure unit
    else do {
        let _ <- Shared.read ds (fn dst => Shared.read row (fn src =>
            Buf.copy_into dst (i * w) src));
        soft_copy_f64_rows ds row (i + 1) h w
    }

/// Clear the whole colour + depth target from one prepared row.
def soft_clear_frame (cs : Shared (Buf U8)) (ds : Shared (Buf F64))
    (w : I64) (h : I64) (r : U8) (g : U8) (b : U8) (a : U8) : IO Unit := do {
    let rc0 <- Buf.new_u8 (w * 4);
    let rd0 <- Buf.new_f64 w;
    let rc : Shared (Buf U8) := Shared.of rc0;
    let rd : Shared (Buf F64) := Shared.of rd0;
    let _1 <- soft_fill_u8_row rc 0 w r g b a;
    let _2 <- soft_fill_f64_row rd 0 w;
    let _3 <- soft_copy_u8_rows cs rc 0 h (w * 4);
    soft_copy_f64_rows ds rd 0 h w
}

#[terminating]
def soft_zero_f64 (s : Shared (Buf F64)) (i : I64) (n : I64) : IO Unit :=
    if I64.gt i (n - 1)
    then IO.pure unit
    else do {
        let _ <- Shared.read s (fn buf => Buf.set_f64 buf i 0.0);
        soft_zero_f64 s (i + 1) n
    }

#[terminating]
def soft_pack_list_f64 (xs : List F64) (i : I64) (s : Shared (Buf F64)) : IO Unit :=
    match xs {
        List.empty => IO.pure unit,
        List.cons v rest => do {
            let _ <- Shared.read s (fn buf => Buf.set_f64 buf i v);
            soft_pack_list_f64 rest (i + 1) s
        }
    }

/// Pack `MeshData`'s interleaved `x y z u v nx ny nz` vertices as `x y z 1`.
/// The buffer was zeroed first, so a short final block is padding, not stale
/// memory.
#[terminating]
def soft_pack_vertices (xs : List F64) (i : I64) (s : Shared (Buf F64)) : IO Unit :=
    match xs {
        List.empty => IO.pure unit,
        List.cons x0 rest0 => match rest0 {
            List.empty => IO.pure unit,
            List.cons x1 rest1 => match rest1 {
                List.empty => IO.pure unit,
                List.cons x2 rest2 => match rest2 {
                    List.empty => IO.pure unit,
                    List.cons _u rest3 => match rest3 {
                        List.empty => IO.pure unit,
                        List.cons _v rest4 => match rest4 {
                            List.empty => IO.pure unit,
                            List.cons _nx rest5 => match rest5 {
                                List.empty => IO.pure unit,
                                List.cons _ny rest6 => match rest6 {
                                    List.empty => IO.pure unit,
                                    List.cons _nz rest7 => do {
                                        let at : I64 := i * 4;
                                        let _ <- Shared.read s (fn buf => do {
                                            let buf1 : Buf F64 := Buf.set_f64_own buf at x0;
                                            let buf2 : Buf F64 := Buf.set_f64_own buf1 (at + 1) x1;
                                            let buf3 : Buf F64 := Buf.set_f64_own buf2 (at + 2) x2;
                                            let _buf4 : Buf F64 := Buf.set_f64_own buf3 (at + 3) 1.0;
                                            IO.pure unit
                                        });
                                        soft_pack_vertices rest7 (i + 1) s
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }

// ── Kernel call ─────────────────────────────────────────────────────

/// One kernel call per 64-vertex block. `base` is a float offset; the dims
/// are the literals the call site must supply.
#[terminating]
def soft_run_blocks (b : I64) (n : I64) (src : Shared (Buf F64))
    (dst : Shared (Buf F64)) (mat : Shared (Buf F64)) : IO Unit :=
    if I64.gt b (n - 1)
    then IO.pure unit
    else do {
        let _ <- Shared.read src (fn sb => Shared.read dst (fn db => Shared.read mat (fn mb =>
            soft_transform_block (b * 256) sb db mb 256 256 16)));
        soft_run_blocks (b + 1) n src dst mat
    }

// ── Triangles ───────────────────────────────────────────────────────

def soft_clip_at (dst : Shared (Buf F64)) (i : I64) : Vec4 :=
    Shared.read dst (fn buf => vec4 (Buf.get_f64 buf (i * 4)) (Buf.get_f64 buf (i * 4 + 1))
         (Buf.get_f64 buf (i * 4 + 2)) (Buf.get_f64 buf (i * 4 + 3)))

def soft_src_pos (src : Shared (Buf F64)) (i : I64) : Vec3 :=
    Shared.read src (fn buf => vec3 (Buf.get_f64 buf (i * 4)) (Buf.get_f64 buf (i * 4 + 1))
         (Buf.get_f64 buf (i * 4 + 2)))

/// The world-space geometric normal. The model's upper 3x3 is enough for the
/// flat shading the viewport does; a degenerate triangle falls back to up.
def soft_face_normal (src : Shared (Buf F64)) (i0 : I64) (i1 : I64) (i2 : I64)
    (model : Mat4) : Vec3 :=
    let p0 : Vec3 := soft_src_pos src i0 in
    let p1 : Vec3 := soft_src_pos src i1 in
    let p2 : Vec3 := soft_src_pos src i2 in
    let n : Vec3 := v3_cross (v3_sub p1 p0) (v3_sub p2 p0) in
    if v3_dot n n < 0.000001
    then vec3 0.0 1.0 0.0
    else v3_normalize (mat4_transform_dir model n)

def soft_emit_tri (cs : Shared (Buf U8)) (ds : Shared (Buf F64)) (w : I64) (h : I64)
    (a : ScreenVert) (b : ScreenVert) (c : ScreenVert) (rgba : Rgba8) : IO Unit :=
    soft_raster_tri cs ds w h (screen_tri a b c) rgba

/// Fan-triangulate the 3- or 4-gon the near clip produced.
def soft_emit_poly (poly : SoftClipPoly) (cs : Shared (Buf U8)) (ds : Shared (Buf F64))
    (w : I64) (h : I64) (rgba : Rgba8) : IO Unit :=
    match clip_poly_at poly 0 {
        Option.none => IO.pure unit,
        Option.some v0 => match clip_poly_at poly 1 {
            Option.none => IO.pure unit,
            Option.some v1 => match clip_poly_at poly 2 {
                Option.none => IO.pure unit,
                Option.some v2 => do {
                    let a : ScreenVert := project v0 w h;
                    let b : ScreenVert := project v1 w h;
                    let c : ScreenVert := project v2 w h;
                    let _1 <- soft_emit_tri cs ds w h a b c rgba;
                    if I64.beq (clip_poly_count poly) 4
                    then match clip_poly_at poly 3 {
                        Option.none => IO.pure unit,
                        Option.some v3 => do {
                            let d : ScreenVert := project v3 w h;
                            soft_emit_tri cs ds w h a c d rgba
                        }
                    }
                    else IO.pure unit
                }
            }
        }
    }

#[terminating]
def soft_tris_go (ixs : List I64) (dst : Shared (Buf F64)) (src : Shared (Buf F64))
    (model : Mat4) (light : Light) (call : DrawCall)
    (cs : Shared (Buf U8)) (ds : Shared (Buf F64)) (w : I64) (h : I64) : IO Unit :=
    match ixs {
        List.empty => IO.pure unit,
        List.cons i0 rest0 => match rest0 {
            List.empty => IO.pure unit,
            List.cons i1 rest1 => match rest1 {
                List.empty => IO.pure unit,
                List.cons i2 rest2 => do {
                    let v0 : Vec4 := soft_clip_at dst i0;
                    let v1 : Vec4 := soft_clip_at dst i1;
                    let v2 : Vec4 := soft_clip_at dst i2;
                    let n : Vec3 := soft_face_normal src i0 i1 i2 model;
                    let rgba : Rgba8 := shade_flat light call n;
                    let poly : SoftClipPoly := clip_near v0 v1 v2;
                    let _ <- soft_emit_poly poly cs ds w h rgba;
                    soft_tris_go rest2 dst src model light call cs ds w h
                }
            }
        }
    }

// ── Draws and the plan ──────────────────────────────────────────────

def soft_render_draw (d : DrawCall) (mesh : MeshData) (plan : FramePlan)
    (cs : Shared (Buf U8)) (ds : Shared (Buf F64)) (w : I64) (h : I64) : IO Unit := do {
    let mvp : Mat4 := mat4_mul (plan_view_projection plan) (draw_call_model d);
    let vcount : I64 := mesh_vertex_count mesh;
    let blocks : I64 := I64.div (I64.add vcount 63) 64;
    if I64.beq blocks 0
    then IO.pure unit
    else do {
        let floats : I64 := blocks * 256;
        let src0 <- Buf.new_f64 floats;
        let dst0 <- Buf.new_f64 floats;
        let mat0 <- Buf.new_f64 16;
        let src : Shared (Buf F64) := Shared.of src0;
        let dst : Shared (Buf F64) := Shared.of dst0;
        let mat : Shared (Buf F64) := Shared.of mat0;
        let _z <- soft_zero_f64 src 0 floats;
        let _p <- soft_pack_vertices (mesh_vertices mesh) 0 src;
        let _m <- soft_pack_list_f64 (mat4_to_list mvp) 0 mat;
        let _k <- soft_run_blocks 0 blocks src dst mat;
        soft_tris_go (mesh_indices mesh) dst src (draw_call_model d) (plan_light plan) d cs ds w h
    }
}

#[terminating]
def soft_draws_go (dsList : List DrawCall) (assets : Assets) (plan : FramePlan)
    (cs : Shared (Buf U8)) (ds : Shared (Buf F64)) (w : I64) (h : I64) : IO Unit :=
    match dsList {
        List.empty => IO.pure unit,
        List.cons d rest => do {
            match assets_mesh assets (draw_call_mesh d) {
                Option.none => soft_draws_go rest assets plan cs ds w h,
                Option.some mesh => do {
                    let _ <- soft_render_draw d mesh plan cs ds w h;
                    soft_draws_go rest assets plan cs ds w h
                }
            }
        }
    }

/// Execute `plan` against `assets` into a `width` x `height` RGBA8 image.
pub def soft_render_plan (assets : Assets) (plan : FramePlan) (width : I64) (height : I64)
    : IO SoftFrame := do {
    let w : I64 := if I64.lt width 1 then 1 else width;
    let h : I64 := if I64.lt height 1 then 1 else height;
    let n : I64 := w * h;
    let color0 <- Buf.new_u8 (n * 4);
    let depth0 <- Buf.new_f64 n;
    let cs : Shared (Buf U8) := Shared.of color0;
    let ds : Shared (Buf F64) := Shared.of depth0;
    let c : RenderColor := plan_clear_color plan;
    let _1 <- soft_clear_frame cs ds w h
        (soft_u8 (color_r c)) (soft_u8 (color_g c)) (soft_u8 (color_b c)) (soft_u8 (color_a c));
    let _3 <- soft_draws_go (plan_draws plan) assets plan cs ds w h;
    IO.pure { width := w, height := h, pixels := cs : SoftFrame }
}
