// forge-physics: generic rigid-body physics. Phase 12, see ../../../PLAN.md.
//
// `body` (RigidBody, mass properties, per-step state), `commands` (the
// `"forge.physics.commands"` buffer), `contact` (manifolds from
// forge-collide), `solver` (sequential impulses, friction, restitution and
// NGS position correction), `step` (the fixed-step pipeline) and `interpolate`
// (previous-pose render interpolation).
//
// Everything is native and pure: a system body is a `World -> World`
// function, so the whole step runs inside `monad test` with no IO.

pub use lib::body {
    BodyKind, body_kind_is_dynamic, body_kind_is_kinematic, body_kind_is_static,
    RigidBody, body_new, body_static, body_kinematic, body_dynamic,
    body_kind, body_inv_mass, body_inv_inertia, body_linear_velocity, body_angular_velocity,
    body_restitution, body_friction, body_linear_damping, body_angular_damping,
    body_gravity_scale, body_sleeping, body_sleep_time,
    body_with_velocity, body_with_angular_velocity, body_with_restitution, body_with_friction,
    body_with_damping, body_with_gravity_scale, body_with_sleeping, body_with_sleep_time,
    body_wake,
    default_density, box_mass_properties, sphere_mass_properties, capsule_mass_properties,
    body_from_collider,
    body_name, prev_pose_name, entity_body, set_body, entity_prev_transform, set_prev_transform,
    spawn_rigid_body, spawn_body, spawn_static_collider,
    BodyState, state_entity, state_body, state_transform, state_prev, state_position,
    state_rotation, state_with_body, state_with_transform, state_with_position_rotation,
    BodyStates, body_states_items, body_states_len, body_states, state_find, state_replace,
    quat_integrate, apply_inv_inertia
}

pub use lib::commands {
    PhysicsCommand, command_entity, PhysicsCommands, commands_name, empty_commands, commands_len,
    world_commands, world_set_commands, enqueue,
    apply_force, apply_force_at, apply_impulse, apply_impulse_at, apply_torque,
    take_commands
}

pub use lib::contact {
    ContactPoint, contact_local_a, contact_local_b, contact_point_depth, contact_normal_impulse,
    contact_tangent1_impulse, contact_tangent2_impulse, contact_with_impulses, contact_new,
    Manifold, manifold_new, manifold_a, manifold_b, manifold_pose_a, manifold_pose_b,
    manifold_normal, manifold_points, manifold_point_count,
    Manifolds, manifolds_items, manifolds_len, empty_manifolds, manifolds_name,
    world_manifolds, world_set_manifolds, find_manifold,
    clip_poly, box_face_points, box_box_contacts, build_manifolds
}

pub use lib::solver {
    restitution_threshold, position_slop, position_beta, max_position_correction,
    SolverPoint, solver_point_normal_impulse, solver_point_tangent1_impulse,
    solver_point_tangent2_impulse,
    PreparedManifold, Prepared, prepared_items, prepared_len, prepared_normal,
    prepared_point_count, prepare, add_impulse, add_position,
    solve_velocity, solve_position, manifolds_of_prepared
}

pub use lib::interpolate {
    lerp_transform, interpolated_transform, interpolate_transforms
}

pub use lib::sleep {
    sleep_linear_threshold, sleep_angular_threshold, sleep_time_required,
    update_sleep, wake_on_contacts
}

pub use lib::joints {
    Joint, JointKind, joint_kind, joint_a, joint_b, joint_local_a, joint_local_b, joint_rest,
    joint_axis_a, joint_axis_b, joint_limit_on, joint_lower, joint_upper, joint_motor_on,
    joint_motor_speed, joint_max_motor_torque, joint_rel_rot,
    joint_distance, joint_ball, joint_hinge, joint_fixed, joint_slider,
    joint_name, entity_joint, set_joint, spawn_joint, joint_entities, world_joints,
    solve_joints_velocity, solve_joints_position
}

pub use lib::constraint {
    Constraint, ContactConstraint, contact_constraint
}

pub use lib::step {
    gravity_name, GravityField, gravity_acceleration, default_gravity,
    world_gravity, world_set_gravity, world_set_gravity_vec,
    physics_step_dt_field, physics_step_dt, physics_step_field, physics_step,
    physics_system, physics_system_field
}
