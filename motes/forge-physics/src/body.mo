// forge-physics: rigid bodies.
//
// A body keeps the solver state (mass properties, velocities, material and
// sleep state); its pose lives in the entity's `NodeTransform`. Mass and diagonal
// inertia are derived from the collider's shape and a density, so a game can
// attach physics to an entity that already has a `Collider`.
//
// `RigidBody` is `Copy`: every field is an `F64`, a `Vec3` or a `Bool`, and
// solver passes read the same body from several directions.

use std::derive {}
use init::copy {Copy}
use forge_core::ecs {World, Entity, Spawned, spawn, insert_component, get_component_named}
use forge_core::query {query_entities}
use forge_math {
    Vec3, vec3, v3_zero, v3_one, v3_add, v3_sub, v3_scale, v3_dot, v3_cross,
    v3_length, f64_abs, f64_max, f64_min, f64_pi,
    Quat, quat, quat_mul, quat_normalize, quat_rotate, quat_rotate_inv
}
use forge_scene {
    NodeTransform, transform_identity, transform_from_translation, spawn_transform,
    entity_transform, transform_name
}
use forge_collide {
    Shape, Collider, collider_shape, shape_is_plane, set_collider, entity_collider
}

// ── Kinds ───────────────────────────────────────────────────────────

/// How a body responds to forces and contacts.
pub type BodyKind {
    dynamic_body,
    kinematic_body,
    static_body
}

pub instance Copy BodyKind {
    def copy (k : BodyKind) : Pair BodyKind BodyKind := Pair.pair k k
}

pub def body_kind_is_dynamic (k : BodyKind) : Bool :=
    match k { BodyKind.dynamic_body => true, _ => false }

pub def body_kind_is_kinematic (k : BodyKind) : Bool :=
    match k { BodyKind.kinematic_body => true, _ => false }

pub def body_kind_is_static (k : BodyKind) : Bool :=
    match k { BodyKind.static_body => true, _ => false }

// ── The body ────────────────────────────────────────────────────────

/// A rigid body. `inv_mass` and `inv_inertia` (LOCAL diagonal) are 0 for a
/// static body, so the same solver formulas work for every kind.
#[derive Copy Clone]
pub struct RigidBody {
    kind : BodyKind,
    inv_mass : F64,
    inv_inertia : Vec3,
    linear_velocity : Vec3,
    angular_velocity : Vec3,
    restitution : F64,
    friction : F64,
    linear_damping : F64,
    angular_damping : F64,
    gravity_scale : F64,
    sleeping : Bool,
    sleep_time : F64
}

pub def body_new (kind : BodyKind) : RigidBody :=
    let dynamic : Bool := body_kind_is_dynamic kind in
    { kind := kind,
      inv_mass := if dynamic then 1.0 else 0.0,
      inv_inertia := if dynamic then vec3 1.0 1.0 1.0 else v3_zero,
      linear_velocity := v3_zero,
      angular_velocity := v3_zero,
      restitution := 0.0,
      friction := 0.5,
      linear_damping := 0.0,
      angular_damping := 0.0,
      gravity_scale := 1.0,
      sleeping := false,
      sleep_time := 0.0
      : RigidBody }

pub def body_static : RigidBody := body_new BodyKind.static_body

pub def body_kinematic : RigidBody := body_new BodyKind.kinematic_body

/// A dynamic body with a mass and a diagonal LOCAL inertia tensor (all
/// entries positive).
pub def body_dynamic (mass : F64) (inertia : Vec3) : RigidBody :=
    let im : F64 := if mass > 0.0 then 1.0 / mass else 0.0 in
    { kind := BodyKind.dynamic_body,
      inv_mass := im,
      inv_inertia := vec3 (inv_or_zero inertia.x) (inv_or_zero inertia.y) (inv_or_zero inertia.z),
      linear_velocity := v3_zero,
      angular_velocity := v3_zero,
      restitution := 0.0,
      friction := 0.5,
      linear_damping := 0.0,
      angular_damping := 0.0,
      gravity_scale := 1.0,
      sleeping := false,
      sleep_time := 0.0
      : RigidBody }

def inv_or_zero (x : F64) : F64 := if x > 0.0 then 1.0 / x else 0.0

// ── Accessors ───────────────────────────────────────────────────────

pub def body_kind (b : RigidBody) : BodyKind := b.kind

