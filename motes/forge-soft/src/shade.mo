// forge-soft: flat shading for the one sun a `FramePlan` carries.
//
// The web backend's full model (specular, fog, shadows, textures) is not
// needed yet: the glTF importer has no textures, and the viewport's job is to
// show geometry and its orientation. This is the same ambient+diffuse core:
// hemisphere ambient from the light's environment and Lambert against
// `light_toward`, applied to the material tint. Unlit draws show the tint
// unchanged.

use std::derive {derive_copy, derive_clone}
use forge_math {Vec3, v3_add, v3_sub, v3_scale, v3_dot, v3_normalize, f64_max}
use forge_render {
    Light, LightEnv, light_ambient, light_diffuse, light_env, env_sky, env_ground, light_toward,
    DrawCall, draw_call_tint, draw_call_unlit,
    RenderColor, color_r, color_g, color_b, color_a
}
use lib::frame {soft_u8}

/// One flat-shaded colour, already in byte space.
#[derive Copy Clone]
pub struct Rgba8 {
    r : U8,
    g : U8,
    b : U8,
    a : U8
}

pub def rgba_r (c : Rgba8) : U8 := c.r
pub def rgba_g (c : Rgba8) : U8 := c.g
pub def rgba_b (c : Rgba8) : U8 := c.b
pub def rgba_a (c : Rgba8) : U8 := c.a

pub def rgba8 (r : U8) (g : U8) (b : U8) (a : U8) : Rgba8 :=
    { r := r, g := g, b := b, a := a : Rgba8 }

def from_tint (t : RenderColor) : Rgba8 :=
    { r := soft_u8 (color_r t), g := soft_u8 (color_g t),
      b := soft_u8 (color_b t), a := soft_u8 (color_a t) : Rgba8 }

/// The triangle's world-space normal, already normalised.
pub def shade_flat (light : Light) (call : DrawCall) (n : Vec3) : Rgba8 :=
    let tint : RenderColor := draw_call_tint call in
    if draw_call_unlit call
    then from_tint tint
    else
        let nn : Vec3 := v3_normalize n in
        let toward : Vec3 := light_toward light in
        let diff : F64 := f64_max (v3_dot nn toward) 0.0 in
        let env : LightEnv := light_env light in
        let t : F64 := nn.y * 0.5 + 0.5 in
        let amb_col : Vec3 :=
            v3_add (env_ground env) (v3_scale (v3_sub (env_sky env) (env_ground env)) t) in
        let amb : Vec3 := v3_scale amb_col (light_ambient light) in
        let lit : Vec3 := v3_add amb (v3_scale (light_diffuse light) diff) in
        { r := soft_u8 (color_r tint * lit.x),
          g := soft_u8 (color_g tint * lit.y),
          b := soft_u8 (color_b tint * lit.z),
          a := soft_u8 (color_a tint) : Rgba8 }
