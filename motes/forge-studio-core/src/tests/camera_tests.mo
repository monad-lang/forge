// Native tests for the viewport camera: the orbit math, its clamps, and a
// screen ray that lands on the sample's left cube.

use std::list {}
use forge_math {Vec3, Vec4, vec3, vec4, mat4_mul_vec4, f64_abs}
use forge_core::ecs {entity_id}
use forge_render {Camera, camera_view_projection}
use forge_studio_core::document {
    StudioDocument, StudioNode, studio_document_world, studio_document_assets,
    studio_node_at, studio_node_entity, studio_node_translation
}
use forge_studio_core::sample {studio_sample_document}
use lib::camera {
    StudioOrbit, studio_orbit, studio_orbit_default, studio_orbit_eye,
    studio_orbit_rotate, studio_orbit_zoom, studio_orbit_pitch, studio_orbit_distance,
    studio_orbit_max_pitch, studio_camera, studio_pick
}

def close (a : F64) (b : F64) : Bool := f64_abs (a - b) < 0.0001

def project (cam : Camera) (w : F64) (h : F64) (p : Vec3) : Pair F64 F64 :=
    let c : Vec4 := mat4_mul_vec4 (camera_view_projection cam) (vec4 p.x p.y p.z 1.0) in
    let nx : F64 := c.x / c.w in
    let ny : F64 := c.y / c.w in
    Pair.pair ((nx * 0.5 + 0.5) * w) ((0.5 - ny * 0.5) * h)

#[test]
def test_the_eye_follows_the_angles : Bool :=
    let o : StudioOrbit := studio_orbit (vec3 0.0 0.0 0.0) 0.0 0.0 5.0 0.9 in
    let e : Vec3 := studio_orbit_eye o in
    close e.x 0.0 && close e.y 0.0 && close e.z 5.0

#[test]
def test_rotate_clamps_pitch : Bool :=
    let o : StudioOrbit := studio_orbit_rotate studio_orbit_default 0.0 10.0 in
    close (studio_orbit_pitch o) studio_orbit_max_pitch

#[test]
def test_zoom_clamps_distance : Bool :=
    let a : StudioOrbit := studio_orbit_zoom studio_orbit_default 0.00001 in
    let b : StudioOrbit := studio_orbit_zoom studio_orbit_default 10000.0 in
    close (studio_orbit_distance a) 1.5 && close (studio_orbit_distance b) 50.0

#[test]
def test_pick_hits_the_left_cube : Bool :=
    match studio_sample_document {
        Result.err _ => false,
        Result.ok d0 =>
            let d : StudioDocument := d0 in
            match studio_node_at d 0 {
                Option.none => false,
                Option.some n0 =>
                    let n : StudioNode := n0 in
                    let cam : Camera := studio_camera studio_orbit_default 200.0 100.0 in
                    match project cam 200.0 100.0 (studio_node_translation n) {
                        Pair.pair sx sy =>
                            let picked : I64 := studio_pick (studio_document_world d)
                                (studio_document_assets d) cam 200.0 100.0 sx sy in
                            picked == U64.to_i64 (entity_id (studio_node_entity n))
                    }
            }
    }

#[test]
def test_pick_outside_the_scene_is_minus_one : Bool :=
    match studio_sample_document {
        Result.err _ => false,
        Result.ok d0 =>
            let d : StudioDocument := d0 in
            let cam : Camera := studio_camera studio_orbit_default 200.0 100.0 in
            let picked : I64 := studio_pick (studio_document_world d)
                (studio_document_assets d) cam 200.0 100.0 0.0 0.0 in
            picked == (0 - 1)
    }
