// forge-math: Mat3/Mat4, stored as COLUMNS of `VecN` (so `Mat4` is four
// `Vec4` columns, `m * v` is a weighted sum of columns, and the storage order
// is the column-major one a GPU wants). `Copy`: nested `Vec`s are `Copy`.
//
// Right-handed, depth to `[-1, 1]` (the OpenGL convention) -- this is the one
// convention the whole renderer will assume, so it is stated once, here.

use std::derive {}
use lib::vec {
    Vec3, vec3, v3_add, v3_dot, v3_cross, v3_scale, v3_normalize, v3_sub,
    Vec4, vec4, v4_add, v4_scale
}
use lib::quat {Quat, quat_from_axis_angle, quat_from_basis}
use lib::num {f64_sin, f64_cos, f64_abs, f64_sqrt}

// ── Mat3 ────────────────────────────────────────────────────────────

#[derive Copy Clone Debug]
pub struct Mat3 {
    cx : Vec3,
    cy : Vec3,
    cz : Vec3
}

pub def mat3 (cx : Vec3) (cy : Vec3) (cz : Vec3) : Mat3 := { cx := cx, cy := cy, cz := cz : Mat3 }

pub def mat3_identity : Mat3 :=
    { cx := vec3 1.0 0.0 0.0, cy := vec3 0.0 1.0 0.0, cz := vec3 0.0 0.0 1.0 : Mat3 }

pub def mat3_col_x (m : Mat3) : Vec3 := m.cx

pub def mat3_col_y (m : Mat3) : Vec3 := m.cy

pub def mat3_col_z (m : Mat3) : Vec3 := m.cz

/// `m * v`: a weighted sum of the columns.
pub def mat3_mul_vec3 (m : Mat3) (v : Vec3) : Vec3 :=
    let a : Vec3 := v3_scale m.cx v.x in
    let b : Vec3 := v3_scale m.cy v.y in
    let c : Vec3 := v3_scale m.cz v.z in
    v3_add (v3_add a b) c

/// Matrix product: each column of `b` transformed by `a`.
pub def mat3_mul (a : Mat3) (b : Mat3) : Mat3 :=
    { cx := mat3_mul_vec3 a b.cx,
      cy := mat3_mul_vec3 a b.cy,
      cz := mat3_mul_vec3 a b.cz
      : Mat3 }

pub def mat3_transpose (m : Mat3) : Mat3 :=
    { cx := vec3 m.cx.x m.cy.x m.cz.x,
      cy := vec3 m.cx.y m.cy.y m.cz.y,
      cz := vec3 m.cx.z m.cy.z m.cz.z
      : Mat3 }

/// The upper-left 3x3 of a `Mat4`, dropping translation.
pub def mat4_to_mat3 (m : Mat4) : Mat3 :=
    { cx := vec3 m.cx.x m.cx.y m.cx.z,
      cy := vec3 m.cy.x m.cy.y m.cy.z,
      cz := vec3 m.cz.x m.cz.y m.cz.z
      : Mat3 }

// ── Mat4 ────────────────────────────────────────────────────────────

#[derive Copy Clone Debug]
pub struct Mat4 {
    cx : Vec4,
    cy : Vec4,
    cz : Vec4,
    cw : Vec4
}

pub def mat4 (cx : Vec4) (cy : Vec4) (cz : Vec4) (cw : Vec4) : Mat4 :=
    { cx := cx, cy := cy, cz := cz, cw := cw : Mat4 }

pub def mat4_col_x (m : Mat4) : Vec4 := m.cx

pub def mat4_col_y (m : Mat4) : Vec4 := m.cy

pub def mat4_col_z (m : Mat4) : Vec4 := m.cz

pub def mat4_col_w (m : Mat4) : Vec4 := m.cw

/// The translation column of an affine transform.
pub def mat4_translation (m : Mat4) : Vec3 := vec3 m.cw.x m.cw.y m.cw.z

pub def mat4_identity : Mat4 :=
    { cx := vec4 1.0 0.0 0.0 0.0,
      cy := vec4 0.0 1.0 0.0 0.0,
      cz := vec4 0.0 0.0 1.0 0.0,
      cw := vec4 0.0 0.0 0.0 1.0
      : Mat4 }

