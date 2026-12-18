// forge-physics: constraints and joints.
//
// Every interaction is a `Constraint`: the step's contact path is one
// implementation, and this module provides the class plus the joint family.
// A joint is a component naming two entities; the step gathers joint
// entities and runs prepare / solve_velocity / solve_position over them after
// the contact solver.
//
// `Joint` is one flat `Copy` struct with a `JointKind`: the kind selects the
// behaviour, and every parameter is a field, so a solver never has to unpack
// a payload-carrying constructor (the affine rule makes those bindings
// single-use).
//
// The implementations are sequential and small: a point constraint is solved
// one world axis at a time (Gauss-Seidel), which converges at the iteration
// counts the step uses and avoids a 3x3 inverse. Distance and hinge carry the
// tolerance tests; ball-socket, fixed and slider share the point machinery,
// and the hinge also aligns its axes, enforces angular limits and drives an
// optional motor.

use std::derive {}
use init::copy {Copy}
use init::shared {Shared}
use forge_core::ecs {World, Entity, Spawned, spawn, get_component_named, insert_component}
use forge_core::query {query_entities}
use forge_math {
    Vec3, vec3, v3_zero, v3_add, v3_sub, v3_scale, v3_dot, v3_cross, v3_length,
    v3_normalize, Quat, quat_identity, quat, quat_rotate, quat_mul, quat_conj, quat_vec,
    quat_angle, f64_abs, f64_clamp
}
use lib::body {
    BodyState, BodyStates, RigidBody, body_states_items, state_find, state_body,
    state_position, state_rotation, body_kind, body_kind_is_dynamic, body_sleeping,
    body_inv_mass, body_inv_inertia, body_linear_velocity, body_angular_velocity,
    apply_inv_inertia
}
use lib::solver {add_impulse, add_position}

// ── The joint component ─────────────────────────────────────────────

/// Which behaviour a joint has.
pub type JointKind {
    distance_kind,
    ball_kind,
    hinge_kind,
    fixed_kind,
    slider_kind
}

pub instance Copy JointKind {
    def copy (k : JointKind) : Pair JointKind JointKind := Pair.pair k k
}

/// A joint naming two entities, with anchors in each body's local frame and
/// the parameters every kind might use. `Copy` (all scalars, vectors and
/// quats).
#[derive Copy Clone]
pub struct Joint {
    kind : JointKind,
    a : Entity,
    b : Entity,
    local_a : Vec3,
    local_b : Vec3,
    rest : F64,
    axis_a : Vec3,
    axis_b : Vec3,
    limit_on : Bool,
    lower : F64,
    upper : F64,
    motor_on : Bool,
    motor_speed : F64,
    max_motor_torque : F64,
    rel_rot : Quat
}

pub def joint_kind (j : Joint) : JointKind := j.kind

pub def joint_a (j : Joint) : Entity := j.a

pub def joint_b (j : Joint) : Entity := j.b

pub def joint_local_a (j : Joint) : Vec3 := j.local_a

pub def joint_local_b (j : Joint) : Vec3 := j.local_b

pub def joint_rest (j : Joint) : F64 := j.rest

pub def joint_axis_a (j : Joint) : Vec3 := j.axis_a

pub def joint_axis_b (j : Joint) : Vec3 := j.axis_b

pub def joint_limit_on (j : Joint) : Bool := j.limit_on

pub def joint_lower (j : Joint) : F64 := j.lower

pub def joint_upper (j : Joint) : F64 := j.upper

pub def joint_motor_on (j : Joint) : Bool := j.motor_on

pub def joint_motor_speed (j : Joint) : F64 := j.motor_speed

pub def joint_max_motor_torque (j : Joint) : F64 := j.max_motor_torque

pub def joint_rel_rot (j : Joint) : Quat := j.rel_rot

def base (k : JointKind) (a : Entity) (b : Entity) (la : Vec3) (lb : Vec3) : Joint :=
    { kind := k, a := a, b := b, local_a := la, local_b := lb, rest := 0.0,
      axis_a := vec3 0.0 0.0 1.0, axis_b := vec3 0.0 0.0 1.0,
      limit_on := false, lower := 0.0, upper := 0.0,
      motor_on := false, motor_speed := 0.0, max_motor_torque := 0.0,
      rel_rot := quat_identity
      : Joint }