pub def body_inv_mass (b : RigidBody) : F64 := b.inv_mass

pub def body_inv_inertia (b : RigidBody) : Vec3 := b.inv_inertia

pub def body_linear_velocity (b : RigidBody) : Vec3 := b.linear_velocity

pub def body_angular_velocity (b : RigidBody) : Vec3 := b.angular_velocity

pub def body_restitution (b : RigidBody) : F64 := b.restitution

pub def body_friction (b : RigidBody) : F64 := b.friction

pub def body_linear_damping (b : RigidBody) : F64 := b.linear_damping

pub def body_angular_damping (b : RigidBody) : F64 := b.angular_damping

pub def body_gravity_scale (b : RigidBody) : F64 := b.gravity_scale

pub def body_sleeping (b : RigidBody) : Bool := b.sleeping

pub def body_sleep_time (b : RigidBody) : F64 := b.sleep_time

pub def body_with_velocity (b : RigidBody) (v : Vec3) : RigidBody :=
    { b with linear_velocity := v }

pub def body_with_angular_velocity (b : RigidBody) (w : Vec3) : RigidBody :=
    { b with angular_velocity := w }

pub def body_with_restitution (b : RigidBody) (e : F64) : RigidBody :=
    { b with restitution := e }

pub def body_with_friction (b : RigidBody) (mu : F64) : RigidBody :=
    { b with friction := mu }

pub def body_with_damping (b : RigidBody) (linear : F64) (angular : F64) : RigidBody :=
    { b with linear_damping := linear, angular_damping := angular }

pub def body_with_gravity_scale (b : RigidBody) (s : F64) : RigidBody :=
    { b with gravity_scale := s }

pub def body_with_sleeping (b : RigidBody) (s : Bool) : RigidBody :=
    { b with sleeping := s, sleep_time := if s then b.sleep_time else 0.0 }

pub def body_with_sleep_time (b : RigidBody) (t : F64) : RigidBody :=
    { b with sleep_time := t }

/// Wake a body (keeps its velocities).
pub def body_wake (b : RigidBody) : RigidBody :=
    { b with sleeping := false, sleep_time := 0.0 }

// ── Mass properties from a shape ────────────────────────────────────

/// The default density for `body_from_collider` (water-like, 1 kg/m^3 is
/// too light for a game; a solid 1 m box then weighs 1000 kg at 1000).
pub def default_density : F64 := 1.0

def safe_half (h : Vec3) : Vec3 :=
    vec3 (f64_max 0.000001 h.x) (f64_max 0.000001 h.y) (f64_max 0.000001 h.z)

/// Mass and diagonal inertia of a solid box with half-extents `h`.
pub def box_mass_properties (density : F64) (h0 : Vec3) : Pair F64 Vec3 :=
    let h : Vec3 := safe_half h0 in
    let mass : F64 := density * 8.0 * h.x * h.y * h.z in
    let k : F64 := mass / 3.0 in
    Pair.pair mass (vec3 (k * (h.y * h.y + h.z * h.z))
                         (k * (h.x * h.x + h.z * h.z))
                         (k * (h.x * h.x + h.y * h.y)))

/// Mass and diagonal inertia of a solid sphere.
pub def sphere_mass_properties (density : F64) (r : F64) : Pair F64 Vec3 :=
    let mass : F64 := density * (4.0 / 3.0) * f64_pi * r * r * r in
    let i : F64 := (2.0 / 5.0) * mass * r * r in
    Pair.pair mass (vec3 i i i)

/// Mass and diagonal inertia of a capsule (a solid cylinder with sphere
/// caps), an approximation that is exact for the cylinder and close for the
/// caps; a capsule's axis is local y.
pub def capsule_mass_properties (density : F64) (r : F64) (hh : F64) : Pair F64 Vec3 :=
    let cyl_h : F64 := 2.0 * hh in
    let vol : F64 := f64_pi * r * r * cyl_h + (4.0 / 3.0) * f64_pi * r * r * r in
    let mass : F64 := density * vol in
    let full_h : F64 := cyl_h + 2.0 * r in
    let side : F64 := mass * (3.0 * r * r + full_h * full_h) / 12.0 in
    let axial : F64 := 0.5 * mass * r * r in
    Pair.pair mass (vec3 side axial side)

