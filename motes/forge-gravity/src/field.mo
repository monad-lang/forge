// forge-gravity: gravity as a field sampled at a point.
//
// A planet source is a sphere: inside the radius the acceleration is
// `surface_g`, from the surface out to `field_radius` it falls as `1/r^2`,
// and outside `field_radius` it is zero. That zero is what "escape" means.
// A uniform source is the flat campaign's constant downward field. Sources
// sum, so two planets are two list entries.
//
// `gravity_at` returns `(unit direction, magnitude)`; a zero vector has no
// direction, and `gravity_up_at` then falls back to `+y` so a camera or a
// respawn always has a frame.

use std::derive {}
use init::copy {Copy}
use init::shared {Shared}
use forge_core::ecs {World, Entity, Spawned, spawn, insert_component, get_component_named, despawn}
use forge_core::query {query_entities}
use forge_math {
    Vec3, vec3, v3_zero, v3_up, v3_add, v3_sub, v3_scale, v3_length, v3_neg,
    f64_sqrt
}

/// One gravity volume. `Copy` by hand (an enum cannot derive it with the
/// toolchain's empty `use std::derive {}`).
pub type GravitySource {
    planet_source (centre : Vec3) (radius : F64) (surface_g : F64) (field_radius : F64),
    uniform_source (direction : Vec3) (magnitude : F64)
}

pub instance Copy GravitySource {
    def copy (s : GravitySource) : Pair GravitySource GravitySource := Pair.pair s s
}

/// A planet whose surface acceleration is `surface_g` at `radius`, fading as
/// `1/r^2` out to `field_radius`.
pub def gravity_planet (centre : Vec3) (radius : F64) (surface_g : F64) (field_radius : F64)
    : GravitySource :=
    GravitySource.planet_source centre radius surface_g field_radius

/// A constant acceleration. Only the direction (normalized) and magnitude are
/// kept, so a caller can pass any vector.
pub def gravity_uniform (acceleration : Vec3) : GravitySource :=
    let m : F64 := v3_length acceleration in
    if m < 0.000001
    then GravitySource.uniform_source v3_zero 0.0
    else GravitySource.uniform_source (v3_scale acceleration (1.0 / m)) m

/// The flat campaign's field: `magnitude` downward along -y.
pub def default_uniform (magnitude : F64) : GravitySource :=
    gravity_uniform (vec3 0.0 (0.0 - magnitude) 0.0)

/// The acceleration a source contributes at `p`.
pub def gravity_source_accel (s : GravitySource) (p : Vec3) : Vec3 :=
    match s {
        GravitySource.uniform_source dir mag => v3_scale dir mag,
        GravitySource.planet_source centre radius surface_g field_radius =>
            let delta : Vec3 := v3_sub centre p in
            let d : F64 := v3_length delta in
            if d < 0.000001 || d > field_radius
            then v3_zero
            else
                let dir : Vec3 := v3_scale delta (1.0 / d) in
                let mag : F64 :=
                    if d <= radius
                    then surface_g
                    else surface_g * ((radius * radius) / (d * d)) in
                v3_scale dir mag
    }

/// The summed acceleration of `ss` at `p`.
#[terminating]
def sources_accel_go (ss : List GravitySource) (p : Vec3) (acc : Vec3) : Vec3 :=
    match ss {
        List.empty => acc,
        List.cons s rest => sources_accel_go rest p (v3_add acc (gravity_source_accel s p))
    }

pub def gravity_sources_accel (ss : List GravitySource) (p : Vec3) : Vec3 :=
    sources_accel_go ss p v3_zero

/// The field at `p` as `(unit direction, magnitude)`. A zero field is
/// `(0, 0)`: callers that need a direction use `gravity_up_at`.
pub def gravity_at_sources (ss : List GravitySource) (p : Vec3) : Pair Vec3 F64 :=
    let a : Vec3 := gravity_sources_accel ss p in
    let m : F64 := v3_length a in
    if m < 0.000001
    then Pair.pair v3_zero 0.0
    else Pair.pair (v3_scale a (1.0 / m)) m

def v3_same (a : Vec3) (b : Vec3) : Bool := a.x == b.x && a.y == b.y && a.z == b.z

