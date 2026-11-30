// forge-webgl: the two programs. Phase 9a, see ../../../PLAN.md.
//
// GLSL ES 1.00 on purpose: it compiles unchanged on a WebGL1 AND a WebGL2
// context, so the fallback path needs no second set of sources.
//
// One vertex shader serves both programs. The inputs are forge-render's
// `MeshData` layout (`a_position` xyz, `a_uv`, `a_normal`), and the matrices arrive
// separately -- model from the draw, view and projection from the frame's
// camera -- so nothing is multiplied on the CPU per draw.

/// `gl_Position = projection * view * model * position`. The world-space
/// normal and position go to the fragment shader, which does the lighting.
///
/// The normal is turned by the model's inverse-transpose without a matrix
/// inverse: for a translate-rotate-scale model `M = R S`, `M S^-2 = R S^-1`
/// is exactly that, and `S^2` is the squared length of each of `M`'s columns.
/// (Turning it by `M` itself bent the normals of every non-uniformly scaled
/// part -- most of the heroes.)
pub def vertex_source : String :=
    "attribute vec3 a_position; attribute vec2 a_uv; attribute vec3 a_normal; uniform mat4 u_model; uniform mat4 u_view; uniform mat4 u_proj; uniform mat4 u_light_vp; varying vec2 v_uv; varying vec3 v_normal; varying vec3 v_world; varying vec4 v_light_pos; void main() { v_uv = a_uv; mat3 m = mat3(u_model[0].xyz, u_model[1].xyz, u_model[2].xyz); vec3 s2 = vec3(dot(m[0], m[0]), dot(m[1], m[1]), dot(m[2], m[2])); v_normal = m * (a_normal / max(s2, vec3(0.000001))); vec4 w = u_model * vec4(a_position, 1.0); v_world = w.xyz; v_light_pos = u_light_vp * w; gl_Position = u_proj * u_view * w; }"

/// The light, shared by both fragment shaders: forge-render's `Light` as
/// `u_light_dir` (unit, toward the sun), `u_light_color` (diffuse colour
/// times intensity) and `u_ambient`. `u_unlit` = 1 shows the colour as is.
///
/// Shadows: with `u_shadows` = 1 the diffuse term is scaled by how much of
/// a 3x3 neighbourhood of the shadow map (`u_shadow`, texel `u_shadow_texel`)
/// sees the fragment -- percentage-closer filtering done by hand, since GLSL
/// ES 1.00 has no shadow samplers. The bias grows as the surface turns away
/// from the light (acne on slopes); polygon offset in the depth pass does
/// the rest. Outside the shadow box everything is lit.
///
/// On top of that, `Light`'s environment and the material's highlight:
///
/// - hemisphere ambient: `u_ambient * mix(u_ground, u_sky, n.y * 0.5 + 0.5)`;
/// - Blinn-Phong specular `u_spec * (n.h)^u_shine`, from the eye at `u_eye`,
///   shadowed like the diffuse term;
/// - distance fog toward `u_fog_color` between `u_fog.x` and `u_fog.y`
///   (off when `y <= x`). Unlit draws (the sun disc) are not fogged.
def lighting_source : String :=
    "uniform vec3 u_light_dir; uniform vec3 u_light_color; uniform float u_ambient; uniform vec3 u_up; uniform float u_unlit; uniform sampler2D u_shadow; uniform float u_shadows; uniform float u_shadow_texel; uniform vec3 u_sky; uniform vec3 u_ground; uniform vec3 u_eye; uniform vec3 u_fog_color; uniform vec2 u_fog; uniform float u_spec; uniform float u_shine; varying vec3 v_normal; varying vec3 v_world; varying vec4 v_light_pos; float sunlit(float ndl) { if (u_shadows < 0.5) return 1.0; vec3 p = v_light_pos.xyz / v_light_pos.w * 0.5 + 0.5; if (p.x < 0.0 || p.x > 1.0 || p.y < 0.0 || p.y > 1.0 || p.z > 1.0) return 1.0; float bias = max(0.004 * (1.0 - ndl), 0.001); float seen = 0.0; for (int i = -1; i <= 1; i++) { for (int j = -1; j <= 1; j++) { float d = texture2D(u_shadow, p.xy + vec2(float(i), float(j)) * u_shadow_texel).r; seen += (p.z - bias > d) ? 0.0 : 1.0; } } return seen / 9.0; } vec3 lit(vec3 c) { vec3 n = normalize(v_normal); float d = max(dot(n, u_light_dir), 0.0); float s = d > 0.0 ? sunlit(d) : 1.0; vec3 amb = u_ambient * mix(u_ground, u_sky, dot(n, u_up) * 0.5 + 0.5); vec3 toeye = u_eye - v_world; float dist = length(toeye); vec3 v = toeye / max(dist, 0.0001); vec3 h = normalize(u_light_dir + v); float sp = d > 0.0 ? u_spec * pow(max(dot(n, h), 0.0), u_shine) * s : 0.0; vec3 col = c * (amb + u_light_color * d * s) + u_light_color * sp; float f = u_fog.y > u_fog.x ? clamp((dist - u_fog.x) / (u_fog.y - u_fog.x), 0.0, 1.0) : 0.0; col = mix(col, u_fog_color, f); return mix(col, c, u_unlit); } "

/// Depth comparisons want highp where the fragment stage has it.
def precision_source : String :=
    "#ifdef GL_FRAGMENT_PRECISION_HIGH\nprecision highp float;\n#else\nprecision mediump float;\n#endif\n"