pub def mat4_mul_vec4 (m : Mat4) (v : Vec4) : Vec4 :=
    let a : Vec4 := v4_scale m.cx v.x in
    let b : Vec4 := v4_scale m.cy v.y in
    let c : Vec4 := v4_scale m.cz v.z in
    let d : Vec4 := v4_scale m.cw v.w in
    v4_add (v4_add a b) (v4_add c d)

pub def mat4_mul (a : Mat4) (b : Mat4) : Mat4 :=
    { cx := mat4_mul_vec4 a b.cx,
      cy := mat4_mul_vec4 a b.cy,
      cz := mat4_mul_vec4 a b.cz,
      cw := mat4_mul_vec4 a b.cw
      : Mat4 }

/// Transform a POINT (`w = 1`), returning the `(x,y,z)` sum of the first three
/// components -- no perspective divide (use `mat4_mul_vec4` for that).
pub def mat4_transform_point (m : Mat4) (p : Vec3) : Vec3 :=
    vec3 (m.cx.x * p.x + m.cy.x * p.y + m.cz.x * p.z + m.cw.x)
         (m.cx.y * p.x + m.cy.y * p.y + m.cz.y * p.z + m.cw.y)
         (m.cx.z * p.x + m.cy.z * p.y + m.cz.z * p.z + m.cw.z)

/// Transform a DIRECTION (`w = 0`), ignoring translation.
pub def mat4_transform_dir (m : Mat4) (d : Vec3) : Vec3 :=
    vec3 (m.cx.x * d.x + m.cy.x * d.y + m.cz.x * d.z)
         (m.cx.y * d.x + m.cy.y * d.y + m.cz.y * d.z)
         (m.cx.z * d.x + m.cy.z * d.y + m.cz.z * d.z)

pub def mat4_translate (t : Vec3) : Mat4 :=
    { cx := vec4 1.0 0.0 0.0 0.0,
      cy := vec4 0.0 1.0 0.0 0.0,
      cz := vec4 0.0 0.0 1.0 0.0,
      cw := vec4 t.x t.y t.z 1.0
      : Mat4 }

pub def mat4_scale (s : Vec3) : Mat4 :=
    { cx := vec4 s.x 0.0 0.0 0.0,
      cy := vec4 0.0 s.y 0.0 0.0,
      cz := vec4 0.0 0.0 s.z 0.0,
      cw := vec4 0.0 0.0 0.0 1.0
      : Mat4 }

pub def mat4_uniform_scale (s : F64) : Mat4 := mat4_scale (vec3 s s s)

/// Rotation matrix for a unit quaternion (row-major formula, written as
/// columns).
pub def mat4_from_quat (q : Quat) : Mat4 :=
    let x : F64 := q.x in
    let y : F64 := q.y in
    let z : F64 := q.z in
    let w : F64 := q.w in
    let xx : F64 := x * x in
    let yy : F64 := y * y in
    let zz : F64 := z * z in
    let xy : F64 := x * y in
    let xz : F64 := x * z in
    let yz : F64 := y * z in
    let xw : F64 := x * w in
    let yw : F64 := y * w in
    let zw : F64 := z * w in
    { cx := vec4 (1.0 - 2.0 * (yy + zz)) (2.0 * (xy + zw)) (2.0 * (xz - yw)) 0.0,
      cy := vec4 (2.0 * (xy - zw)) (1.0 - 2.0 * (xx + zz)) (2.0 * (yz + xw)) 0.0,
      cz := vec4 (2.0 * (xz + yw)) (2.0 * (yz - xw)) (1.0 - 2.0 * (xx + yy)) 0.0,
      cw := vec4 0.0 0.0 0.0 1.0
      : Mat4 }

pub def mat4_rotate_axis_angle (axis : Vec3) (angle : F64) : Mat4 :=
    mat4_from_quat (quat_from_axis_angle axis angle)

/// `T * R * S` -- the usual model matrix.
pub def mat4_trs (t : Vec3) (q : Quat) (s : Vec3) : Mat4 :=
    mat4_mul (mat4_translate t) (mat4_mul (mat4_from_quat q) (mat4_scale s))

