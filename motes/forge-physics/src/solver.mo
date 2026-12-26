// forge-physics: the sequential-impulse contact solver.
//
// `prepare` turns each manifold point into a constraint (anchors relative to
// the body centre, effective masses along the normal and two tangents, and
// the pre-solve normal velocity for restitution). The velocity solver then
// iterates: a normal impulse clamped at zero (no sticking), and friction
// impulses clamped to `mu * normal_impulse`. A split-impulse / NGS pass then
// corrects penetration by moving poses, never velocities.
//
// Sleeping, kinematic and static bodies all fall out of the same formulas:
// their inverse mass and inverse inertia are 0, so impulses leave them alone.
// A kinematic body still carries its set velocity, so it pushes dynamics.

use std::derive {}
use init::copy {Copy}
use forge_core::ecs {World, Entity}
use forge_math {
    Vec3, vec3, v3_zero, v3_add, v3_sub, v3_scale, v3_dot, v3_cross,
    v3_normalize, Quat, quat_identity, quat_rotate,
    f64_abs, f64_max, f64_min, f64_sqrt, f64_clamp
}
use forge_collide {Pose, pose_new, pose_pos, pose_point}
use lib::body {
    BodyState, BodyStates, RigidBody, body_states_items, state_find, state_replace,
    state_body, state_entity, state_position, state_rotation, state_with_body,
    state_with_position_rotation, body_inv_mass, body_inv_inertia, body_linear_velocity,
    body_angular_velocity, body_with_velocity, body_with_angular_velocity,
    body_friction, body_restitution, body_kind, body_kind_is_dynamic,
    body_kind_is_kinematic, body_sleeping, quat_integrate, apply_inv_inertia
}
use lib::contact {
    Manifold, Manifolds, ContactPoint, manifold_a, manifold_b, manifold_pose_a, manifold_pose_b,
    manifold_normal, manifold_points, manifolds_items, contact_local_a, contact_local_b,
    contact_point_depth, contact_normal_impulse, contact_tangent1_impulse, contact_tangent2_impulse,
    contact_new, manifold_new
}

pub def restitution_threshold : F64 := 1.0

pub def position_slop : F64 := 0.005

pub def position_beta : F64 := 0.2

pub def max_position_correction : F64 := 0.2

// ── Per-body properties ─────────────────────────────────────────────

/// The mass properties a constraint reads. A body-less collider is static:
/// zero inverse mass/inertia and zero velocity. `Copy`.
#[derive Copy Clone]
struct Props {
    inv_mass : F64,
    inv_inertia : Vec3,
    rotation : Quat,
    position : Vec3,
    friction : F64,
    restitution : F64
}

def props_of (states : BodyStates) (e : Entity) (x : Pose) : Props :=
    match state_find e (body_states_items states) {
        Option.none =>
            { inv_mass := 0.0, inv_inertia := v3_zero, rotation := quat_identity,
              position := pose_pos x, friction := 0.5, restitution := 0.0 : Props },
        Option.some s0 =>
            let st : BodyState := s0 in
            let b : RigidBody := state_body st in
            let dynamic : Bool := body_kind_is_dynamic (body_kind b) && Bool.not (body_sleeping b) in
            { inv_mass := if dynamic then body_inv_mass b else 0.0,
              inv_inertia := if dynamic then body_inv_inertia b else v3_zero,
              rotation := state_rotation st,
              position := state_position st,
              friction := body_friction b,
              restitution := body_restitution b
              : Props }
    }

/// A body's contact velocity: zero for static/sleeping, its set velocity for
/// dynamic and kinematic.
def contact_velocity (states : BodyStates) (e : Entity) : Pair Vec3 Vec3 :=
    match state_find e (body_states_items states) {
        Option.none => Pair.pair v3_zero v3_zero,
        Option.some s0 =>
            let st : BodyState := s0 in
            let b : RigidBody := state_body st in
            if body_sleeping b then Pair.pair v3_zero v3_zero
            else if body_kind_is_dynamic (body_kind b) || body_kind_is_kinematic (body_kind b)
            then Pair.pair (body_linear_velocity b) (body_angular_velocity b)
            else Pair.pair v3_zero v3_zero
    }

