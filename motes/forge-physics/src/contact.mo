// forge-physics: contact manifolds.
//
// The broad and narrow phase are forge-collide's. This module turns each
// touching pair into a MANIFOLD (one or more contact points) and persists it
// by entity pair, so the solver can warm start from last step's impulses.
//
// forge-collide's narrow phase returns one point (the deepest). That is
// enough for spheres and capsules, but a box resting on a plane or on another
// box needs the whole face: one corner point would torque it over. So
// box/plane and box/box pairs get a clipped face manifold here:
//
//   * plane/solid: the solid box's face corners below the plane;
//   * box/box: the incident face clipped against the reference face's side
//     planes (Sutherland-Hodgman), the reference face chosen by the SAT
//     normal.
//
// Every other pair keeps the single narrow-phase point.

use std::derive {}
use init::copy {Copy}
use forge_core::ecs {World, Entity, Spawned, spawn, insert_component, get_component_named}
use forge_core::query {query_entities}
use forge_math {
    Vec3, vec3, v3_zero, v3_add, v3_sub, v3_scale, v3_dot, v3_cross, v3_normalize,
    f64_abs
}
use forge_collide {
    Shape, Pose, pose_pos, pose_point, pose_inv_point, pose_dir, plane_world,
    Collider, Entry, Scene, entry_entity, entry_shape, entry_pose, entry_is_trigger,
    Candidate, candidate_a, candidate_b, collision_scene, broad_phase,
    Proximity, proximity, prox_distance, prox_normal, prox_pa, prox_pb
}
use lib::body {
    RigidBody, entity_body, body_kind_is_dynamic, body_kind_is_kinematic, body_kind
}

// ── Contact points ──────────────────────────────────────────────────

/// One contact: anchors in each collider's local frame (for position
/// correction), the build-time depth, and the accumulated impulses the
/// solver carries across steps (warm starting). `Copy`.
#[derive Copy Clone]
pub struct ContactPoint {
    local_a : Vec3,
    local_b : Vec3,
    depth : F64,
    normal_impulse : F64,
    tangent1_impulse : F64,
    tangent2_impulse : F64
}

pub def contact_local_a (p : ContactPoint) : Vec3 := p.local_a

pub def contact_local_b (p : ContactPoint) : Vec3 := p.local_b

pub def contact_point_depth (p : ContactPoint) : F64 := p.depth

pub def contact_normal_impulse (p : ContactPoint) : F64 := p.normal_impulse

pub def contact_tangent1_impulse (p : ContactPoint) : F64 := p.tangent1_impulse

pub def contact_tangent2_impulse (p : ContactPoint) : F64 := p.tangent2_impulse

pub def contact_with_impulses (p : ContactPoint) (n1 : F64) (t1 : F64) (t2 : F64) : ContactPoint :=
    { p with normal_impulse := n1, tangent1_impulse := t1, tangent2_impulse := t2 }

pub def contact_new (la : Vec3) (lb : Vec3) (depth : F64) : ContactPoint :=
    { local_a := la, local_b := lb, depth := depth,
      normal_impulse := 0.0, tangent1_impulse := 0.0, tangent2_impulse := 0.0 : ContactPoint }

def contact_without_impulses (p : ContactPoint) : ContactPoint :=
    contact_with_impulses p 0.0 0.0 0.0

// ── Manifolds ───────────────────────────────────────────────────────

/// A touching pair, with the normal pointing from A to B and the poses its
/// points were built from. `Copy` (identity: it carries a list).
pub struct Manifold {
    a : Entity,
    b : Entity,
    pose_a : Pose,
    pose_b : Pose,
    normal : Vec3,
    points : List ContactPoint
}

pub instance Copy Manifold {
    def copy (m : Manifold) : Pair Manifold Manifold := Pair.pair m m
}

pub def manifold_a (m : Manifold) : Entity := m.a

pub def manifold_b (m : Manifold) : Entity := m.b

pub def manifold_pose_a (m : Manifold) : Pose := m.pose_a

pub def manifold_pose_b (m : Manifold) : Pose := m.pose_b

pub def manifold_normal (m : Manifold) : Vec3 := m.normal

pub def manifold_points (m : Manifold) : List ContactPoint := m.points

