// forge-render: the frame PLAN -- the shared core of every drawing backend.
// Phase 9a, see ../../../PLAN.md.
//
// `extract` gives a backend-neutral `List RenderCommand`. Turning that into
// pixels still needs decisions that have nothing to do with any graphics
// API: which clear colour wins, which camera a draw is under, what a mesh or
// material id resolves to, what happens to a draw whose mesh does not exist.
// `frame_plan` makes ALL of those decisions, purely, and hands a backend a
// `FramePlan` it only has to execute.
//
// That is what keeps backends honest with each other. The WebGL backend
// (forge-webgl) walks `plan_draws` and issues one `drawElements` each; the
// soft backend records the commands the plan was built from. Both see the
// same draws in the same order by construction, and this file is tested
// natively -- no browser needed to know what a frame will draw.

use std::derive {}
use std::list {List.filter}
use init::copy {Copy}
use init::clone {Clone}
use forge_math::{Mat4, mat4_identity, mat4_mul, mat4_inverse, mat4_translation, mat4_col_x, mat4_col_y, mat4_col_z, Vec3, v3_zero, vec3, v3_length, Ray, screen_to_ray, mat4_look_at, mat4_perspective, mat4_mul_vec4, Vec4, vec4, f64_abs}
use lib::command {
    RenderCommand, RenderColor, color_clear, Camera, camera_view, camera_projection,
    camera_view_projection, MeshHandle, MaterialHandle
}
use lib::mesh {MeshData}
use lib::material {
    Assets, assets_mesh, assets_material_or_default, Material, ShaderKind, TextureHandle,
    material_uv_scale, material_uv_tiled
}
use lib::light {Light, light_default, light_shadows, light_view_projection}

/// One resolved draw: a mesh that EXISTS, the shader and tint to use, the
/// texture (or `texture_none`), the model matrix, and whether the light
/// applies (`unlit` draws are not lit and cast no shadow). All-`Copy`.
#[derive Copy Clone Debug]
pub struct DrawCall {
    mesh : I64,
    shader : ShaderKind,
    tint : RenderColor,
    texture : TextureHandle,
    model : Mat4,
    unlit : Bool,
    specular : F64,
    shininess : F64,
    uv_scale : Vec3,
    uv_tiled : Bool
}

pub def draw_call_mesh (d : DrawCall) : I64 := d.mesh

pub def draw_call_shader (d : DrawCall) : ShaderKind := d.shader

pub def draw_call_tint (d : DrawCall) : RenderColor := d.tint

pub def draw_call_texture (d : DrawCall) : TextureHandle := d.texture

pub def draw_call_model (d : DrawCall) : Mat4 := d.model

pub def draw_call_unlit (d : DrawCall) : Bool := d.unlit

pub def draw_call_specular (d : DrawCall) : F64 := d.specular

pub def draw_call_shininess (d : DrawCall) : F64 := d.shininess

pub def draw_call_uv_scale (d : DrawCall) : Vec3 := d.uv_scale

pub def draw_call_uv_tiled (d : DrawCall) : Bool := d.uv_tiled

/// A whole frame, resolved. `Copy` is the hand-written identity (the draw
/// list is an immutable list).
///
/// - `clears`  : whether a `clear` command was seen (and `clear` its colour).
/// - `view`/`projection` : from the LAST `set_camera` before the draws.
/// - `draws`   : in command order.
/// - `skipped` : draws dropped because their mesh id is not in `Assets`.
/// - `presents`: whether the frame ends in a `present`.
/// - `light`   : from the last `set_light`, else `light_default`.
pub struct FramePlan {
    clears : Bool,
    clear : RenderColor,
    view : Mat4,
    projection : Mat4,
    draws : List DrawCall,
    skipped : I64,
    presents : Bool,
    light : Light
}

pub instance Copy FramePlan {
    def copy (p : FramePlan) : Pair FramePlan FramePlan := Pair.pair p p
}

pub def plan_empty : FramePlan :=
    { clears := false,
      clear := color_clear,
      view := mat4_identity,
      projection := mat4_identity,
      draws := [],
      skipped := 0,
      presents := false,
      light := light_default
      : FramePlan }

pub def plan_clears (p : FramePlan) : Bool := p.clears

pub def plan_clear_color (p : FramePlan) : RenderColor := p.clear

pub def plan_view (p : FramePlan) : Mat4 := p.view

pub def plan_projection (p : FramePlan) : Mat4 := p.projection

pub def plan_view_projection (p : FramePlan) : Mat4 := mat4_mul p.projection p.view

pub def plan_draws (p : FramePlan) : List DrawCall := p.draws

pub def plan_draw_count (p : FramePlan) : I64 := List.length p.draws

pub def plan_skipped (p : FramePlan) : I64 := p.skipped

pub def plan_presents (p : FramePlan) : Bool := p.presents

pub def plan_light (p : FramePlan) : Light := p.light

/// Does this frame want a shadow pass?
pub def plan_shadows (p : FramePlan) : Bool := light_shadows p.light

/// The camera's position in world space (the view's inverse translation):
/// the specular highlight and the fog are measured from it.
pub def plan_eye (p : FramePlan) : Vec3 :=
    match mat4_inverse p.view {
        Option.some inv => mat4_translation inv,
        Option.none => v3_zero
    }