pub def joint_distance (a : Entity) (b : Entity) (la : Vec3) (lb : Vec3) (rest : F64) : Joint :=
    let j : Joint := base JointKind.distance_kind a b la lb in
    { j with rest := rest }

pub def joint_ball (a : Entity) (b : Entity) (la : Vec3) (lb : Vec3) : Joint :=
    base JointKind.ball_kind a b la lb

pub def joint_hinge (a : Entity) (b : Entity) (la : Vec3) (lb : Vec3)
    (axis_a : Vec3) (axis_b : Vec3) (limit_on : Bool) (lower : F64) (upper : F64)
    (motor_on : Bool) (motor_speed : F64) (max_motor_torque : F64) : Joint :=
    let j : Joint := base JointKind.hinge_kind a b la lb in
    { j with axis_a := axis_a, axis_b := axis_b, limit_on := limit_on, lower := lower,
             upper := upper, motor_on := motor_on, motor_speed := motor_speed,
             max_motor_torque := max_motor_torque }

pub def joint_fixed (a : Entity) (b : Entity) (la : Vec3) (lb : Vec3) (rel_rot : Quat) : Joint :=
    let j : Joint := base JointKind.fixed_kind a b la lb in
    { j with rel_rot := rel_rot }

pub def joint_slider (a : Entity) (b : Entity) (la : Vec3) (lb : Vec3)
    (axis_a : Vec3) (axis_b : Vec3) (lower : F64) (upper : F64) : Joint :=
    let j : Joint := base JointKind.slider_kind a b la lb in
    { j with axis_a := axis_a, axis_b := axis_b, lower := lower, upper := upper }

pub def joint_name : String := "forge.physics.joint"

def as_joint (v : Any) : Joint :=
    match v { Any.any x => let j : Joint := x in j }

pub def entity_joint (world : World) (e : Entity) : Option Joint :=
    match get_component_named world e joint_name {
        Option.some v => Option.some (as_joint v),
        Option.none => Option.none
    }

pub def set_joint (world : World) (e : Entity) (j : Joint) : World :=
    insert_component world e joint_name (Any.any j)

/// A joint entity (no transform; it only names two bodies).
pub def spawn_joint (world : World) (j : Joint) : Spawned :=
    spawn world [Pair.pair joint_name (Any.any j)]

pub def joint_entities (j : Joint) : Pair Entity Entity := Pair.pair j.a j.b

// ── Body view for constraints ───────────────────────────────────────

/// Mass properties and pose of one side of a constraint. Static and sleeping
/// bodies keep their pose but have zero inverse mass/inertia. `Copy`.
#[derive Copy Clone]
struct JProps {
    inv_mass : F64,
    inv_i : Vec3,
    rot : Quat,
    pos : Vec3
}

def jprops (states : BodyStates) (e : Entity) : JProps :=
    match state_find e (body_states_items states) {
        Option.none =>
            { inv_mass := 0.0, inv_i := v3_zero, rot := quat_identity, pos := v3_zero : JProps },
        Option.some s0 =>
            let st : BodyState := s0 in
            let b : RigidBody := state_body st in
            let dyn : Bool :=
                body_kind_is_dynamic (body_kind b) && Bool.not (body_sleeping b) in
            { inv_mass := if dyn then body_inv_mass b else 0.0,
              inv_i := if dyn then body_inv_inertia b else v3_zero,
              rot := state_rotation st,
              pos := state_position st
              : JProps }
    }

def anchor_of (p : JProps) (local : Vec3) : Vec3 :=
    v3_add p.pos (quat_rotate p.rot local)

def lever (p : JProps) (local : Vec3) : Vec3 := quat_rotate p.rot local

