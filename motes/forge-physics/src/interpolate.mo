// forge-physics: previous-pose render interpolation.
//
// The fixed step updates a body's `NodeTransform`; a host rendering at an
// arbitrary frame rate blends the pose it had at the start of the last fixed
// step with the current one by `accumulator / fixed_delta`. Simulation never
// reads the interpolated result, so this pass cannot feed back into the
// solver.

use forge_core::ecs {World, Entity, insert_component}
use forge_core::query {query_entities}
use forge_math {v3_lerp, Quat, quat, quat_slerp}
use forge_scene {NodeTransform, transform_name, entity_transform}
use lib::body {body_name, prev_pose_name, entity_prev_transform}

/// Lerp translation and (shortest-path) slerp rotation; keep the current
/// scale.
pub def lerp_transform (prev : NodeTransform) (current : NodeTransform) (alpha : F64) : NodeTransform :=
    let d : F64 := prev.rotation.x * current.rotation.x + prev.rotation.y * current.rotation.y
        + prev.rotation.z * current.rotation.z + prev.rotation.w * current.rotation.w in
    let target : Quat :=
        if d < 0.0
        then quat (0.0 - current.rotation.x) (0.0 - current.rotation.y)
                  (0.0 - current.rotation.z) (0.0 - current.rotation.w)
        else current.rotation in
    { translation := v3_lerp prev.translation current.translation alpha,
      rotation := quat_slerp prev.rotation target alpha,
      scale := current.scale
      : NodeTransform }

/// The pose to draw for `e` at `alpha` (0 = previous fixed step, 1 = now).
/// `Option.none` when the entity has no previous pose (newly spawned).
pub def interpolated_transform (world : World) (e : Entity) (alpha : F64) : Option NodeTransform :=
    match entity_prev_transform world e {
        Option.none => Option.none,
        Option.some prev0 =>
            match entity_transform world e {
                Option.none => Option.none,
                Option.some cur0 =>
                    let prev : NodeTransform := prev0 in
                    let cur : NodeTransform := cur0 in
                    Option.some (lerp_transform prev cur alpha)
            }
    }

#[terminating es]
def interpolate_go (world : World) (es : List Entity) (alpha : F64) : World :=
    match es {
        List.empty => world,
        List.cons e rest =>
            match interpolated_transform world e alpha {
                Option.some t0 =>
                    let t : NodeTransform := t0 in
                    interpolate_go (insert_component world e transform_name (Any.any t)) rest alpha,
                Option.none => interpolate_go world rest alpha
            }
    }

/// Rewrite every body's `NodeTransform` to its interpolated pose. Call before
/// rendering, never during the fixed step.
pub def interpolate_transforms (world : World) (alpha : F64) : World :=
    interpolate_go world (query_entities world [body_name, prev_pose_name, transform_name] []) alpha