/// A model matrix decomposed into translation, rotation and scale. A
/// negative determinant is represented by a negative z scale and a flipped
/// z axis in the rotation, so `mat4_trs t r s` rebuilds the original.
#[derive Copy Clone Debug]
pub struct Mat4Trs {
    translation : Vec3,
    rotation : Quat,
    scale : Vec3
}

pub def mat4_to_trs (m : Mat4) : Mat4Trs :=
    let cx : Vec3 := vec3 m.cx.x m.cx.y m.cx.z in
    let cy : Vec3 := vec3 m.cy.x m.cy.y m.cy.z in
    let cz : Vec3 := vec3 m.cz.x m.cz.y m.cz.z in
    let sx : F64 := f64_sqrt (v3_dot cx cx) in
    let sy : F64 := f64_sqrt (v3_dot cy cy) in
    let sz : F64 := f64_sqrt (v3_dot cz cz) in
    let ax : Vec3 := if sx > 0.0 then v3_scale cx (1.0 / sx) else vec3 1.0 0.0 0.0 in
    let ay : Vec3 := if sy > 0.0 then v3_scale cy (1.0 / sy) else vec3 0.0 1.0 0.0 in
    let az0 : Vec3 := if sz > 0.0 then v3_scale cz (1.0 / sz) else vec3 0.0 0.0 1.0 in
    let det : F64 := v3_dot cx (v3_cross cy cz) in
    let flipped : Bool := det < 0.0 in
    let az : Vec3 := if flipped then v3_scale az0 (0.0 - 1.0) else az0 in
    let sz2 : F64 := if flipped then 0.0 - sz else sz in
    { translation := mat4_translation m, rotation := quat_from_basis ax ay az,
      scale := vec3 sx sy sz2 : Mat4Trs }

pub def mat4_transpose (m : Mat4) : Mat4 :=
    { cx := vec4 m.cx.x m.cy.x m.cz.x m.cw.x,
      cy := vec4 m.cx.y m.cy.y m.cz.y m.cw.y,
      cz := vec4 m.cx.z m.cy.z m.cz.z m.cw.z,
      cw := vec4 m.cx.w m.cy.w m.cz.w m.cw.w
      : Mat4 }

/// Right-handed perspective, mapping the view frustum to `[-1,1]^3`.
/// `fovy` is in radians. `tan(fovy/2)` is `sin/cos` (there is no `F64.tan`).
pub def mat4_perspective (fovy : F64) (aspect : F64) (near : F64) (far : F64) : Mat4 :=
    let f : F64 := f64_cos (fovy * 0.5) / f64_sin (fovy * 0.5) in
    let d : F64 := near - far in
    { cx := vec4 (f / aspect) 0.0 0.0 0.0,
      cy := vec4 0.0 f 0.0 0.0,
      cz := vec4 0.0 0.0 ((far + near) / d) (0.0 - 1.0),
      cw := vec4 0.0 0.0 ((2.0 * far * near) / d) 0.0
      : Mat4 }

/// Right-handed orthographic projection.
pub def mat4_orthographic
    (left : F64) (right : F64) (bottom : F64) (top : F64) (near : F64) (far : F64)
    : Mat4 :=
    let rl : F64 := right - left in
    let tb : F64 := top - bottom in
    let fn_ : F64 := far - near in
    { cx := vec4 (2.0 / rl) 0.0 0.0 0.0,
      cy := vec4 0.0 (2.0 / tb) 0.0 0.0,
      cz := vec4 0.0 0.0 (0.0 - (2.0 / fn_)) 0.0,
      cw := vec4 (0.0 - ((right + left) / rl))
                 (0.0 - ((top + bottom) / tb))
                 (0.0 - ((far + near) / fn_))
                 1.0
      : Mat4 }

/// Right-handed view matrix looking from `eye` at `center`, `up` as the hint.
pub def mat4_look_at (eye : Vec3) (center : Vec3) (up : Vec3) : Mat4 :=
    let f : Vec3 := v3_normalize (v3_sub center eye) in
    let s : Vec3 := v3_normalize (v3_cross f up) in
    let u : Vec3 := v3_cross s f in
    { cx := vec4 s.x u.x (0.0 - f.x) 0.0,
      cy := vec4 s.y u.y (0.0 - f.y) 0.0,
      cz := vec4 s.z u.z (0.0 - f.z) 0.0,
      cw := vec4 (0.0 - v3_dot s eye) (0.0 - v3_dot u eye) (v3_dot f eye) 1.0
      : Mat4 }