def velocity_at (states : BodyStates) (e : Entity) (r : Vec3) : Vec3 :=
    match state_find e (body_states_items states) {
        Option.none => v3_zero,
        Option.some s0 =>
            let st : BodyState := s0 in
            let b : RigidBody := state_body st in
            if Bool.not (body_kind_is_dynamic (body_kind b)) || body_sleeping b
            then v3_zero
            else v3_add (body_linear_velocity b) (v3_cross (body_angular_velocity b) r)
    }

def angular_velocity (states : BodyStates) (e : Entity) : Vec3 :=
    match state_find e (body_states_items states) {
        Option.none => v3_zero,
        Option.some s0 =>
            let st : BodyState := s0 in
            let b : RigidBody := state_body st in
            if Bool.not (body_kind_is_dynamic (body_kind b)) || body_sleeping b
            then v3_zero
            else body_angular_velocity b
    }

def angular_term (p : JProps) (r : Vec3) (n : Vec3) : F64 :=
    let w : Vec3 := apply_inv_inertia p.rot p.inv_i (v3_cross r n) in
    v3_dot n (v3_cross w r)

def k_axis (pa : JProps) (pb : JProps) (ra : Vec3) (rb : Vec3) (n : Vec3) : F64 :=
    let k : F64 := pa.inv_mass + pb.inv_mass + angular_term pa ra n + angular_term pb rb n in
    if k > 0.000000000001 then 1.0 / k else 0.0

def k_angular (pa : JProps) (pb : JProps) (n : Vec3) : F64 :=
    let ka : F64 := v3_dot n (apply_inv_inertia pa.rot pa.inv_i n) in
    let kb : F64 := v3_dot n (apply_inv_inertia pb.rot pb.inv_i n) in
    if ka + kb > 0.000000000001 then 1.0 / (ka + kb) else 0.0

// ── Applying constraint impulses ────────────────────────────────────

def apply_pair_j (states : BodyStates) (a : Entity) (b : Entity)
    (pa : JProps) (pb : JProps) (j : Vec3) (ra : Vec3) (rb : Vec3) : BodyStates :=
    let ja : Vec3 := v3_scale j (0.0 - 1.0) in
    let s1 : BodyStates :=
        add_impulse states a (v3_scale ja pa.inv_mass)
                    (apply_inv_inertia pa.rot pa.inv_i (v3_cross ra ja)) in
    add_impulse s1 b (v3_scale j pb.inv_mass)
                (apply_inv_inertia pb.rot pb.inv_i (v3_cross rb j))

def apply_angular_j (states : BodyStates) (a : Entity) (b : Entity)
    (pa : JProps) (pb : JProps) (j : Vec3) : BodyStates :=
    let s1 : BodyStates :=
        add_impulse states a v3_zero (apply_inv_inertia pa.rot pa.inv_i (v3_scale j (0.0 - 1.0))) in
    add_impulse s1 b v3_zero (apply_inv_inertia pb.rot pb.inv_i j)

def apply_pos_pair_j (states : BodyStates) (a : Entity) (b : Entity)
    (pa : JProps) (pb : JProps) (j : Vec3) (ra : Vec3) (rb : Vec3) : BodyStates :=
    let ja : Vec3 := v3_scale j (0.0 - 1.0) in
    let s1 : BodyStates :=
        add_position states a (v3_scale ja pa.inv_mass)
                     (apply_inv_inertia pa.rot pa.inv_i (v3_cross ra ja)) in
    add_position s1 b (v3_scale j pb.inv_mass)
                 (apply_inv_inertia pb.rot pb.inv_i (v3_cross rb j))

def apply_angular_pos_j (states : BodyStates) (a : Entity) (b : Entity)
    (pa : JProps) (pb : JProps) (j : Vec3) : BodyStates :=
    let s1 : BodyStates :=
        add_position states a v3_zero (apply_inv_inertia pa.rot pa.inv_i (v3_scale j (0.0 - 1.0))) in
    add_position s1 b v3_zero (apply_inv_inertia pb.rot pb.inv_i j)

// ── Point (ball-socket) machinery ───────────────────────────────────

