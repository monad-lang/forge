// forge-physics: sleeping.
//
// A dynamic body that stays quiet for `sleep_time_required` goes to sleep:
// its velocities are zeroed and the solver treats it as static until it is
// woken. A sleeping body wakes when it touches an awake, moving dynamic body
// (contact-graph wake). Islands are approximated by this per-body rule plus
// the contact wake; a true connected-component island pass is the next step.

use std::derive {}
use forge_core::ecs {Entity}
use forge_math {v3_zero, v3_length}
use lib::body {
    BodyState, BodyStates, RigidBody, body_states_items, state_body, state_entity,
    state_with_body, state_find, state_replace, body_kind, body_kind_is_dynamic,
    body_sleeping, body_sleep_time, body_linear_velocity, body_angular_velocity,
    body_wake, body_with_velocity, body_with_angular_velocity, body_with_sleeping,
    body_with_sleep_time
}
use lib::contact {Manifolds, manifolds_items, manifold_a, manifold_b, Manifold}

/// Below this linear speed (m/s) a body counts as quiet.
pub def sleep_linear_threshold : F64 := 0.05

/// Below this angular speed (rad/s) a body counts as quiet.
pub def sleep_angular_threshold : F64 := 0.05

/// How long a body must stay quiet before it sleeps (seconds).
pub def sleep_time_required : F64 := 0.5

def quiet (b : RigidBody) : Bool :=
    v3_length (body_linear_velocity b) < sleep_linear_threshold
        && v3_length (body_angular_velocity b) < sleep_angular_threshold

def sleep_or_reset (dt : F64) (st : BodyState) : BodyState :=
    let b : RigidBody := state_body st in
    if Bool.not (body_kind_is_dynamic (body_kind b)) || body_sleeping b
    then st
    else
        let t : F64 := if quiet b then body_sleep_time b + dt else 0.0 in
        if t >= sleep_time_required
        then
            let b1 : RigidBody := body_with_sleep_time b t in
            let b2 : RigidBody :=
                body_with_angular_velocity (body_with_velocity b1 v3_zero) v3_zero in
            state_with_body st (body_with_sleeping b2 true)
        else state_with_body st (body_with_sleep_time b t)

#[terminating]
def update_go (dt : F64) (xs : List BodyState) : List BodyState :=
    match xs {
        List.empty => [],
        List.cons st rest => List.cons (sleep_or_reset dt st) (update_go dt rest)
    }

/// Advance every dynamic body's sleep timer by `dt`.
pub def update_sleep (states : BodyStates) (dt : F64) : BodyStates :=
    { items := update_go dt (body_states_items states) : BodyStates }

def moving_dynamic (b : RigidBody) : Bool :=
    body_kind_is_dynamic (body_kind b) && Bool.not (body_sleeping b)
        && (v3_length (body_linear_velocity b) >= sleep_linear_threshold
            || v3_length (body_angular_velocity b) >= sleep_angular_threshold)

def other_moving (states : BodyStates) (e : Entity) : Bool :=
    match state_find e (body_states_items states) {
        Option.none => false,
        Option.some s0 =>
            let st : BodyState := s0 in
            moving_dynamic (state_body st)
    }

/// Wake `sleeper` if `other` is an awake moving dynamic body.
def wake_side (states : BodyStates) (sleeper : Entity) (other : Entity) : BodyStates :=
    match state_find sleeper (body_states_items states) {
        Option.none => states,
        Option.some s0 =>
            let st : BodyState := s0 in
            let b : RigidBody := state_body st in
            if body_kind_is_dynamic (body_kind b) && body_sleeping b && other_moving states other
            then { items := state_replace sleeper (state_with_body st (body_wake b))
                             (body_states_items states) : BodyStates }
            else states
    }

#[terminating ms]
def wake_go (states : BodyStates) (ms : List Manifold) : BodyStates :=
    match ms {
        List.empty => states,
        List.cons m0 rest =>
            let m : Manifold := m0 in
            let a : Entity := manifold_a m in
            let b : Entity := manifold_b m in
            let s1 : BodyStates := wake_side states a b in
            let s2 : BodyStates := wake_side s1 b a in
            wake_go s2 rest
    }

/// Wake sleeping bodies touched by an awake moving dynamic body.
pub def wake_on_contacts (states : BodyStates) (ms : Manifolds) : BodyStates :=
    wake_go states (manifolds_items ms)