def point_velocity (states : BodyStates) (e : Entity) (r : Vec3) : Vec3 :=
    match contact_velocity states e {
        Pair.pair v w => v3_add v (v3_cross w r)
    }

// ── Solver points ───────────────────────────────────────────────────

/// One prepared contact point. `Copy`.
#[derive Copy Clone]
pub struct SolverPoint {
    local_a : Vec3,
    local_b : Vec3,
    r_a : Vec3,
    r_b : Vec3,
    depth : F64,
    normal_impulse : F64,
    tangent1_impulse : F64,
    tangent2_impulse : F64,
    normal_mass : F64,
    tangent1_mass : F64,
    tangent2_mass : F64,
    vn0 : F64
}

pub def solver_point_normal_impulse (p : SolverPoint) : F64 := p.normal_impulse

pub def solver_point_tangent1_impulse (p : SolverPoint) : F64 := p.tangent1_impulse

pub def solver_point_tangent2_impulse (p : SolverPoint) : F64 := p.tangent2_impulse

/// A prepared manifold. `Copy` (it carries a list).
pub struct PreparedManifold {
    a : Entity,
    b : Entity,
    pose_a : Pose,
    pose_b : Pose,
    normal : Vec3,
    tangent1 : Vec3,
    tangent2 : Vec3,
    props_a : Props,
    props_b : Props,
    friction : F64,
    restitution : F64,
    points : List SolverPoint
}

pub instance Copy PreparedManifold {
    def copy (m : PreparedManifold) : Pair PreparedManifold PreparedManifold := Pair.pair m m
}

pub struct Prepared {
    items : List PreparedManifold
}

pub instance Copy Prepared {
    def copy (p : Prepared) : Pair Prepared Prepared := Pair.pair p p
}

pub def prepared_items (p : Prepared) : List PreparedManifold := p.items

pub def prepared_len (p : Prepared) : I64 := List.length p.items

pub def prepared_normal (m : PreparedManifold) : Vec3 := m.normal

pub def prepared_point_count (m : PreparedManifold) : I64 := List.length m.points

// ── Effective mass ──────────────────────────────────────────────────

/// `n . [ (I^-1 (r x n)) x r ]`: the angular part of the effective inverse
/// mass.
def angular_term (rot : Quat) (inv_i : Vec3) (r : Vec3) (n : Vec3) : F64 :=
    let w : Vec3 := apply_inv_inertia rot inv_i (v3_cross r n) in
    v3_dot n (v3_cross w r)

def effective_mass_rot (rot_a : Quat) (ia : Vec3) (rot_b : Quat) (ib : Vec3)
    (ma : F64) (mb : F64) (r_a : Vec3) (r_b : Vec3) (n : Vec3) : F64 :=
    let k : F64 := ma + mb + angular_term rot_a ia r_a n + angular_term rot_b ib r_b n in
    if k > 0.000000000001 then 1.0 / k else 0.0

def effective_mass (pa : Props) (pb : Props) (r_a : Vec3) (r_b : Vec3) (n : Vec3) : F64 :=
    effective_mass_rot pa.rotation pa.inv_inertia pb.rotation pb.inv_inertia
                      pa.inv_mass pb.inv_mass r_a r_b n

def tangent_basis (n : Vec3) : Pair Vec3 Vec3 :=
    let a : Vec3 := v3_normalize n in
    let ax : F64 := f64_abs a.x in
    let ay : F64 := f64_abs a.y in
    let az : F64 := f64_abs a.z in
    let other : Vec3 :=
        if ax <= ay && ax <= az then vec3 1.0 0.0 0.0
        else if ay <= az then vec3 0.0 1.0 0.0
        else vec3 0.0 0.0 1.0 in
    let t1 : Vec3 := v3_normalize (v3_cross a other) in
    let t2 : Vec3 := v3_cross a t1 in
    Pair.pair t1 t2