def axis_of (i : I64) : Vec3 :=
    if i == 0 then vec3 1.0 0.0 0.0 else if i == 1 then vec3 0.0 1.0 0.0 else vec3 0.0 0.0 1.0

#[terminating]
def point_vel_axis (states : BodyStates) (a : Entity) (b : Entity) (pa : JProps) (pb : JProps)
    (ra : Vec3) (rb : Vec3) (i : I64) : BodyStates :=
    if i > 2 then states
    else
        let n : Vec3 := axis_of i in
        let k : F64 := k_axis pa pb ra rb n in
        let rel : Vec3 := v3_sub (velocity_at states b rb) (velocity_at states a ra) in
        let lambda : F64 := (0.0 - v3_dot rel n) * k in
        point_vel_axis (apply_pair_j states a b pa pb (v3_scale n lambda) ra rb)
                       a b pa pb ra rb (i + 1)

#[terminating]
def point_vel_iter (states : BodyStates) (a : Entity) (b : Entity) (pa : JProps) (pb : JProps)
    (ra : Vec3) (rb : Vec3) (iters : I64) : BodyStates :=
    if iters < 1 then states
    else point_vel_iter (point_vel_axis states a b pa pb ra rb 0) a b pa pb ra rb (iters - 1)

#[terminating]
def point_pos_axis (states : BodyStates) (a : Entity) (b : Entity) (la : Vec3) (lb : Vec3)
    (i : I64) : BodyStates :=
    if i > 2 then states
    else
        let pa : JProps := jprops states a in
        let pb : JProps := jprops states b in
        let ra : Vec3 := lever pa la in
        let rb : Vec3 := lever pb lb in
        let err : Vec3 := v3_sub (anchor_of pb lb) (anchor_of pa la) in
        let n : Vec3 := axis_of i in
        let k : F64 := k_axis pa pb ra rb n in
        let lambda : F64 := (0.0 - 0.2 * v3_dot err n) * k in
        point_pos_axis (apply_pos_pair_j states a b pa pb (v3_scale n lambda) ra rb)
                       a b la lb (i + 1)

#[terminating]
def point_pos_iter (states : BodyStates) (a : Entity) (b : Entity) (la : Vec3) (lb : Vec3)
    (iters : I64) : BodyStates :=
    if iters < 1 then states
    else point_pos_iter (point_pos_axis states a b la lb 0) a b la lb (iters - 1)

def perp_vel_axis (states : BodyStates) (a : Entity) (b : Entity) (pa : JProps) (pb : JProps)
    (ra : Vec3) (rb : Vec3) (d : Vec3) : BodyStates :=
    let k : F64 := k_axis pa pb ra rb d in
    let rel : Vec3 := v3_sub (velocity_at states b rb) (velocity_at states a ra) in
    let lambda : F64 := (0.0 - v3_dot rel d) * k in
    apply_pair_j states a b pa pb (v3_scale d lambda) ra rb

// ── Axis alignment ──────────────────────────────────────────────────

def perp_of (v : Vec3) : Vec3 :=
    let n : Vec3 := v3_normalize v in
    if f64_abs n.y < 0.9 then v3_normalize (v3_cross n (vec3 0.0 1.0 0.0))
    else v3_normalize (v3_cross n (vec3 1.0 0.0 0.0))

def axis_vel_pass (states : BodyStates) (a : Entity) (b : Entity) (pa : JProps) (pb : JProps)
    (axis : Vec3) : BodyStates :=
    let d1 : Vec3 := perp_of axis in
    let d2 : Vec3 := v3_cross axis d1 in
    let k1 : F64 := k_angular pa pb d1 in
    let k2 : F64 := k_angular pa pb d2 in
    let rel1 : Vec3 := v3_sub (angular_velocity states b) (angular_velocity states a) in
    let s1 : BodyStates :=
        apply_angular_j states a b pa pb (v3_scale d1 ((0.0 - v3_dot rel1 d1) * k1)) in
    let rel2 : Vec3 := v3_sub (angular_velocity s1 b) (angular_velocity s1 a) in
    apply_angular_j s1 a b pa pb (v3_scale d2 ((0.0 - v3_dot rel2 d2) * k2))

