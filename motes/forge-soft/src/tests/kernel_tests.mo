// Native tests for the first `#[kernel]`: identity, translation and the full
// 64-vertex block. The same test runs against the lowered object when the MLIR
// tools are present and against the ordinary body otherwise, so it is the
// differential check Forge owns.

use std::list {}
use init::buf {Buf, Buf.get_f64, Buf.new_f64, Buf.set_f64}
use forge_math {mat4_identity, mat4_to_list, mat4_translate, vec3}
use lib::kernel {soft_transform_block}

#[terminating]
def zero_f64 (s : Shared (Buf F64)) (i : I64) (n : I64) : IO Unit :=
    if I64.gt i (n - 1)
    then IO.pure unit
    else do {
        let _ <- Buf.set_f64 (Shared.get s) i 0.0;
        zero_f64 s (i + 1) n
    }

#[terminating]
def write_list (xs : List F64) (i : I64) (s : Shared (Buf F64)) : IO Unit :=
    match xs {
        List.empty => IO.pure unit,
        List.cons v rest => do {
            let _ <- Buf.set_f64 (Shared.get s) i v;
            write_list rest (i + 1) s
        }
    }

/// `src[4i] = i`, `src[4i+3] = 1` for every vertex in the block.
#[terminating]
def fill_vertices (s : Shared (Buf F64)) (i : I64) : IO Unit :=
    if I64.gt i 63
    then IO.pure unit
    else do {
        let _x <- Buf.set_f64 (Shared.get s) (i * 4) (I64.to_f64 i);
        let _y <- Buf.set_f64 (Shared.get s) (i * 4 + 1) 0.0;
        let _z <- Buf.set_f64 (Shared.get s) (i * 4 + 2) 0.0;
        let _w <- Buf.set_f64 (Shared.get s) (i * 4 + 3) 1.0;
        fill_vertices s (i + 1)
    }

#[test]
def test_transform_translates_a_vertex : IO Bool := do {
    let src0 <- Buf.new_f64 256;
    let dst0 <- Buf.new_f64 256;
    let mat0 <- Buf.new_f64 16;
    let src : Shared (Buf F64) := Shared.of src0;
    let dst : Shared (Buf F64) := Shared.of dst0;
    let mat : Shared (Buf F64) := Shared.of mat0;
    let _z0 <- zero_f64 src 0 256;
    let _z1 <- zero_f64 dst 0 256;
    let _x <- Buf.set_f64 (Shared.get src) 0 1.0;
    let _y <- Buf.set_f64 (Shared.get src) 1 2.0;
    let _z <- Buf.set_f64 (Shared.get src) 2 3.0;
    let _w <- Buf.set_f64 (Shared.get src) 3 1.0;
    let _m <- write_list (mat4_to_list (mat4_translate (vec3 10.0 0.0 0.0))) 0 mat;
    let _k <- soft_transform_block 0 (Shared.get src) (Shared.get dst) (Shared.get mat)
        256 256 16;
    IO.pure (F64.beq (Buf.get_f64 dst 0) 11.0
        && F64.beq (Buf.get_f64 dst 1) 2.0
        && F64.beq (Buf.get_f64 dst 2) 3.0
        && F64.beq (Buf.get_f64 dst 3) 1.0)
}

#[test]
def test_transform_identity_covers_the_block : IO Bool := do {
    let src0 <- Buf.new_f64 256;
    let dst0 <- Buf.new_f64 256;
    let mat0 <- Buf.new_f64 16;
    let src : Shared (Buf F64) := Shared.of src0;
    let dst : Shared (Buf F64) := Shared.of dst0;
    let mat : Shared (Buf F64) := Shared.of mat0;
    let _z0 <- zero_f64 src 0 256;
    let _z1 <- zero_f64 dst 0 256;
    let _f <- fill_vertices src 0;
    let _m <- write_list (mat4_to_list mat4_identity) 0 mat;
    let _k <- soft_transform_block 0 (Shared.get src) (Shared.get dst) (Shared.get mat)
        256 256 16;
    IO.pure (F64.beq (Buf.get_f64 dst 0) 0.0
        && F64.beq (Buf.get_f64 dst 4) 1.0
        && F64.beq (Buf.get_f64 dst 252) 63.0
        && F64.beq (Buf.get_f64 dst 255) 1.0)
}
