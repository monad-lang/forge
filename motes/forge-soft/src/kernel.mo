// forge-soft: the per-block vertex transform, Forge's first `#[kernel]`.
//
// A `FramePlan` draw is transformed by one 4x4 model-view-projection matrix.
// The renderer packs a draw's vertices as `x y z 1` into a flat `Buf F64`,
// calls this kernel once per 64-vertex block, and reads the clip-space result
// from `dst`. The call site's dimensions are the literals `256 256 16` (64
// vertices x 4 components, and the 16-float matrix), which is what the kernel
// ABI requires: a dimension's value comes from the call site, never from a
// runtime value.
//
// `base` is an ordinary scalar, not a dimension, because it appears before
// any `Buf`. That is how a runtime block offset coexists with the literal
// memref lengths.
//
// The matrix is column-major, the layout `forge_math.mat4_to_list` produces:
// `dst[r] = sum over c of mat[c * 4 + r] * src[c]`.
//
// `soft_transform_go` is the one counted index walk the subset permits. Since
// monad `065b1aa2` the walk threads the destination as an OWNED `Buf F64`
// (a write through a `Shared` handle is untypeable in the kernel subset), the
// sources are read through `Shared` handles, and each store sits in a bind
// action so the recogniser sees the recursive call in tail position with bare
// arguments -- the shape `motes/kernel_example`'s `saxpy_loop` carries
// upstream. When `mlir-opt`/`mlir-translate`/`llc` are on PATH the compiler
// links the lowered object beside the `__ref` body; when they are not, this
// ordinary body runs instead and the result is the same.

use init::buf {Buf, Buf.get_f64, Buf.set_f64_own}

/// Transform 64 vertices starting at float offset `base`.
///
/// The three `I64`s after the buffers are the memref lengths, one per buffer:
/// `ls`/`ld` are 256 (64 vertices x `x y z w`) and `lm` is 16. The kernel
/// returns the destination buffer it was given: the owned-destination model
/// threads `dst` through the walk and hands it back as the result.
#[kernel]
def soft_transform_block (base : I64) (src : Buf F64) (dst : Buf F64) (mat : Buf F64)
    (ls : I64) (ld : I64) (lm : I64) : IO (Buf F64) := do {
    let dst <- soft_transform_go dst (Shared.of src) (Shared.of mat) base 0;
    IO.pure dst
}

/// One vertex per step, 64 steps per block. The bound is a literal so the
/// walk is also GPU-mappable; the matrix loads are loop-invariant.
///
/// `#[partial]`, not `#[terminating]`: the recursion descends an `I64` index
/// toward a literal bound -- well-founded, but not a structural subterm, so
/// no measure the checker can read states it (`#[terminating i]` would be a
/// claim the walk refuses). `#[partial]` is the honest classification for an
/// index walk.
///
/// The destination is rebound under its parameter's name at every store: the
/// walk recogniser requires each non-index argument of the recursive call to
/// be that parameter unchanged BY NAME, so `dst1`/`dst2` spellings would not
/// recognise as a counted walk.
#[partial]
def soft_transform_go (dst : Buf F64) (src : Shared (Buf F64)) (mat : Shared (Buf F64))
    (base : I64) (i : I64) : IO (Buf F64) :=
    if I64.lt i 64
    then do {
        let at : I64 := base + i * 4;
        let x : F64 := Shared.read src (fn sb => Buf.get_f64 sb at);
        let y : F64 := Shared.read src (fn sb => Buf.get_f64 sb (at + 1));
        let z : F64 := Shared.read src (fn sb => Buf.get_f64 sb (at + 2));
        let w : F64 := Shared.read src (fn sb => Buf.get_f64 sb (at + 3));
        let m0 : F64 := Shared.read mat (fn mb => Buf.get_f64 mb 0);
        let m1 : F64 := Shared.read mat (fn mb => Buf.get_f64 mb 1);
        let m2 : F64 := Shared.read mat (fn mb => Buf.get_f64 mb 2);
        let m3 : F64 := Shared.read mat (fn mb => Buf.get_f64 mb 3);
        let m4 : F64 := Shared.read mat (fn mb => Buf.get_f64 mb 4);
        let m5 : F64 := Shared.read mat (fn mb => Buf.get_f64 mb 5);
        let m6 : F64 := Shared.read mat (fn mb => Buf.get_f64 mb 6);
        let m7 : F64 := Shared.read mat (fn mb => Buf.get_f64 mb 7);
        let m8 : F64 := Shared.read mat (fn mb => Buf.get_f64 mb 8);
        let m9 : F64 := Shared.read mat (fn mb => Buf.get_f64 mb 9);
        let m10 : F64 := Shared.read mat (fn mb => Buf.get_f64 mb 10);
        let m11 : F64 := Shared.read mat (fn mb => Buf.get_f64 mb 11);
        let m12 : F64 := Shared.read mat (fn mb => Buf.get_f64 mb 12);
        let m13 : F64 := Shared.read mat (fn mb => Buf.get_f64 mb 13);
        let m14 : F64 := Shared.read mat (fn mb => Buf.get_f64 mb 14);
        let m15 : F64 := Shared.read mat (fn mb => Buf.get_f64 mb 15);
        let x0 : F64 := m0 * x + m4 * y + m8 * z + m12 * w;
        let x1 : F64 := m1 * x + m5 * y + m9 * z + m13 * w;
        let x2 : F64 := m2 * x + m6 * y + m10 * z + m14 * w;
        let x3 : F64 := m3 * x + m7 * y + m11 * z + m15 * w;
        let dst <- IO.pure (Buf.set_f64_own dst at x0);
        let dst <- IO.pure (Buf.set_f64_own dst (at + 1) x1);
        let dst <- IO.pure (Buf.set_f64_own dst (at + 2) x2);
        let dst <- IO.pure (Buf.set_f64_own dst (at + 3) x3);
        soft_transform_go dst src mat base (i + 1)
    }
    else IO.pure dst