#[terminating]
def axis_velocity (states : BodyStates) (a : Entity) (b : Entity) (pa : JProps) (pb : JProps)
    (axis : Vec3) (iters : I64) : BodyStates :=
    if iters < 1 then states
    else axis_velocity (axis_vel_pass states a b pa pb axis) a b pa pb axis (iters - 1)

def axis_position_pass (states : BodyStates) (a : Entity) (b : Entity)
    (axis_a : Vec3) (axis_b : Vec3) : BodyStates :=
    let pa : JProps := jprops states a in
    let pb : JProps := jprops states b in
    let ha : Vec3 := quat_rotate pa.rot axis_a in
    let hb : Vec3 := quat_rotate pb.rot axis_b in
    let e : Vec3 := v3_cross ha hb in
    let d1 : Vec3 := perp_of ha in
    let d2 : Vec3 := v3_cross ha d1 in
    let k1 : F64 := k_angular pa pb d1 in
    let k2 : F64 := k_angular pa pb d2 in
    let s1 : BodyStates :=
        apply_angular_pos_j states a b pa pb (v3_scale d1 ((0.0 - 0.2 * v3_dot e d1) * k1)) in
    apply_angular_pos_j s1 a b pa pb (v3_scale d2 ((0.0 - 0.2 * v3_dot e d2) * k2))

#[terminating]
def axis_position (states : BodyStates) (a : Entity) (b : Entity)
    (axis_a : Vec3) (axis_b : Vec3) (iters : I64) : BodyStates :=
    if iters < 1 then states
    else axis_position (axis_position_pass states a b axis_a axis_b) a b axis_a axis_b (iters - 1)

// ── Distance ────────────────────────────────────────────────────────

def distance_vel_once (states : BodyStates) (a : Entity) (b : Entity) (la : Vec3) (lb : Vec3)
    : BodyStates :=
    let pa : JProps := jprops states a in
    let pb : JProps := jprops states b in
    let ra : Vec3 := lever pa la in
    let rb : Vec3 := lever pb lb in
    let d : Vec3 := v3_sub (anchor_of pb lb) (anchor_of pa la) in
    let nrm : Vec3 := v3_normalize d in
    let k : F64 := k_axis pa pb ra rb nrm in
    let rel : Vec3 := v3_sub (velocity_at states b rb) (velocity_at states a ra) in
    let lambda : F64 := (0.0 - v3_dot rel nrm) * k in
    apply_pair_j states a b pa pb (v3_scale nrm lambda) ra rb

#[terminating]
def distance_vel_go (states : BodyStates) (a : Entity) (b : Entity) (la : Vec3) (lb : Vec3)
    (n : I64) : BodyStates :=
    if n < 1 then states
    else distance_vel_go (distance_vel_once states a b la lb) a b la lb (n - 1)

def distance_pos_once (states : BodyStates) (a : Entity) (b : Entity) (la : Vec3) (lb : Vec3)
    (rest : F64) : BodyStates :=
    let pa : JProps := jprops states a in
    let pb : JProps := jprops states b in
    let ra : Vec3 := lever pa la in
    let rb : Vec3 := lever pb lb in
    let d : Vec3 := v3_sub (anchor_of pb lb) (anchor_of pa la) in
    let nrm : Vec3 := v3_normalize d in
    let k : F64 := k_axis pa pb ra rb nrm in
    let c : F64 := v3_length d - rest in
    let lambda : F64 := (0.0 - 0.2 * c) * k in
    apply_pos_pair_j states a b pa pb (v3_scale nrm lambda) ra rb

#[terminating]
def distance_pos_go (states : BodyStates) (a : Entity) (b : Entity) (la : Vec3) (lb : Vec3)
    (rest : F64) (n : I64) : BodyStates :=
    if n < 1 then states
    else distance_pos_go (distance_pos_once states a b la lb rest) a b la lb rest (n - 1)

// ── Fixed (orientation part) ────────────────────────────────────────