pub def manifold_point_count (m : Manifold) : I64 := List.length m.points

/// Build a manifold (used by tests and the builder).
pub def manifold_new (a : Entity) (b : Entity) (xa : Pose) (xb : Pose) (n : Vec3)
    (points : List ContactPoint) : Manifold :=
    { a := a, b := b, pose_a := xa, pose_b := xb, normal := n, points := points : Manifold }

/// All manifolds of a step. Identity `Copy` (a list).
pub struct Manifolds {
    items : List Manifold
}

pub instance Copy Manifolds {
    def copy (s : Manifolds) : Pair Manifolds Manifolds := Pair.pair s s
}

pub def manifolds_items (s : Manifolds) : List Manifold := s.items

pub def manifolds_len (s : Manifolds) : I64 := List.length s.items

pub def empty_manifolds : Manifolds := { items := [] : Manifolds }

pub def manifolds_name : String := "forge.physics.manifolds"

def as_manifolds (v : Any) : Manifolds :=
    match v { Any.any x => let m : Manifolds := x in m }

pub def world_manifolds (world : World) : Manifolds :=
    match List.first (query_entities world [manifolds_name] []) {
        Option.some e =>
            match get_component_named world e manifolds_name {
                Option.some v => as_manifolds v,
                Option.none => empty_manifolds
            },
        Option.none => empty_manifolds
    }

pub def world_set_manifolds (world : World) (m : Manifolds) : World :=
    match List.first (query_entities world [manifolds_name] []) {
        Option.some e => insert_component world e manifolds_name (Any.any m),
        Option.none =>
            let s : Spawned := spawn world [Pair.pair manifolds_name (Any.any m)] in
            s.world
    }

#[terminating]
def find_go (a : Entity) (b : Entity) (xs : List Manifold) : Option Manifold :=
    match xs {
        List.empty => Option.none,
        List.cons m rest =>
            if m.a.id == a.id && m.a.generation == a.generation
                && m.b.id == b.id && m.b.generation == b.generation
            then Option.some m
            else find_go a b rest
    }

/// The previous step's manifold for the pair, if any (warm-start source).
pub def find_manifold (a : Entity) (b : Entity) (ms : Manifolds) : Option Manifold :=
    find_go a b ms.items

// ── Shape inspection ────────────────────────────────────────────────

def box_half (s : Shape) : Option Vec3 :=
    match s {
        Shape.box_shape h => Option.some h,
        _ => Option.none
    }

def is_box (s : Shape) : Bool :=
    match s { Shape.box_shape _ => true, _ => false }

def is_plane (s : Shape) : Bool :=
    match s { Shape.plane_shape _ _ => true, _ => false }

// ── Clipping ────────────────────────────────────────────────────────

def inside (n : Vec3) (d : F64) (p : Vec3) : Bool := v3_dot n p <= d

def lerp (a : Vec3) (b : Vec3) (t : F64) : Vec3 := v3_add a (v3_scale (v3_sub b a) t)

/// Where edge `a -> b` crosses `n . p = d` (the caller proved it does).
def crossing (n : Vec3) (d : F64) (a : Vec3) (b : Vec3) : Vec3 :=
    let da : F64 := v3_dot n a in
    let db : F64 := v3_dot n b in
    let den : F64 := db - da in
    if f64_abs den < 0.000000000001
    then a
    else lerp a b ((d - da) / den)

/// A list of polygon vertices wrapped so the clip loop can read it from both
/// ends of an edge. Identity `Copy` (an immutable list). The name is
/// deliberately unique: a duplicate `Poly` in the whole-program scope made
/// the transitive forge-collide EPA projection unelaborable.
struct ClipPoly {
    pts : List Vec3
}

instance Copy ClipPoly {
    def copy (p : ClipPoly) : Pair ClipPoly ClipPoly := Pair.pair p p
}