#[terminating ps]
def physics_hull_bounds (lo : Vec3) (hi : Vec3) (ps : List Vec3) : Pair Vec3 Vec3 :=
    match ps {
        List.empty => Pair.pair lo hi,
        List.cons p rest =>
            physics_hull_bounds (vec3 (f64_min lo.x p.x) (f64_min lo.y p.y) (f64_min lo.z p.z))
                        (vec3 (f64_max hi.x p.x) (f64_max hi.y p.y) (f64_max hi.z p.z))
                        rest
    }

/// Half-extents of a hull's local AABB (the mass approximation for a convex
/// shape).
def hull_half (ps : List Vec3) : Vec3 :=
    match physics_hull_bounds (vec3 1000000000.0 1000000000.0 1000000000.0)
                      (vec3 (0.0 - 1000000000.0) (0.0 - 1000000000.0) (0.0 - 1000000000.0))
                      ps {
        Pair.pair lo hi => v3_scale (v3_sub hi lo) 0.5
    }

/// A dynamic body derived from a collider's shape and a density. A plane is
/// static (it has no finite mass); the other shapes use their exact box /
/// sphere / capsule formulas, and a hull its local AABB.
pub def body_from_collider (c : Collider) (density : F64) : RigidBody :=
    let s : Shape := collider_shape c in
    let d : F64 := if density > 0.0 then density else default_density in
    match s {
        Shape.plane_shape _ _ => body_new BodyKind.static_body,
        Shape.box_shape h =>
            match box_mass_properties d h {
                Pair.pair m i => body_dynamic m i
            },
        Shape.sphere_shape r =>
            match sphere_mass_properties d r {
                Pair.pair m i => body_dynamic m i
            },
        Shape.capsule_shape r hh =>
            match capsule_mass_properties d r hh {
                Pair.pair m i => body_dynamic m i
            },
        Shape.convex_shape ps =>
            match box_mass_properties d (hull_half ps) {
                Pair.pair m i => body_dynamic m i
            }
    }

// ── Component ───────────────────────────────────────────────────────

pub def body_name : String := "forge.physics.body"

pub def prev_pose_name : String := "forge.physics.prev_pose"

def as_body (v : Any) : RigidBody :=
    match v { Any.any x => let b : RigidBody := x in b }

def as_transform (v : Any) : NodeTransform :=
    match v { Any.any x => let t : NodeTransform := x in t }

/// An entity's body, if it has one.
pub def entity_body (world : World) (e : Entity) : Option RigidBody :=
    match get_component_named world e body_name {
        Option.some v => Option.some (as_body v),
        Option.none => Option.none
    }

pub def set_body (world : World) (e : Entity) (b : RigidBody) : World :=
    insert_component world e body_name (Any.any b)

/// The pose a body had at the start of the last fixed step (render
/// interpolation).
pub def entity_prev_transform (world : World) (e : Entity) : Option NodeTransform :=
    match get_component_named world e prev_pose_name {
        Option.some v => Option.some (as_transform v),
        Option.none => Option.none
    }

pub def set_prev_transform (world : World) (e : Entity) (t : NodeTransform) : World :=
    insert_component world e prev_pose_name (Any.any t)

/// Spawn an entity with a transform and a body (no collider).
pub def spawn_rigid_body (world : World) (t : NodeTransform) (b : RigidBody) : Spawned :=
    let s : Spawned := spawn_transform world t in
    let w : World := set_body s.world s.entity b in
    let w2 : World := set_prev_transform w s.entity t in
    { world := w2, entity := s.entity : Spawned }

/// Spawn an entity with a transform, a collider and a body derived from the
/// collider's shape and `density`.
pub def spawn_body (world : World) (t : NodeTransform) (c : Collider) (density : F64) : Spawned :=
    let b : RigidBody := body_from_collider c density in
    let s : Spawned := spawn_rigid_body world t b in
    let w : World := set_collider s.world s.entity c in
    { world := w, entity := s.entity : Spawned }

/// Spawn a static level collider (a plane, a wall) — a body is not needed,
/// but giving it one keeps the solver's body lookup uniform.
pub def spawn_static_collider (world : World) (t : NodeTransform) (c : Collider) : Spawned :=
    let s : Spawned := spawn_rigid_body world t body_static in
    let w : World := set_collider s.world s.entity c in
    { world := w, entity := s.entity : Spawned }