def rel_velocity_at (states : BodyStates) (a : Entity) (b : Entity) (r_a : Vec3) (r_b : Vec3)
    : Vec3 :=
    v3_sub (point_velocity states b r_b) (point_velocity states a r_a)

// ── Prepare ─────────────────────────────────────────────────────────

#[terminating]
def prepare_points_go
    (states : BodyStates) (a : Entity) (b : Entity)
    (pa : Props) (pb : Props) (normal : Vec3) (t1 : Vec3) (t2 : Vec3)
    (pts : List ContactPoint) (acc : List SolverPoint) : List SolverPoint :=
    match pts {
        List.empty => List.reverse acc,
        List.cons cp rest =>
            let la : Vec3 := contact_local_a cp in
            let lb : Vec3 := contact_local_b cp in
            let r_a : Vec3 := v3_sub (pose_point (pose_new pa.position pa.rotation) la) pa.position in
            let r_b : Vec3 := v3_sub (pose_point (pose_new pb.position pb.rotation) lb) pb.position in
            let rel : Vec3 := rel_velocity_at states a b r_a r_b in
            let sp : SolverPoint :=
                { local_a := la, local_b := lb, r_a := r_a, r_b := r_b,
                  depth := contact_point_depth cp,
                  normal_impulse := contact_normal_impulse cp,
                  tangent1_impulse := contact_tangent1_impulse cp,
                  tangent2_impulse := contact_tangent2_impulse cp,
                  normal_mass := effective_mass pa pb r_a r_b normal,
                  tangent1_mass := effective_mass pa pb r_a r_b t1,
                  tangent2_mass := effective_mass pa pb r_a r_b t2,
                  vn0 := v3_dot rel normal
                  : SolverPoint } in
            prepare_points_go states a b pa pb normal t1 t2 rest (List.cons sp acc)
    }

def prepare_one (states : BodyStates) (m : Manifold) : PreparedManifold :=
    let a : Entity := manifold_a m in
    let b : Entity := manifold_b m in
    let xa : Pose := manifold_pose_a m in
    let xb : Pose := manifold_pose_b m in
    let pa : Props := props_of states a xa in
    let pb : Props := props_of states b xb in
    let n : Vec3 := manifold_normal m in
    match tangent_basis n {
        Pair.pair t10 t20 =>
            let t1 : Vec3 := t10 in
            let t2 : Vec3 := t20 in
            let points : List SolverPoint :=
                prepare_points_go states a b pa pb n t1 t2 (manifold_points m) [] in
            { a := a, b := b, pose_a := xa, pose_b := xb, normal := n,
              tangent1 := t1, tangent2 := t2, props_a := pa, props_b := pb,
              friction := f64_sqrt (f64_max 0.0 (pa.friction * pb.friction)),
              restitution := f64_max pa.restitution pb.restitution,
              points := points
              : PreparedManifold }
    }

pub def prepare (states : BodyStates) (ms : Manifolds) : Prepared :=
    { items := List.map (fn (m : Manifold) => prepare_one states m) (manifolds_items ms) : Prepared }

// ── Applying impulses to bodies ─────────────────────────────────────

def add_impulse_go
    (e : Entity) (dv : Vec3) (dw : Vec3) (xs : List BodyState) : List BodyState :=
    match xs {
        List.empty => [],
        List.cons st rest =>
            let se : Entity := state_entity st in
            if se.id == e.id && se.generation == e.generation
            then
                let b : RigidBody := state_body st in
                let v : Vec3 := v3_add (body_linear_velocity b) dv in
                let w : Vec3 := v3_add (body_angular_velocity b) dw in
                List.cons (state_with_body st
                            (body_with_angular_velocity (body_with_velocity b v) w)) rest
            else List.cons st (add_impulse_go e dv dw rest)
    }