#[partial]
def clip_edges_go
    (poly : ClipPoly) (i : I64) (n : I64) (pn : Vec3) (pd : F64) (out : List Vec3)
    : List Vec3 :=
    if i >= n then List.reverse out
    else
        match List.get i poly.pts {
            Option.none => List.reverse out,
            Option.some a0 =>
                let a : Vec3 := a0 in
                let j : I64 := if i + 1 >= n then 0 else i + 1 in
                match List.get j poly.pts {
                    Option.none => List.reverse out,
                    Option.some b0 =>
                        let b : Vec3 := b0 in
                        let ain : Bool := inside pn pd a in
                        let bin : Bool := inside pn pd b in
                        if ain && bin
                        then clip_edges_go poly (i + 1) n pn pd (List.cons b out)
                        else if ain && Bool.not bin
                        then clip_edges_go poly (i + 1) n pn pd (List.cons (crossing pn pd a b) out)
                        else if Bool.not ain && bin
                        then clip_edges_go poly (i + 1) n pn pd
                                             (List.cons b (List.cons (crossing pn pd a b) out))
                        else clip_edges_go poly (i + 1) n pn pd out
                }
        }

/// Sutherland-Hodgman against one half-space, `n . p <= d`.
pub def clip_poly (poly : List Vec3) (pn : Vec3) (pd : F64) : List Vec3 :=
    let wrapped : ClipPoly := { pts := poly : ClipPoly } in
    clip_edges_go wrapped 0 (List.length wrapped.pts) pn pd []

// ── Box faces ───────────────────────────────────────────────────────

def axis_vec (axis : I64) : Vec3 :=
    if axis == 0 then vec3 1.0 0.0 0.0
    else if axis == 1 then vec3 0.0 1.0 0.0
    else vec3 0.0 0.0 1.0

def comp (v : Vec3) (axis : I64) : F64 :=
    if axis == 0 then v.x else if axis == 1 then v.y else v.z

/// The two extents that span a face of normal `axis`.
def side_extents (h : Vec3) (axis : I64) : Pair F64 F64 :=
    if axis == 0 then Pair.pair h.y h.z
    else if axis == 1 then Pair.pair h.x h.z
    else Pair.pair h.x h.y

def face_local (h : Vec3) (axis : I64) (sign : F64) (u : F64) (v : F64) : Vec3 :=
    let su : F64 := sign * comp h axis in
    if axis == 0 then vec3 su u v
    else if axis == 1 then vec3 u su v
    else vec3 u v su

/// The four world corners of a box face, in a fixed order.
pub def box_face_points (h : Vec3) (x : Pose) (axis : I64) (sign : F64) : List Vec3 :=
    match side_extents h axis {
        Pair.pair e10 e20 =>
            let e1 : F64 := e10 in
            let e2 : F64 := e20 in
            [ pose_point x (face_local h axis sign (0.0 - e1) (0.0 - e2)),
              pose_point x (face_local h axis sign (0.0 - e1) e2),
              pose_point x (face_local h axis sign e1 e2),
              pose_point x (face_local h axis sign e1 (0.0 - e2)) ]
    }

/// The local axis whose world direction is most parallel to `d`, and the
/// sign of that alignment.
def pick_axis (x : Pose) (d : Vec3) : Pair I64 F64 :=
    let dx : F64 := v3_dot (pose_dir x (vec3 1.0 0.0 0.0)) d in
    let dy : F64 := v3_dot (pose_dir x (vec3 0.0 1.0 0.0)) d in
    let dz : F64 := v3_dot (pose_dir x (vec3 0.0 0.0 1.0)) d in
    let ax : F64 := f64_abs dx in
    let ay : F64 := f64_abs dy in
    let az : F64 := f64_abs dz in
    if ax >= ay && ax >= az
    then Pair.pair 0 (if dx < 0.0 then 0.0 - 1.0 else 1.0)
    else if ay >= az
    then Pair.pair 1 (if dy < 0.0 then 0.0 - 1.0 else 1.0)
    else Pair.pair 2 (if dz < 0.0 then 0.0 - 1.0 else 1.0)

/// The face of B pointing most against `n` (the incident face).
def incident_face (hb : Vec3) (xb : Pose) (n : Vec3) : List Vec3 :=
    match pick_axis xb (v3_scale n (0.0 - 1.0)) {
        Pair.pair axis sign => box_face_points hb xb axis sign
    }