// ── Body state, gathered for a step ─────────────────────────────────
//
// Physics reads every body's pose and velocities once per step and threads
// the list through the phases. Wrapping the list in an identity-`Copy` struct
// lets each phase read it (the `Scene` pattern in forge-collide).

/// One body's state at the start of the step. `Copy`.
#[derive Copy Clone]
pub struct BodyState {
    entity : Entity,
    body : RigidBody,
    transform : NodeTransform,
    prev : NodeTransform
}

pub def state_entity (s : BodyState) : Entity := s.entity

pub def state_body (s : BodyState) : RigidBody := s.body

pub def state_transform (s : BodyState) : NodeTransform := s.transform

pub def state_prev (s : BodyState) : NodeTransform := s.prev

pub def state_position (s : BodyState) : Vec3 := s.transform.translation

pub def state_rotation (s : BodyState) : Quat := s.transform.rotation

pub def state_with_body (s : BodyState) (b : RigidBody) : BodyState :=
    { s with body := b }

pub def state_with_transform (s : BodyState) (t : NodeTransform) : BodyState :=
    { s with transform := t }

pub def state_with_position_rotation (s : BodyState) (p : Vec3) (q : Quat) : BodyState :=
    { s with transform := { s.transform with translation := p, rotation := q } }

/// A gathered list of body states. Identity `Copy`: every phase reads it.
pub struct BodyStates {
    items : List BodyState
}

pub instance Copy BodyStates {
    def copy (s : BodyStates) : Pair BodyStates BodyStates := Pair.pair s s
}

pub def body_states_items (s : BodyStates) : List BodyState := s.items

pub def body_states_len (s : BodyStates) : I64 := List.length s.items

#[terminating]
def gather_go (world : World) (es : List Entity) (acc : List BodyState) : List BodyState :=
    match es {
        List.empty => List.reverse acc,
        List.cons e rest =>
            match entity_body world e {
                Option.some b =>
                    match entity_transform world e {
                        Option.some t0 =>
                            let t : NodeTransform := t0 in
                            let st : BodyState :=
                                { entity := e, body := b, transform := t, prev := t : BodyState } in
                            gather_go world rest (List.cons st acc),
                        Option.none => gather_go world rest acc
                    },
                Option.none => gather_go world rest acc
            }
    }

/// Every entity carrying both a `RigidBody` and a `NodeTransform`.
pub def body_states (world : World) : BodyStates :=
    { items := gather_go world (query_entities world [body_name, transform_name] []) [] : BodyStates }

/// Find a state by entity.
#[terminating]
pub def state_find (e : Entity) (xs : List BodyState) : Option BodyState :=
    match xs {
        List.empty => Option.none,
        List.cons x rest =>
            if x.entity.id == e.id && x.entity.generation == e.generation
            then Option.some x
            else state_find e rest
    }

/// Replace the state for `e`; leaves the list untouched when `e` is absent.
#[terminating]
def state_replace_go (e : Entity) (ns : BodyState) (xs : List BodyState) : List BodyState :=
    match xs {
        List.empty => [],
        List.cons x rest =>
            if x.entity.id == e.id && x.entity.generation == e.generation
            then List.cons ns rest
            else List.cons x (state_replace_go e ns rest)
    }

pub def state_replace (e : Entity) (ns : BodyState) (xs : List BodyState) : List BodyState :=
    state_replace_go e ns xs

// ── Quaternion integration ──────────────────────────────────────────

pub def quat_integrate (q : Quat) (w : Vec3) (dt : F64) : Quat :=
    let wq : Quat := quat w.x w.y w.z 0.0 in
    let dq : Quat := quat_mul wq q in
    let half : F64 := 0.5 * dt in
    quat_normalize (quat (q.x + dq.x * half) (q.y + dq.y * half)
                         (q.z + dq.z * half) (q.w + dq.w * half))

/// `R diag(inv_i) R^T v`: the world-space inverse inertia applied to `v`.
pub def apply_inv_inertia (rotation : Quat) (inv_i : Vec3) (v : Vec3) : Vec3 :=
    let local : Vec3 := quat_rotate_inv rotation v in
    let scaled : Vec3 := vec3 (inv_i.x * local.x) (inv_i.y * local.y) (inv_i.z * local.z) in
    quat_rotate rotation scaled