pub def add_impulse (states : BodyStates) (e : Entity) (dv : Vec3) (dw : Vec3) : BodyStates :=
    { items := add_impulse_go e dv dw (body_states_items states) : BodyStates }

/// Apply `+j` to B and `-j` to A, with the corresponding angular impulses.
def apply_pair_e (states : BodyStates) (a : Entity) (b : Entity) (pa : Props) (pb : Props)
    (j : Vec3) (r_a : Vec3) (r_b : Vec3) : BodyStates :=
    let ja : Vec3 := v3_scale j (0.0 - 1.0) in
    let dva : Vec3 := v3_scale ja pa.inv_mass in
    let dwa : Vec3 := apply_inv_inertia pa.rotation pa.inv_inertia (v3_cross r_a ja) in
    let dvb : Vec3 := v3_scale j pb.inv_mass in
    let dwb : Vec3 := apply_inv_inertia pb.rotation pb.inv_inertia (v3_cross r_b j) in
    let s1 : BodyStates := add_impulse states a dva dwa in
    add_impulse s1 b dvb dwb

// ── Velocity solver ─────────────────────────────────────────────────

/// Solve one point's normal and friction impulses, updating `states` and the
/// point's accumulators.
def solve_point (states : BodyStates) (pm : PreparedManifold) (p : SolverPoint)
    : Pair BodyStates SolverPoint :=
    let pa : Props := pm.props_a in
    let pb : Props := pm.props_b in
    let n : Vec3 := pm.normal in
    let r_a : Vec3 := p.r_a in
    let r_b : Vec3 := p.r_b in
    let rel : Vec3 := rel_velocity_at states pm.a pm.b r_a r_b in
    let vn : F64 := v3_dot rel n in
    let target : F64 :=
        if p.vn0 < 0.0 - restitution_threshold then 0.0 - pm.restitution * p.vn0 else 0.0 in
    let raw : F64 := (target - vn) * p.normal_mass in
    let new_n : F64 := f64_max 0.0 (p.normal_impulse + raw) in
    let d_n : F64 := new_n - p.normal_impulse in
    let s1 : BodyStates := apply_pair_e states pm.a pm.b pa pb (v3_scale n d_n) r_a r_b in
    // Friction uses the just-updated normal impulse as its cone bound.
    let rel2 : Vec3 := rel_velocity_at s1 pm.a pm.b r_a r_b in
    let max_f : F64 := pm.friction * new_n in
    let vt1 : F64 := v3_dot rel2 pm.tangent1 in
    let raw1 : F64 := (0.0 - vt1) * p.tangent1_mass in
    let new_t1 : F64 := f64_clamp (0.0 - max_f) max_f (p.tangent1_impulse + raw1) in
    let d1 : F64 := new_t1 - p.tangent1_impulse in
    let vt2 : F64 := v3_dot rel2 pm.tangent2 in
    let raw2 : F64 := (0.0 - vt2) * p.tangent2_mass in
    let new_t2 : F64 := f64_clamp (0.0 - max_f) max_f (p.tangent2_impulse + raw2) in
    let d2 : F64 := new_t2 - p.tangent2_impulse in
    let j : Vec3 := v3_add (v3_scale pm.tangent1 d1) (v3_scale pm.tangent2 d2) in
    let s2 : BodyStates := apply_pair_e s1 pm.a pm.b pa pb j r_a r_b in
    let np : SolverPoint :=
        { p with normal_impulse := new_n, tangent1_impulse := new_t1, tangent2_impulse := new_t2 } in
    Pair.pair s2 np