/// Clip and keep the penetrating world vertices of B's incident face along
/// with their depths. The reference face is A's face pointing along `n`.
#[terminating]
def box_box_contacts_go
    (vs : List Vec3) (xa : Pose) (xb : Pose) (n : Vec3) (c_a : Vec3) (acc : List ContactPoint)
    : List ContactPoint :=
    match vs {
        List.empty => List.reverse acc,
        List.cons v rest =>
            let sep : F64 := v3_dot (v3_sub v c_a) n in
            if sep <= 0.0
            then
                let depth : F64 := 0.0 - sep in
                let pa : Vec3 := v3_add v (v3_scale n depth) in
                let cp : ContactPoint :=
                    contact_new (pose_inv_point xa pa) (pose_inv_point xb v) depth in
                box_box_contacts_go rest xa xb n c_a (List.cons cp acc)
            else box_box_contacts_go rest xa xb n c_a acc
    }

/// Face-clipped box/box contact points.
pub def box_box_contacts
    (ha : Vec3) (xa : Pose) (hb : Vec3) (xb : Pose) (n : Vec3) : List ContactPoint :=
    match pick_axis xa n {
        Pair.pair axis0 sign =>
            let axis : I64 := axis0 in
            let u_axis : I64 := if axis == 0 then 1 else 0 in
            let v_axis : I64 := if axis == 2 then 1 else 2 in
            let hu : F64 := comp ha u_axis in
            let hv : F64 := comp ha v_axis in
            let c_local : Vec3 := face_local ha axis sign 0.0 0.0 in
            let c_a : Vec3 := pose_point xa c_local in
            let u : Vec3 := pose_dir xa (axis_vec u_axis) in
            let v : Vec3 := pose_dir xa (axis_vec v_axis) in
            let nu : Vec3 := v3_scale u (0.0 - 1.0) in
            let nv : Vec3 := v3_scale v (0.0 - 1.0) in
            let poly0 : List Vec3 := incident_face hb xb n in
            let poly1 : List Vec3 := clip_poly poly0 u (v3_dot u c_a + hu) in
            let poly2 : List Vec3 := clip_poly poly1 nu (v3_dot nu c_a + hu) in
            let poly3 : List Vec3 := clip_poly poly2 v (v3_dot v c_a + hv) in
            let poly4 : List Vec3 := clip_poly poly3 nv (v3_dot nv c_a + hv) in
            box_box_contacts_go poly4 xa xb n c_a []
    }

// ── Plane contacts ──────────────────────────────────────────────────

#[terminating]
def plane_contacts_go
    (vs : List Vec3) (pn : Vec3) (pd : F64) (xp : Pose) (xs : Pose)
    (plane_is_a : Bool) (acc : List ContactPoint) : List ContactPoint :=
    match vs {
        List.empty => List.reverse acc,
        List.cons v rest =>
            let sep : F64 := v3_dot pn v + pd in
            if sep <= 0.0
            then
                let depth : F64 := 0.0 - sep in
                let on_plane : Vec3 := v3_add v (v3_scale pn depth) in
                let cp : ContactPoint :=
                    if plane_is_a
                    then contact_new (pose_inv_point xp on_plane) (pose_inv_point xs v) depth
                    else contact_new (pose_inv_point xs v) (pose_inv_point xp on_plane) depth in
                plane_contacts_go rest pn pd xp xs plane_is_a (List.cons cp acc)
            else plane_contacts_go rest pn pd xp xs plane_is_a acc
    }

/// The solid box's four face corners below a plane, as contact points.
def plane_box_contacts
    (ps : Shape) (xp : Pose) (hs : Vec3) (xs : Pose) (plane_is_a : Bool)
    : List ContactPoint :=
    match ps {
        Shape.plane_shape pn pd =>
            match plane_world pn pd xp {
                Pair.pair wn0 wd =>
                    let wn : Vec3 := wn0 in
                    match pick_axis xs (v3_scale wn (0.0 - 1.0)) {
                        Pair.pair axis sign =>
                            let vs : List Vec3 := box_face_points hs xs axis sign in
                            plane_contacts_go vs wn wd xp xs plane_is_a []
                    }
            },
        _ => []
    }

// ── Manifold construction ───────────────────────────────────────────

def point_at (xa : Pose) (xb : Pose) (pa : Vec3) (pb : Vec3) (depth : F64) : ContactPoint :=
    contact_new (pose_inv_point xa pa) (pose_inv_point xb pb) depth