def orientation_error (states : BodyStates) (a : Entity) (b : Entity) (target : Quat) : Vec3 :=
    let pa : JProps := jprops states a in
    let pb : JProps := jprops states b in
    let qrel : Quat := quat_mul (quat_conj pa.rot) pb.rot in
    let qerr : Quat := quat_mul qrel (quat_conj target) in
    v3_scale (quat_vec qerr) 2.0

def dirs3 : List Vec3 := [vec3 1.0 0.0 0.0, vec3 0.0 1.0 0.0, vec3 0.0 0.0 1.0]

#[terminating]
def fixed_vel_axes (states : BodyStates) (a : Entity) (b : Entity) (pa : JProps) (pb : JProps)
    (dirs : List Vec3) : BodyStates :=
    match dirs {
        List.empty => states,
        List.cons d rest =>
            let k : F64 := k_angular pa pb d in
            let rel : Vec3 := v3_sub (angular_velocity states b) (angular_velocity states a) in
            let s1 : BodyStates :=
                apply_angular_j states a b pa pb (v3_scale d ((0.0 - v3_dot rel d) * k)) in
            fixed_vel_axes s1 a b pa pb rest
    }

#[terminating]
def fixed_vel_go (states : BodyStates) (a : Entity) (b : Entity) (n : I64) : BodyStates :=
    if n < 1 then states
    else fixed_vel_go (fixed_vel_axes states a b (jprops states a) (jprops states b) dirs3) a b (n - 1)

#[terminating]
def fixed_pos_axes (states : BodyStates) (a : Entity) (b : Entity) (pa : JProps) (pb : JProps)
    (dirs : List Vec3) (e : Vec3) : BodyStates :=
    match dirs {
        List.empty => states,
        List.cons d rest =>
            let k : F64 := k_angular pa pb d in
            let s1 : BodyStates :=
                apply_angular_pos_j states a b pa pb (v3_scale d ((0.0 - 0.2 * v3_dot e d) * k)) in
            fixed_pos_axes s1 a b pa pb rest e
    }

#[terminating]
def fixed_pos_go (states : BodyStates) (a : Entity) (b : Entity) (target : Quat) (n : I64)
    : BodyStates :=
    if n < 1 then states
    else
        let e : Vec3 := orientation_error states a b target in
        fixed_pos_go (fixed_pos_axes states a b (jprops states a) (jprops states b) dirs3 e)
                     a b target (n - 1)

// ── Slider ──────────────────────────────────────────────────────────

def slider_vel_once (states : BodyStates) (a : Entity) (b : Entity)
    (la : Vec3) (lb : Vec3) (axis_a : Vec3) : BodyStates :=
    let pa : JProps := jprops states a in
    let pb : JProps := jprops states b in
    let ra : Vec3 := lever pa la in
    let rb : Vec3 := lever pb lb in
    let ax : Vec3 := quat_rotate pa.rot axis_a in
    let d1 : Vec3 := perp_of ax in
    let d2 : Vec3 := v3_cross ax d1 in
    let s1 : BodyStates := perp_vel_axis states a b pa pb ra rb d1 in
    perp_vel_axis s1 a b pa pb ra rb d2

#[terminating]
def slider_vel_go (states : BodyStates) (a : Entity) (b : Entity) (la : Vec3) (lb : Vec3)
    (axis_a : Vec3) (n : I64) : BodyStates :=
    if n < 1 then states
    else slider_vel_go (slider_vel_once states a b la lb axis_a) a b la lb axis_a (n - 1)