/// The sixteen entries in COLUMN-MAJOR order (`cx.x, cx.y, cx.z, cx.w, cy.x,
/// ...`) -- the layout `uniformMatrix4fv` takes with `transpose = false`.
pub def mat4_to_list (m : Mat4) : List F64 :=
    [m.cx.x, m.cx.y, m.cx.z, m.cx.w,
     m.cy.x, m.cy.y, m.cy.z, m.cy.w,
     m.cz.x, m.cz.y, m.cz.z, m.cz.w,
     m.cw.x, m.cw.y, m.cw.z, m.cw.w]

/// The determinant threshold below which a matrix is treated as singular.
def mat4_singular_eps : F64 := 0.000000000001

/// The general 4x4 inverse by 2x2 sub-determinants (Laplace expansion), or
/// `none` when the matrix is singular. `aRC` below is row R, column C, so
/// column `cy` holds `a01 a11 a21 a31`.
pub def mat4_inverse (m : Mat4) : Option Mat4 :=
    let a00 : F64 := m.cx.x in
    let a10 : F64 := m.cx.y in
    let a20 : F64 := m.cx.z in
    let a30 : F64 := m.cx.w in
    let a01 : F64 := m.cy.x in
    let a11 : F64 := m.cy.y in
    let a21 : F64 := m.cy.z in
    let a31 : F64 := m.cy.w in
    let a02 : F64 := m.cz.x in
    let a12 : F64 := m.cz.y in
    let a22 : F64 := m.cz.z in
    let a32 : F64 := m.cz.w in
    let a03 : F64 := m.cw.x in
    let a13 : F64 := m.cw.y in
    let a23 : F64 := m.cw.z in
    let a33 : F64 := m.cw.w in
    let s0 : F64 := a00 * a11 - a10 * a01 in
    let s1 : F64 := a00 * a12 - a10 * a02 in
    let s2 : F64 := a00 * a13 - a10 * a03 in
    let s3 : F64 := a01 * a12 - a11 * a02 in
    let s4 : F64 := a01 * a13 - a11 * a03 in
    let s5 : F64 := a02 * a13 - a12 * a03 in
    let c5 : F64 := a22 * a33 - a32 * a23 in
    let c4 : F64 := a21 * a33 - a31 * a23 in
    let c3 : F64 := a21 * a32 - a31 * a22 in
    let c2 : F64 := a20 * a33 - a30 * a23 in
    let c1 : F64 := a20 * a32 - a30 * a22 in
    let c0 : F64 := a20 * a31 - a30 * a21 in
    let det : F64 := s0 * c5 - s1 * c4 + s2 * c3 + s3 * c2 - s4 * c1 + s5 * c0 in
    if f64_abs det < mat4_singular_eps
    then Option.none
    else
        let k : F64 := 1.0 / det in
        Option.some
            { cx := vec4 ((a11 * c5 - a12 * c4 + a13 * c3) * k)
                         ((a12 * c2 - a10 * c5 - a13 * c1) * k)
                         ((a10 * c4 - a11 * c2 + a13 * c0) * k)
                         ((a11 * c1 - a10 * c3 - a12 * c0) * k),
              cy := vec4 ((a02 * c4 - a01 * c5 - a03 * c3) * k)
                         ((a00 * c5 - a02 * c2 + a03 * c1) * k)
                         ((a01 * c2 - a00 * c4 - a03 * c0) * k)
                         ((a00 * c3 - a01 * c1 + a02 * c0) * k),
              cz := vec4 ((a31 * s5 - a32 * s4 + a33 * s3) * k)
                         ((a32 * s2 - a30 * s5 - a33 * s1) * k)
                         ((a30 * s4 - a31 * s2 + a33 * s0) * k)
                         ((a31 * s1 - a30 * s3 - a32 * s0) * k),
              cw := vec4 ((a22 * s4 - a21 * s5 - a23 * s3) * k)
                         ((a20 * s5 - a22 * s2 + a23 * s1) * k)
                         ((a21 * s2 - a20 * s4 - a23 * s0) * k)
                         ((a20 * s3 - a21 * s1 + a22 * s0) * k)
              : Mat4 }