/// Clip space -> world: what a backdrop pass turns a screen pixel into a
/// view ray with (identity when the camera cannot be inverted).
pub def plan_inverse_view_projection (p : FramePlan) : Mat4 :=
    match mat4_inverse (mat4_mul p.projection p.view) {
        Option.some inv => inv,
        Option.none => mat4_identity
    }

/// World -> shadow-map clip space for this frame's light.
pub def plan_light_view_projection (p : FramePlan) : Mat4 := light_view_projection p.light

/// The draws that cast shadows: every lit draw, in plan order. A backend
/// draws exactly these into the shadow map.
pub def plan_casters (p : FramePlan) : List DrawCall :=
    List.filter (fn (d : DrawCall) => Bool.not d.unlit) p.draws

/// A model matrix's per-axis scale (its column lengths).
pub def model_scale (m : Mat4) : Vec3 :=
    let x : Vec4 := mat4_col_x m in
    let y : Vec4 := mat4_col_y m in
    let z : Vec4 := mat4_col_z m in
    vec3 (v3_length (vec3 x.x x.y x.z)) (v3_length (vec3 y.x y.y y.z)) (v3_length (vec3 z.x z.y z.z))

/// Component-wise product, for the draw's tiling.
def v3_mulc (a : Vec3) (b : Vec3) : Vec3 :=
    vec3 (a.x * b.x) (a.y * b.y) (a.z * b.z)

/// Resolve one draw against the tables: `none` when the mesh is unknown, the
/// default material when the material is.
pub def resolve_draw (assets : Assets) (mesh : MeshHandle) (material : MaterialHandle) (model : Mat4)
    : Option DrawCall :=
    match assets_mesh assets mesh.id {
        Option.none => Option.none,
        Option.some _ =>
            let m : Material := assets_material_or_default assets material.id in
            Option.some
                { mesh := mesh.id, shader := m.shader, tint := m.tint, texture := m.texture,
                  model := model, unlit := m.unlit, specular := m.specular, shininess := m.shininess,
                  uv_scale := v3_mulc (model_scale model) (material_uv_scale m),
                  uv_tiled := material_uv_tiled m
                  : DrawCall }
    }

def plan_with_draw (p : FramePlan) (d : Option DrawCall) : FramePlan :=
    match d {
        Option.some call => { p with draws := List.cons call p.draws },
        Option.none => { p with skipped := I64.add p.skipped 1 }
    }

/// Fold one command into the plan. Draws accumulate REVERSED (a cons per
/// draw) and `frame_plan` flips them once at the end.
def plan_step (assets : Assets) (p : FramePlan) (cmd : RenderCommand) : FramePlan :=
    match cmd {
        RenderCommand.clear_cmd c => { p with clears := true, clear := c },
        RenderCommand.set_camera_cmd cam =>
            let c : Camera := cam in
            { p with view := camera_view c, projection := camera_projection c },
        RenderCommand.draw_mesh_cmd mesh material model =>
            plan_with_draw p (resolve_draw assets mesh material model),
        RenderCommand.set_light_cmd l => { p with light := l },
        RenderCommand.present_cmd => { p with presents := true }
    }

#[terminating cmds]
def plan_go (assets : Assets) (p : FramePlan) (cmds : List RenderCommand) : FramePlan :=
    match cmds {
        List.empty => p,
        List.cons c rest => plan_go assets (plan_step assets p c) rest
    }

/// Resolve a frame's commands against `assets`.
pub def frame_plan (assets : Assets) (cmds : List RenderCommand) : FramePlan :=
    let folded : FramePlan := plan_go assets plan_empty cmds in
    { folded with draws := List.reverse folded.draws }

// ── Picking support ─────────────────────────────────────────────────

/// The world-space ray under pixel `(x, y)` of a `width` x `height` surface
/// (top-left origin), or `none` when the camera's view-projection cannot be
/// inverted.
pub def camera_screen_ray (camera : Camera) (width : F64) (height : F64) (x : F64) (y : F64)
    : Option Ray :=
    match mat4_inverse (camera_view_projection camera) {
        Option.none => Option.none,
        Option.some inv => Option.some (screen_to_ray inv width height x y)
    }

/// The inverse view-projection undoes the camera: a world point through
/// projection * view and back lands where it started.
#[test]
def test_inverse_view_projection_round_trips : Bool :=
    let view : Mat4 := mat4_look_at (vec3 3.0 4.0 5.0) (vec3 0.0 0.0 0.0) (vec3 0.0 1.0 0.0) in
    let p : FramePlan := { plan_empty with view := view, projection := mat4_perspective 0.9 1.5 0.1 200.0 } in
    let clip : Vec4 := mat4_mul_vec4 (plan_view_projection p) (vec4 1.0 2.0 (0.0 - 3.0) 1.0) in
    let back : Vec4 := mat4_mul_vec4 (plan_inverse_view_projection p) clip in
    f64_abs (back.x / back.w - 1.0) < 0.0001 && f64_abs (back.y / back.w - 2.0) < 0.0001 && f64_abs (back.z / back.w + 3.0) < 0.0001