/// Do two sources hold the same field data? Exact: a level installs the same
/// values every time, so a re-install can be skipped when they compare equal.
pub def gravity_source_same (a : GravitySource) (b : GravitySource) : Bool :=
    match a {
        GravitySource.uniform_source da ma =>
            match b {
                GravitySource.uniform_source db mb => v3_same da db && ma == mb,
                GravitySource.planet_source _ _ _ _ => false
            },
        GravitySource.planet_source ca ra ga fa =>
            match b {
                GravitySource.planet_source cb rb gb fb =>
                    v3_same ca cb && ra == rb && ga == gb && fa == fb,
                GravitySource.uniform_source _ _ => false
            }
    }

#[terminating]
def sources_same_go (as : List GravitySource) (bs : List GravitySource) : Bool :=
    match as {
        List.empty =>
            match bs { List.empty => true, List.cons _ _ => false },
        List.cons a rest =>
            match bs {
                List.empty => false,
                List.cons b restb => gravity_source_same a b && sources_same_go rest restb
            }
    }

/// Are two installed field lists the same, element for element?
pub def sources_same (a : GravitySources) (b : GravitySources) : Bool :=
    sources_same_go a.sources b.sources

/// Escape speed from a planet's surface, `sqrt(2 g R)`.
pub def escape_speed (surface_g : F64) (radius : F64) : F64 :=
    f64_sqrt (2.0 * surface_g * radius)

/// Does `speed` exceed the escape speed from a planet of surface gravity
/// `surface_g`?
pub def escapes (speed : F64) (surface_g : F64) (radius : F64) : Bool :=
    speed >= escape_speed surface_g radius

// ── The world resource ───────────────────────────────────────────────

/// The level's gravity volumes. `Copy` is the identity form: the list is
/// immutable and shared.
pub struct GravitySources {
    sources : List GravitySource
}

pub instance Copy GravitySources {
    def copy (s : GravitySources) : Pair GravitySources GravitySources := Pair.pair s s
}

pub def empty_sources : GravitySources := { sources := [] : GravitySources }

pub def sources_of (ss : List GravitySource) : GravitySources :=
    { sources := ss : GravitySources }

pub def sources_len (s : GravitySources) : I64 := List.length s.sources

pub def sources_name : String := "forge.gravity.sources"

def as_sources (v : Any) : GravitySources :=
    match v { Any.any x => let s : GravitySources := x in s }

def holder (world : World) : Option Entity :=
    List.first (query_entities world [sources_name] [])

/// The world's gravity volumes (empty before the first write).
pub def world_sources (world : World) : GravitySources :=
    match holder world {
        Option.some e =>
            match get_component_named world e sources_name {
                Option.some v => as_sources v,
                Option.none => empty_sources
            },
        Option.none => empty_sources
    }

/// Install or replace the world's gravity volumes.
pub def world_set_sources (world : World) (s : GravitySources) : World :=
    match holder world {
        Option.some e => insert_component world e sources_name (Any.any s),
        Option.none =>
            let sp : Spawned := spawn world [Pair.pair sources_name (Any.any s)] in
            sp.world
    }

/// Remove the world's gravity volumes (the next level installs its own).
pub def world_clear_sources (world : World) : World :=
    match holder world {
        Option.some e => despawn world e,
        Option.none => world
    }

/// The field at `p` from the world's installed sources.
pub def gravity_at (world : World) (p : Vec3) : Pair Vec3 F64 :=
    let s : GravitySources := world_sources world in
    gravity_at_sources s.sources p

pub def gravity_magnitude_at (world : World) (p : Vec3) : F64 :=
    match gravity_at world p {
        Pair.pair _ m => m
    }

/// The local up at `p`: opposite the field direction, or `+y` when the field
/// is zero.
pub def gravity_up_at (world : World) (p : Vec3) : Vec3 :=
    match gravity_at world p {
        Pair.pair dir m =>
            if m < 0.000001 then v3_up else v3_neg dir
    }

/// A `Vec3 -> Vec3` acceleration field for forge-physics' per-body provider.
/// The list is shared so the returned function can be sampled once per body.
pub def gravity_provider (srcs : GravitySources) : Vec3 -> Vec3 :=
    let ss : Shared (List GravitySource) := Shared.of srcs.sources in
    fn (p : Vec3) => Shared.read ss (fn xs => gravity_sources_accel xs p)