def slider_pos_once (states : BodyStates) (a : Entity) (b : Entity)
    (la : Vec3) (lb : Vec3) (axis_a : Vec3) (lower : F64) (upper : F64) : BodyStates :=
    let pa : JProps := jprops states a in
    let pb : JProps := jprops states b in
    let ra : Vec3 := lever pa la in
    let rb : Vec3 := lever pb lb in
    let ax : Vec3 := quat_rotate pa.rot axis_a in
    let d1 : Vec3 := perp_of ax in
    let d2 : Vec3 := v3_cross ax d1 in
    let err : Vec3 := v3_sub (anchor_of pb lb) (anchor_of pa la) in
    let k1 : F64 := k_axis pa pb ra rb d1 in
    let k2 : F64 := k_axis pa pb ra rb d2 in
    let s1 : BodyStates :=
        apply_pos_pair_j states a b pa pb (v3_scale d1 ((0.0 - 0.2 * v3_dot err d1) * k1)) ra rb in
    let s2 : BodyStates :=
        apply_pos_pair_j s1 a b pa pb (v3_scale d2 ((0.0 - 0.2 * v3_dot err d2) * k2)) ra rb in
    let along : F64 := v3_dot err ax in
    let over : F64 := if along < lower then along - lower
                      else if along > upper then along - upper else 0.0 in
    if over == 0.0 then s2
    else
        let ka : F64 := k_axis pa pb ra rb ax in
        apply_pos_pair_j s2 a b pa pb (v3_scale ax ((0.0 - 0.2 * over) * ka)) ra rb

#[terminating]
def slider_pos_go (states : BodyStates) (a : Entity) (b : Entity) (la : Vec3) (lb : Vec3)
    (axis_a : Vec3) (lower : F64) (upper : F64) (n : I64) : BodyStates :=
    if n < 1 then states
    else
        slider_pos_go (slider_pos_once states a b la lb axis_a lower upper)
                      a b la lb axis_a lower upper (n - 1)

// ── Hinge limits and motor ──────────────────────────────────────────

def hinge_twist (states : BodyStates) (a : Entity) (b : Entity) (axis_a : Vec3) : F64 :=
    let pa : JProps := jprops states a in
    let pb : JProps := jprops states b in
    let qrel : Quat := quat_mul (quat_conj pa.rot) pb.rot in
    let sign : F64 :=
        if v3_dot (quat_vec qrel) axis_a < 0.0 then 0.0 - 1.0 else 1.0 in
    quat_angle qrel * sign

def hinge_extra_velocity (j : Joint) (states : BodyStates) (dt : F64) : BodyStates :=
    let a : Entity := j.a in
    let b : Entity := j.b in
    let pa : JProps := jprops states a in
    let pb : JProps := jprops states b in
    let ha : Vec3 := quat_rotate pa.rot j.axis_a in
    let s1 : BodyStates := axis_velocity states a b pa pb ha 1 in
    let s2 : BodyStates :=
        if Bool.not j.motor_on then s1
        else
            let k : F64 := k_angular pa pb ha in
            let rel : Vec3 := v3_sub (angular_velocity s1 b) (angular_velocity s1 a) in
            let lambda : F64 := (j.motor_speed - v3_dot rel ha) * k in
            let lim : F64 := j.max_motor_torque * dt in
            apply_angular_j s1 a b pa pb (v3_scale ha (f64_clamp (0.0 - lim) lim lambda)) in
    if Bool.not j.limit_on then s2
    else
        let ang : F64 := hinge_twist s2 a b j.axis_a in
        let over : F64 := if ang > j.upper then ang - j.upper
                          else if ang < j.lower then ang - j.lower else 0.0 in
        if over == 0.0 then s2
        else
            let k : F64 := k_angular (jprops s2 a) (jprops s2 b) ha in
            apply_angular_j s2 a b pa pb (v3_scale ha ((0.0 - 0.5) * over * k))

// ── Joint dispatch ──────────────────────────────────────────────────

