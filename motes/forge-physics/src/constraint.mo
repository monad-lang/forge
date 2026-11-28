// forge-physics: the `Constraint` class.
//
// `prepare`, `solve_velocity` and `solve_position` are the three passes every
// interaction offers. Joints implement the class directly; contacts are
// wrapped by `ContactConstraint`, which caches the prepared manifolds between
// the velocity and position passes. The step's hot path calls the concrete
// functions (the module comments explain why), and this module is the
// uniform, class-level surface for new constraint kinds.

use init::copy {Copy}
use lib::body {BodyStates}
use lib::joints {Joint, solve_joint_velocity, solve_joint_position}
use lib::solver {Prepared, prepare, solve_velocity, solve_position}
use lib::contact {Manifolds}

/// Every interaction implements this. `prepare` captures per-step data;
/// the velocity and position passes return the updated value so accumulated
/// impulses persist across iterations.
pub class Constraint C {
    def constraint_prepare (c : C) (states : BodyStates) (dt : F64) : C
    def constraint_solve_velocity (c : C) (states : BodyStates) (dt : F64) (iterations : I64)
        : Pair C BodyStates
    def constraint_solve_position (c : C) (states : BodyStates) (iterations : I64)
        : Pair C BodyStates
}

pub instance Constraint Joint {
    def constraint_prepare (j : Joint) (states : BodyStates) (dt : F64) : Joint := j
    def constraint_solve_velocity (j : Joint) (states : BodyStates) (dt : F64) (iterations : I64)
        : Pair Joint BodyStates :=
        Pair.pair j (solve_joint_velocity j states dt iterations)
    def constraint_solve_position (j : Joint) (states : BodyStates) (iterations : I64)
        : Pair Joint BodyStates :=
        Pair.pair j (solve_joint_position j states iterations)
}

/// The contact solver as a `Constraint`. `Copy` (it holds a list and an
/// `Option`; both are read-only here).
pub struct ContactConstraint {
    manifolds : Manifolds,
    prepared : Option Prepared
}

pub instance Copy ContactConstraint {
    def copy (c : ContactConstraint) : Pair ContactConstraint ContactConstraint := Pair.pair c c
}

pub def contact_constraint (m : Manifolds) : ContactConstraint :=
    { manifolds := m, prepared := Option.none : ContactConstraint }

def contact_constraint_of (c : ContactConstraint) (p : Option Prepared) : ContactConstraint :=
    { manifolds := c.manifolds, prepared := p : ContactConstraint }

pub instance Constraint ContactConstraint {
    def constraint_prepare (c : ContactConstraint) (states : BodyStates) (dt : F64) : ContactConstraint :=
        contact_constraint_of c (Option.some (prepare states c.manifolds))
    def constraint_solve_velocity (c : ContactConstraint) (states : BodyStates) (dt : F64)
        (iterations : I64) : Pair ContactConstraint BodyStates :=
        let p : Prepared :=
            match c.prepared { Option.some p0 => p0, Option.none => prepare states c.manifolds } in
        match solve_velocity states p iterations {
            Pair.pair s1 p1 => Pair.pair (contact_constraint_of c (Option.some p1)) s1
        }
    def constraint_solve_position (c : ContactConstraint) (states : BodyStates) (iterations : I64)
        : Pair ContactConstraint BodyStates :=
        let p : Prepared :=
            match c.prepared { Option.some p0 => p0, Option.none => prepare states c.manifolds } in
        Pair.pair c (solve_position states p iterations)
}