#[terminating ps]
def solve_points_go (states : BodyStates) (pm : PreparedManifold) (ps : List SolverPoint)
    (acc : List SolverPoint) : Pair BodyStates (List SolverPoint) :=
    match ps {
        List.empty => Pair.pair states (List.reverse acc),
        List.cons p rest =>
            match solve_point states pm p {
                Pair.pair s1 np => solve_points_go s1 pm rest (List.cons np acc)
            }
    }

def solve_manifold_once (states : BodyStates) (pm : PreparedManifold)
    : Pair BodyStates PreparedManifold :=
    match solve_points_go states pm pm.points [] {
        Pair.pair s1 pts => Pair.pair s1 { pm with points := pts }
    }

#[terminating pms]
def solve_list_once (states : BodyStates) (pms : List PreparedManifold)
    (acc : List PreparedManifold) : Pair BodyStates (List PreparedManifold) :=
    match pms {
        List.empty => Pair.pair states (List.reverse acc),
        List.cons pm rest =>
            match solve_manifold_once states pm {
                Pair.pair s1 pm1 => solve_list_once s1 rest (List.cons pm1 acc)
            }
    }

#[terminating ps]
def warm_points_go (states : BodyStates) (pm : PreparedManifold) (ps : List SolverPoint)
    : BodyStates :=
    match ps {
        List.empty => states,
        List.cons p rest =>
            let j : Vec3 := v3_add (v3_scale pm.normal p.normal_impulse)
                                  (v3_add (v3_scale pm.tangent1 p.tangent1_impulse)
                                          (v3_scale pm.tangent2 p.tangent2_impulse)) in
            warm_points_go (apply_pair_e states pm.a pm.b pm.props_a pm.props_b j p.r_a p.r_b) pm rest
    }

#[terminating pms]
def warm_start_go (states : BodyStates) (pms : List PreparedManifold) : BodyStates :=
    match pms {
        List.empty => states,
        List.cons pm rest => warm_start_go (warm_points_go states pm pm.points) rest
    }

#[partial]
def solve_iterations_go (states : BodyStates) (ps : Prepared) (left : I64)
    : Pair BodyStates Prepared :=
    if left < 1
    then Pair.pair states ps
    else
        match solve_list_once states ps.items [] {
            Pair.pair s1 items1 =>
                solve_iterations_go s1 { items := items1 : Prepared } (left - 1)
        }

/// Run `iterations` velocity iterations over every prepared manifold, after
/// applying last step's impulses (warm starting).
pub def solve_velocity (states : BodyStates) (ps : Prepared) (iterations : I64)
    : Pair BodyStates Prepared :=
    let warmed : BodyStates := warm_start_go states ps.items in
    solve_iterations_go warmed ps iterations

// ── Position solver (NGS / split impulse) ───────────────────────────

def current_pose (states : BodyStates) (e : Entity) (fallback : Pose) : Pair Vec3 Quat :=
    match state_find e (body_states_items states) {
        Option.none => Pair.pair (pose_pos fallback) quat_identity,
        Option.some s0 =>
            let st : BodyState := s0 in
            Pair.pair (state_position st) (state_rotation st)
    }

def world_anchor (pos : Vec3) (rot : Quat) (local : Vec3) : Vec3 :=
    v3_add pos (quat_rotate rot local)

/// The position impulse for a (negative) separation: `beta` of the
/// penetration beyond the slop, clamped, scaled by the effective mass.
def positional_lambda (sep : F64) (mass : F64) : F64 :=
    if sep < 0.0 - position_slop
    then
        let pen : F64 := (0.0 - sep) - position_slop in
        let corr : F64 := f64_min max_position_correction (position_beta * pen) in
        corr * mass
    else 0.0

def add_position_go (e : Entity) (dp : Vec3) (dw : Vec3) (xs : List BodyState) : List BodyState :=
    match xs {
        List.empty => [],
        List.cons st rest =>
            let se : Entity := state_entity st in
            if se.id == e.id && se.generation == e.generation
            then
                let p : Vec3 := v3_add (state_position st) dp in
                let q : Quat := quat_integrate (state_rotation st) dw 1.0 in
                List.cons (state_with_position_rotation st p q) rest
            else List.cons st (add_position_go e dp dw rest)
    }

