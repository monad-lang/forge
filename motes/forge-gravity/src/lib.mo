// forge-gravity: gravity as a field sampled at a point. Phase 12 (V8), see
// ../../../PLAN.md.
//
// A `GravitySource` is either a planet (a sphere whose inward acceleration is
// `surface_g` at `radius` and falls as `1/r^2`, zero beyond `field_radius`) or
// a uniform acceleration (the flat campaign levels). Sources sum, so a
// two-planet level is just two sources. `gravity_at` returns a unit direction
// and a magnitude; `gravity_provider` adapts the field to forge-physics'
// per-body callback without either mote depending on the other.

pub use lib::field {
    GravitySource, GravitySources,
    gravity_planet, gravity_uniform, default_uniform,
    gravity_source_accel, gravity_sources_accel, gravity_at_sources,
    gravity_source_same, sources_same,
    sources_of, sources_len, empty_sources,
    sources_name, world_sources, world_set_sources, world_clear_sources,
    gravity_at, gravity_magnitude_at, gravity_up_at, gravity_provider,
    escape_speed, escapes
}