/// The largest absolute difference between two matrices' entries.
pub def mat4_max_diff (a : Mat4) (b : Mat4) : F64 :=
    mat4_max_diff_go (mat4_to_list a) (mat4_to_list b) 0.0

#[terminating]
def mat4_max_diff_go (xs : List F64) (ys : List F64) (acc : F64) : F64 :=
    match xs {
        List.empty => acc,
        List.cons x xt =>
            match ys {
                List.empty => acc,
                List.cons y yt =>
                    let d : F64 := f64_abs (x - y) in
                    mat4_max_diff_go xt yt (if d > acc then d else acc)
            }
    }

#[test]
def test_mat3_identity_is_unit : Bool :=
    let v : Vec3 := vec3 1.0 2.0 3.0 in
    let r : Vec3 := mat3_mul_vec3 mat3_identity v in
    v3_dot r v > 13.9999 && v3_dot r v < 14.0001

#[test]
def test_mat3_mul_identity : Bool :=
    let m : Mat3 := mat3 (vec3 1.0 2.0 3.0) (vec3 4.0 5.0 6.0) (vec3 7.0 8.0 9.0) in
    let p : Mat3 := mat3_mul m mat3_identity in
    v3_dot p.cx m.cx > 13.9999 && v3_dot p.cz m.cz > 193.9999 && v3_dot p.cz m.cz < 194.0001

#[test]
def test_mat3_transpose_twice_is_identity : Bool :=
    let m : Mat3 := mat3 (vec3 1.0 2.0 3.0) (vec3 4.0 5.0 6.0) (vec3 7.0 8.0 9.0) in
    let t : Mat3 := mat3_transpose (mat3_transpose m) in
    v3_dot t.cx m.cx > 13.9999 && v3_dot t.cy m.cy > 76.9999

#[test]
def test_mat4_identity_is_unit : Bool :=
    let p : Vec3 := mat4_transform_point mat4_identity (vec3 4.0 5.0 6.0) in
    v3_dot p (vec3 4.0 5.0 6.0) > 76.9999 && v3_dot p (vec3 4.0 5.0 6.0) < 77.0001

#[test]
def test_mat4_translate_moves_point : Bool :=
    let p : Vec3 := mat4_transform_point (mat4_translate (vec3 10.0 20.0 30.0)) (vec3 1.0 0.0 0.0) in
    v3_dot p (vec3 11.0 20.0 30.0) > 0.5

#[test]
def test_mat4_translate_ignores_direction : Bool :=
    let d : Vec3 := mat4_transform_dir (mat4_translate (vec3 10.0 20.0 30.0)) (vec3 1.0 0.0 0.0) in
    v3_dot d (vec3 1.0 0.0 0.0) > 0.9999

#[test]
def test_mat4_scale : Bool :=
    let p : Vec3 := mat4_transform_point (mat4_scale (vec3 2.0 3.0 4.0)) (vec3 1.0 1.0 1.0) in
    v3_dot p (vec3 2.0 3.0 4.0) > 28.9999

#[test]
def test_mat4_mul_identity : Bool :=
    let m : Mat4 := mat4_trs (vec3 1.0 2.0 3.0) (quat_from_axis_angle (vec3 0.0 1.0 0.0) 0.6) (vec3 2.0 2.0 2.0) in
    let r : Mat4 := mat4_mul m mat4_identity in
    let p : Vec3 := mat4_transform_point r (vec3 1.0 0.0 0.0) in
    let q : Vec3 := mat4_transform_point m (vec3 1.0 0.0 0.0) in
    v3_dot (v3_sub p q) (v3_sub p q) < 0.0001

#[test]
def test_mat4_rotation_from_quat_z90 : Bool :=
    let m : Mat4 := mat4_rotate_axis_angle (vec3 0.0 0.0 1.0) 1.5707963267948966 in
    let r : Vec3 := mat4_transform_dir m (vec3 1.0 0.0 0.0) in
    v3_dot r (vec3 0.0 1.0 0.0) > 0.9999