def solve_joint_velocity (j : Joint) (states : BodyStates) (dt : F64) (iters : I64) : BodyStates :=
    let a : Entity := j.a in
    let b : Entity := j.b in
    match j.kind {
        JointKind.distance_kind =>
            distance_vel_go states a b j.local_a j.local_b iters,
        JointKind.ball_kind =>
            let pa : JProps := jprops states a in
            let pb : JProps := jprops states b in
            point_vel_iter states a b pa pb (lever pa j.local_a) (lever pb j.local_b) iters,
        JointKind.hinge_kind =>
            let pa : JProps := jprops states a in
            let pb : JProps := jprops states b in
            let s1 : BodyStates :=
                point_vel_iter states a b pa pb (lever pa j.local_a) (lever pb j.local_b) iters in
            hinge_extra_velocity j s1 dt,
        JointKind.fixed_kind =>
            let pa : JProps := jprops states a in
            let pb : JProps := jprops states b in
            let s1 : BodyStates :=
                point_vel_iter states a b pa pb (lever pa j.local_a) (lever pb j.local_b) iters in
            fixed_vel_go s1 a b iters,
        JointKind.slider_kind =>
            let s1 : BodyStates := slider_vel_go states a b j.local_a j.local_b j.axis_a iters in
            let pa : JProps := jprops s1 a in
            let pb : JProps := jprops s1 b in
            axis_velocity s1 a b pa pb (quat_rotate pa.rot j.axis_a) iters
    }

def solve_joint_position (j : Joint) (states : BodyStates) (iters : I64) : BodyStates :=
    let a : Entity := j.a in
    let b : Entity := j.b in
    match j.kind {
        JointKind.distance_kind =>
            distance_pos_go states a b j.local_a j.local_b j.rest iters,
        JointKind.ball_kind =>
            point_pos_iter states a b j.local_a j.local_b iters,
        JointKind.hinge_kind =>
            let s1 : BodyStates := point_pos_iter states a b j.local_a j.local_b iters in
            axis_position s1 a b j.axis_a j.axis_b iters,
        JointKind.fixed_kind =>
            let s1 : BodyStates := point_pos_iter states a b j.local_a j.local_b iters in
            fixed_pos_go s1 a b j.rel_rot iters,
        JointKind.slider_kind =>
            let s1 : BodyStates :=
                slider_pos_go states a b j.local_a j.local_b j.axis_a j.lower j.upper iters in
            axis_position s1 a b j.axis_a j.axis_b iters
    }

// ── World driver ────────────────────────────────────────────────────

#[terminating]
def gather_go (world : World) (es : List Entity) (acc : List Joint) : List Joint :=
    match es {
        List.empty => List.reverse acc,
        List.cons e rest =>
            match entity_joint world e {
                Option.some j => gather_go world rest (List.cons j acc),
                Option.none => gather_go world rest acc
            }
    }

pub def world_joints (world : World) : List Joint :=
    gather_go world (query_entities world [joint_name] []) []

def joint_velocity_pass (j : Joint) (states : BodyStates) (dt : F64) : BodyStates :=
    solve_joint_velocity j states dt 1

def joint_position_pass (j : Joint) (states : BodyStates) : BodyStates :=
    solve_joint_position j states 1

#[terminating]
def vel_pass_go (states : BodyStates) (js : List Joint) (dt : F64) : BodyStates :=
    match js {
        List.empty => states,
        List.cons j rest => vel_pass_go (joint_velocity_pass j states dt) rest dt
    }

#[terminating]
def pos_pass_go (states : BodyStates) (js : List Joint) : BodyStates :=
    match js {
        List.empty => states,
        List.cons j rest => pos_pass_go (joint_position_pass j states) rest
    }

#[terminating]
def vel_iters_go (states : BodyStates) (js : Shared (List Joint)) (dt : F64) (n : I64) : BodyStates :=
    if n < 1 then states
    else
        let next : BodyStates :=
            Shared.read js (fn (list : List Joint) => vel_pass_go states list dt) in
        vel_iters_go next js dt (n - 1)

#[terminating]
def pos_iters_go (states : BodyStates) (js : Shared (List Joint)) (n : I64) : BodyStates :=
    if n < 1 then states
    else
        let next : BodyStates :=
            Shared.read js (fn (list : List Joint) => pos_pass_go states list) in
        pos_iters_go next js (n - 1)

pub def solve_joints_velocity (world : World) (states : BodyStates) (dt : F64) (iters : I64)
    : BodyStates :=
    vel_iters_go states (Shared.of (world_joints world)) dt iters

pub def solve_joints_position (world : World) (states : BodyStates) (iters : I64) : BodyStates :=
    pos_iters_go states (Shared.of (world_joints world)) iters