pub def add_position (states : BodyStates) (e : Entity) (dp : Vec3) (dw : Vec3) : BodyStates :=
    { items := add_position_go e dp dw (body_states_items states) : BodyStates }

#[terminating ps]
def solve_position_points_go (states : BodyStates) (pm : PreparedManifold)
    (ps : List SolverPoint) : BodyStates :=
    match ps {
        List.empty => states,
        List.cons p rest =>
            match current_pose states pm.a pm.pose_a {
                Pair.pair posa0 rota0 =>
                    let posa : Vec3 := posa0 in
                    let rota : Quat := rota0 in
                    match current_pose states pm.b pm.pose_b {
                        Pair.pair posb0 rotb0 =>
                            let posb : Vec3 := posb0 in
                            let rotb : Quat := rotb0 in
                            let pa : Vec3 := world_anchor posa rota p.local_a in
                            let pb : Vec3 := world_anchor posb rotb p.local_b in
                            let r_a : Vec3 := v3_sub pa posa in
                            let r_b : Vec3 := v3_sub pb posb in
                            let sep : F64 := v3_dot (v3_sub pb pa) pm.normal in
                            let k : F64 :=
                                effective_mass_rot rota pm.props_a.inv_inertia
                                                   rotb pm.props_b.inv_inertia
                                                   pm.props_a.inv_mass pm.props_b.inv_mass
                                                   r_a r_b pm.normal in
                            let lambda : F64 := positional_lambda sep k in
                            let j : Vec3 := v3_scale pm.normal lambda in
                            let ja : Vec3 := v3_scale j (0.0 - 1.0) in
                            let dpa : Vec3 := v3_scale ja pm.props_a.inv_mass in
                            let dwa : Vec3 := apply_inv_inertia rota pm.props_a.inv_inertia (v3_cross r_a ja) in
                            let dpb : Vec3 := v3_scale j pm.props_b.inv_mass in
                            let dwb : Vec3 := apply_inv_inertia rotb pm.props_b.inv_inertia (v3_cross r_b j) in
                            let s1 : BodyStates := add_position states pm.a dpa dwa in
                            let s2 : BodyStates := add_position s1 pm.b dpb dwb in
                            solve_position_points_go s2 pm rest
                    }
            }
    }

#[terminating pms]
def solve_position_list_go (states : BodyStates) (pms : List PreparedManifold) : BodyStates :=
    match pms {
        List.empty => states,
        List.cons pm rest =>
            let s1 : BodyStates := solve_position_points_go states pm pm.points in
            solve_position_list_go s1 rest
    }

#[partial]
def solve_position_iterations_go (states : BodyStates) (ps : Prepared) (left : I64) : BodyStates :=
    if left < 1 then states
    else solve_position_iterations_go (solve_position_list_go states ps.items) ps (left - 1)

/// Push poses out of penetration without touching velocities.
pub def solve_position (states : BodyStates) (ps : Prepared) (iterations : I64) : BodyStates :=
    solve_position_iterations_go states ps iterations

// ── Persisting impulses ─────────────────────────────────────────────

def back_point (p : SolverPoint) : ContactPoint :=
    let c : ContactPoint := contact_new p.local_a p.local_b p.depth in
    { c with normal_impulse := p.normal_impulse,
             tangent1_impulse := p.tangent1_impulse,
             tangent2_impulse := p.tangent2_impulse }

def back_manifold (pm : PreparedManifold) : Manifold :=
    manifold_new pm.a pm.b pm.pose_a pm.pose_b pm.normal (List.map back_point pm.points)

/// The manifold table to persist after solving.
pub def manifolds_of_prepared (ps : Prepared) : Manifolds :=
    { items := List.map back_manifold ps.items : Manifolds }
