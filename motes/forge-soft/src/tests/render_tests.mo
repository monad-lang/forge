// Native tests for the whole executor: the sample-like frame (clear, camera,
// one unlit quad) and a depth-ordered pair. No SDL and no Canopy.

use std::list {}
use init::buf {Buf, Buf.get_u8_own}
use forge_math {vec3, mat4_identity, mat4_look_at, mat4_perspective, mat4_translate}
use forge_render {
    Assets, Camera, MeshHandle, MaterialHandle, RenderCommand, camera_new,
    color, clear, set_camera, draw_mesh, present_cmd_unit,
    MeshAdded, MaterialAdded, assets_empty, assets_add_mesh, assets_add_material,
    material_unlit, mesh_quad, frame_plan
}
use lib::frame {SoftFrame, soft_frame_width, soft_frame_pixels}
use lib::render {soft_render_plan}

def cam : Camera :=
    camera_new (mat4_look_at (vec3 0.0 0.0 3.0) (vec3 0.0 0.0 0.0) (vec3 0.0 1.0 0.0))
               (mat4_perspective 1.0 1.0 0.1 100.0)
               (vec3 0.0 0.0 3.0)

def scene : Pair Assets (Pair MeshHandle (Pair MaterialHandle MaterialHandle)) :=
    let m : MeshAdded := assets_add_mesh assets_empty (mesh_quad 2.0 2.0) in
    let green : MaterialAdded :=
        assets_add_material m.assets (material_unlit (color 0.0 1.0 0.0 1.0)) in
    let red : MaterialAdded :=
        assets_add_material green.assets (material_unlit (color 1.0 0.0 0.0 1.0)) in
    Pair.pair red.assets (Pair.pair m.handle (Pair.pair green.handle red.handle))

def channel (cs : Shared (Buf U8)) (x : I64) (y : I64) (k : I64) : I64 :=
    Shared.read cs (fn buf => match (Buf.get_u8_own buf ((y * 16 + x) * 4 + k)) {
        Pair.pair v _ => U8.to_i64 v
    })

def is_pixel (cs : Shared (Buf U8)) (x : I64) (y : I64) (r : I64) (g : I64) (b : I64) : Bool :=
    I64.beq (channel cs x y 0) r
        && I64.beq (channel cs x y 1) g
        && I64.beq (channel cs x y 2) b

#[test]
def test_the_quad_covers_the_centre_and_not_the_corner : IO Bool := do {
    match scene {
        Pair.pair assets0 ids => match ids {
            Pair.pair meshH0 mats => match mats {
                Pair.pair greenH0 _redH0 => do {
                    let assets : Assets := assets0;
                    let meshH : MeshHandle := meshH0;
                    let greenH : MaterialHandle := greenH0;
                    let cmds : List RenderCommand := [
                        clear (color 0.0 0.0 0.0 1.0),
                        set_camera cam,
                        draw_mesh meshH greenH mat4_identity,
                        present_cmd_unit
                    ];
                    let plan := frame_plan assets cmds;
                    let f <- soft_render_plan assets plan 16 16;
                    let cs : Shared (Buf U8) := soft_frame_pixels f;
                    IO.pure (I64.beq (soft_frame_width f) 16
                        && is_pixel cs 8 8 0 255 0
                        && is_pixel cs 0 0 0 0 0)
                }
            }
        }
    }
}

#[test]
def test_the_nearer_quad_occludes_the_farther : IO Bool := do {
    match scene {
        Pair.pair assets0 ids => match ids {
            Pair.pair meshH0 mats => match mats {
                Pair.pair greenH0 redH0 => do {
                    let assets : Assets := assets0;
                    let meshH : MeshHandle := meshH0;
                    let greenH : MaterialHandle := greenH0;
                    let redH : MaterialHandle := redH0;
                    let cmds : List RenderCommand := [
                        clear (color 0.0 0.0 0.0 1.0),
                        set_camera cam,
                        draw_mesh meshH redH (mat4_translate (vec3 0.0 0.0 (0.0 - 1.0))),
                        draw_mesh meshH greenH mat4_identity,
                        present_cmd_unit
                    ];
                    let plan := frame_plan assets cmds;
                    let f <- soft_render_plan assets plan 16 16;
                    let cs : Shared (Buf U8) := soft_frame_pixels f;
                    IO.pure (is_pixel cs 8 8 0 255 0)
                }
            }
        }
    }
}