def single_contact (xa : Pose) (xb : Pose) (p : Proximity) : List ContactPoint :=
    [ point_at xa xb (prox_pa p) (prox_pb p) (0.0 - prox_distance p) ]

def body_movable (world : World) (e : Entity) : Bool :=
    match entity_body world e {
        Option.none => false,
        Option.some b0 =>
            let b : RigidBody := b0 in
            body_kind_is_dynamic (body_kind b) || body_kind_is_kinematic (body_kind b)
    }

def both_immovable (world : World) (a : Entity) (b : Entity) : Bool :=
    Bool.not (body_movable world a) && Bool.not (body_movable world b)

/// Copy matching warm-start impulses from the previous manifold.
#[terminating fresh]
def warm_go (old : List ContactPoint) (fresh : List ContactPoint) : List ContactPoint :=
    match fresh {
        List.empty => [],
        List.cons p rest =>
            match old {
                List.empty => List.cons (contact_without_impulses p) (warm_go [] rest),
                List.cons o orest =>
                    let oi : ContactPoint := o in
                    List.cons (contact_with_impulses p (contact_normal_impulse oi)
                                                       (contact_tangent1_impulse oi)
                                                       (contact_tangent2_impulse oi))
                              (warm_go orest rest)
            }
    }

def choose_points (sa : Shape) (xa : Pose) (sb : Shape) (xb : Pose) (n : Vec3)
    (p : Proximity) : List ContactPoint :=
    if is_plane sa && is_box sb
    then
        match box_half sb {
            Option.some hb => plane_box_contacts sa xa hb xb true,
            Option.none => single_contact xa xb p
        }
    else if is_plane sb && is_box sa
    then
        match box_half sa {
            Option.some ha => plane_box_contacts sb xb ha xa false,
            Option.none => single_contact xa xb p
        }
    else if is_box sa && is_box sb
    then
        match box_half sa {
            Option.some ha =>
                match box_half sb {
                    Option.some hb => box_box_contacts ha xa hb xb n,
                    Option.none => single_contact xa xb p
                },
            Option.none => single_contact xa xb p
        }
    else single_contact xa xb p

def ensure_points (xs : List ContactPoint) (fallback : List ContactPoint) : List ContactPoint :=
    match xs {
        List.empty => fallback,
        List.cons x rest => List.cons x rest
    }

def build_one (world : World) (prev : Manifolds) (c : Candidate) : Option Manifold :=
    let ea : Entry := candidate_a c in
    let eb : Entry := candidate_b c in
    let a : Entity := entry_entity ea in
    let b : Entity := entry_entity eb in
    if entry_is_trigger ea || entry_is_trigger eb then Option.none
    else if both_immovable world a b then Option.none
    else
        let sa : Shape := entry_shape ea in
        let sb : Shape := entry_shape eb in
        let xa : Pose := entry_pose ea in
        let xb : Pose := entry_pose eb in
        let p : Proximity := proximity sa xa sb xb in
        if prox_distance p > 0.0 then Option.none
        else
            let n : Vec3 := prox_normal p in
            let chosen : List ContactPoint := choose_points sa xa sb xb n p in
            let points0 : List ContactPoint := ensure_points chosen (single_contact xa xb p) in
            let points : List ContactPoint :=
                match find_manifold a b prev {
                    Option.some old0 =>
                        let old : Manifold := old0 in
                        warm_go (manifold_points old) points0,
                    Option.none => warm_go [] points0
                } in
            match points {
                List.empty => Option.none,
                List.cons x rest =>
                    Option.some (manifold_new a b xa xb n (List.cons x rest))
            }

#[terminating]
def build_go (world : World) (prev : Manifolds) (cs : List Candidate) (acc : List Manifold) : List Manifold :=
    match cs {
        List.empty => List.reverse acc,
        List.cons c rest =>
            match build_one world prev c {
                Option.some m => build_go world prev rest (List.cons m acc),
                Option.none => build_go world prev rest acc
            }
    }

/// Build this step's manifolds from the world's colliders, warm-started from
/// the previous step's.
pub def build_manifolds (world : World) : Manifolds :=
    let prev : Manifolds := world_manifolds world in
    let scene : Scene := collision_scene world in
    { items := build_go world prev (broad_phase scene) [] : Manifolds }