#[test]
def test_mat4_transpose_twice : Bool :=
    let m : Mat4 := mat4_translate (vec3 1.0 2.0 3.0) in
    let t : Mat4 := mat4_transpose (mat4_transpose m) in
    let p : Vec3 := mat4_transform_point t (vec3 0.0 0.0 0.0) in
    v3_dot p (vec3 1.0 2.0 3.0) > 13.9999 && v3_dot p (vec3 1.0 2.0 3.0) < 14.0001

#[test]
def test_mat4_perspective_maps_near_to_minus_one : Bool :=
    // A point on the near plane at the center of the view goes to z = -1.
    let m : Mat4 := mat4_perspective 1.5 1.5 1.0 100.0 in
    let clip : Vec4 := mat4_mul_vec4 m (vec4 0.0 0.0 (0.0 - 1.0) 1.0) in
    let ndc_z : F64 := clip.z / clip.w in
    let d : F64 := ndc_z + 1.0 in
    let ad : F64 := if d < 0.0 then 0.0 - d else d in
    ad < 0.0001

#[test]
def test_mat4_look_at_puts_eye_at_origin : Bool :=
    let eye : Vec3 := vec3 5.0 3.0 2.0 in
    let m : Mat4 := mat4_look_at eye (vec3 0.0 0.0 0.0) (vec3 0.0 1.0 0.0) in
    let p : Vec3 := mat4_transform_point m eye in
    v3_dot p p < 0.0001

#[test]
def test_mat4_look_at_center_is_forward : Bool :=
    let m : Mat4 := mat4_look_at (vec3 0.0 0.0 5.0) (vec3 0.0 0.0 0.0) (vec3 0.0 1.0 0.0) in
    // The camera looks down -z in view space, so the world origin lands on -z.
    let p : Vec3 := mat4_transform_point m (vec3 0.0 0.0 0.0) in
    p.z < (0.0 - 4.9999)

#[test]
def test_mat4_to_mat3_drops_translation : Bool :=
    let m : Mat4 := mat4_translate (vec3 9.0 9.0 9.0) in
    let m3 : Mat3 := mat4_to_mat3 m in
    let v : Vec3 := vec3 1.0 0.0 0.0 in
    let r : Vec3 := mat3_mul_vec3 m3 v in
    v3_dot r v > 0.9999

#[test]
def test_mat4_to_list_is_column_major : Bool :=
    let xs : List F64 := mat4_to_list (mat4_translate (vec3 7.0 8.0 9.0)) in
    match List.get 12 xs {
        Option.some tx => F64.beq tx 7.0 && I64.beq (List.length (mat4_to_list mat4_identity)) 16,
        Option.none => false
    }

#[test]
def test_mat4_inverse_of_identity : Bool :=
    match mat4_inverse mat4_identity {
        Option.some inv => mat4_max_diff inv mat4_identity < 0.0000001,
        Option.none => false
    }

#[test]
def test_mat4_inverse_times_self_is_identity : Bool :=
    let m : Mat4 := mat4_trs (vec3 1.0 2.0 3.0) (quat_from_axis_angle (vec3 0.0 1.0 0.0) 0.6) (vec3 2.0 3.0 4.0) in
    match mat4_inverse m {
        Option.some inv =>
            let i : Mat4 := inv in
            mat4_max_diff (mat4_mul m i) mat4_identity < 0.000001
                && mat4_max_diff (mat4_mul i m) mat4_identity < 0.000001,
        Option.none => false
    }

#[test]
def test_mat4_inverse_of_a_projection : Bool :=
    let m : Mat4 :=
        mat4_mul (mat4_perspective 1.0 1.5 0.1 100.0)
                 (mat4_look_at (vec3 3.0 4.0 5.0) (vec3 0.0 0.0 0.0) (vec3 0.0 1.0 0.0)) in
    match mat4_inverse m {
        Option.some inv => mat4_max_diff (mat4_mul m inv) mat4_identity < 0.00001,
        Option.none => false
    }

#[test]
def test_mat4_inverse_of_a_singular_matrix_is_none : Bool :=
    match mat4_inverse (mat4_scale (vec3 1.0 0.0 1.0)) {
        Option.some _ => false,
        Option.none => true
    }