/// `shader_flat`: the material's tint, lit.
pub def flat_fragment_source : String :=
    String.concat precision_source (String.concat "uniform vec4 u_tint; "
        (String.concat lighting_source "void main() { gl_FragColor = vec4(lit(u_tint.rgb), u_tint.a); }"))

/// `shader_textured`: the texture sample multiplied by the tint, lit.
pub def textured_fragment_source : String :=
    String.concat precision_source (String.concat "uniform vec4 u_tint; uniform sampler2D u_tex; uniform vec3 u_uv_scale; uniform float u_uv_tiled; varying vec2 v_uv; "
        (String.concat lighting_source "void main() { vec2 uv = v_uv; if (u_uv_tiled > 0.5) { vec3 an = abs(normalize(v_normal)); if (an.x >= an.y && an.x >= an.z) uv = v_uv * vec2(u_uv_scale.z, u_uv_scale.y); else if (an.y >= an.z) uv = v_uv * vec2(u_uv_scale.x, u_uv_scale.z); else uv = v_uv * vec2(u_uv_scale.x, u_uv_scale.y); } vec4 c = texture2D(u_tex, uv) * u_tint; gl_FragColor = vec4(lit(c.rgb), c.a); }"))

/// The shadow pass: position only, through the light's view-projection.
/// The fragment shader writes a constant (colour writes are masked off; only
/// depth lands in the shadow map).
pub def depth_vertex_source : String :=
    "attribute vec3 a_position; uniform mat4 u_model; uniform mat4 u_light_vp; void main() { gl_Position = u_light_vp * u_model * vec4(a_position, 1.0); }"

pub def depth_fragment_source : String :=
    "precision mediump float; void main() { gl_FragColor = vec4(1.0); }"

/// Bytes per vertex: eight 32-bit floats (`mesh_stride` * 4).
pub def vertex_stride_bytes : I64 := 32

/// Byte offset of the uv pair within a vertex (after three position floats).
pub def uv_offset_bytes : I64 := 12

/// Byte offset of the normal within a vertex (after position and uv).
pub def normal_offset_bytes : I64 := 20

// ── The backdrop ────────────────────────────────────────────────────

/// One full-screen triangle at the far plane; the fragment shader turns
/// each pixel into a view ray.
pub def sky_vertex_source : String :=
    "attribute vec2 a_pos; varying vec2 v_ndc; void main() { v_ndc = a_pos; gl_Position = vec4(a_pos, 0.9999, 1.0); }"

/// The space sky: a gradient from the horizon (`u_horizon`, the fog colour)
/// to `u_zenith`, a soft two-tone nebula from value noise, hashed stars that
/// twinkle with `u_time`, and a planet disc toward `u_planet_dir` with a
/// halo. `u_inv_vp` (clip -> world) builds the ray.
pub def sky_fragment_source : String :=
    String.concat precision_source
        "uniform mat4 u_inv_vp; uniform vec3 u_zenith; uniform vec3 u_horizon; uniform float u_stars; uniform vec3 u_planet_dir; uniform vec3 u_planet_color; uniform float u_planet_size; uniform float u_time; uniform vec3 u_up; varying vec2 v_ndc; float hash(vec3 p) { p = fract(p * 0.3183099 + 0.1); p *= 17.0; return fract(p.x * p.y * p.z * (p.x + p.y + p.z)); } float vnoise(vec3 x) { vec3 i = floor(x); vec3 f = fract(x); f = f * f * (3.0 - 2.0 * f); return mix(mix(mix(hash(i), hash(i + vec3(1.0, 0.0, 0.0)), f.x), mix(hash(i + vec3(0.0, 1.0, 0.0)), hash(i + vec3(1.0, 1.0, 0.0)), f.x), f.y), mix(mix(hash(i + vec3(0.0, 0.0, 1.0)), hash(i + vec3(1.0, 0.0, 1.0)), f.x), mix(hash(i + vec3(0.0, 1.0, 1.0)), hash(i + vec3(1.0, 1.0, 1.0)), f.x), f.y), f.z); } void main() { vec4 a = u_inv_vp * vec4(v_ndc, -1.0, 1.0); vec4 b = u_inv_vp * vec4(v_ndc, 1.0, 1.0); vec3 d = normalize(b.xyz / b.w - a.xyz / a.w); float h = clamp(dot(d, u_up) * 0.5 + 0.5, 0.0, 1.0); vec3 col = mix(u_horizon, u_zenith, smoothstep(0.45, 0.95, h)); float n1 = vnoise(d * 3.0) * 0.6 + vnoise(d * 7.0) * 0.4; float n2 = vnoise(d * 4.0 + vec3(7.0)); float up = smoothstep(0.4, 0.7, h); col += (vec3(0.32, 0.1, 0.42) * smoothstep(0.55, 0.95, n1) + vec3(0.04, 0.22, 0.32) * smoothstep(0.6, 1.0, n2)) * 0.45 * u_stars * up; vec3 cell = floor(d * 160.0); float s = hash(cell); float star = step(0.9962, s); float tw = 0.55 + 0.45 * sin(u_time * 2.5 + s * 80.0); col += vec3(star * tw * u_stars) * up; if (u_planet_size > 0.0) { float pd = dot(d, u_planet_dir); float pr = cos(u_planet_size); if (pd > pr) { float k = clamp((pd - pr) / (1.0 - pr), 0.0, 1.0); col = mix(col, u_planet_color * (0.45 + 0.55 * sqrt(k)), smoothstep(0.0, 0.03, k)); } else { col += u_planet_color * 0.35 * smoothstep(pr - 0.03, pr, pd); } } gl_FragColor = vec4(col, 1.0); }"
