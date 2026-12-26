// glTF -> StudioDocument: the sample's tables/totals, warnings, errors.

use std::buf {Buf}
use init::shared {Shared}
use init::clone {Clone}
use forge_gltf {gltf_to_glb}
use lib::{
    StudioDocument, studio_sample_document, studio_document_meshes, studio_document_materials,
    studio_document_triangle_count, studio_document_warnings, studio_document_of_gltf,
    studio_document_of_gltf_buf
}
use lib::sample {studio_sample_gltf}

#[terminating xs]
def importer_fill_buf (b : Buf U8) (xs : List U8) (i : I64) : Buf U8 :=
    match xs {
        List.empty => b,
        List.cons x rest => importer_fill_buf (Buf.set_u8_own b i x) rest (I64.add i 1i64)
    }

def importer_buf_of (xs : List U8) : IO (Shared (Buf U8)) :=
    match Clone.clone xs {
        Pair.pair xs_len xs_fill =>
            let n : I64 := List.length xs_len in
            let b : Buf U8 := Buf.new_u8_own n in
            let filled : Buf U8 := importer_fill_buf b xs_fill 0i64 in
            IO.pure (Shared.of filled)
    }

#[test]
def test_the_sample_has_two_meshes_and_materials : Bool :=
    match studio_sample_document {
        Result.err _ => false,
        Result.ok d0 =>
            let d : StudioDocument := d0 in
            List.length (studio_document_meshes d) == 2
                && List.length (studio_document_materials d) == 2
                && studio_document_triangle_count d > 0
                && List.length (studio_document_warnings d) == 0
    }

#[test]
def test_bad_text_is_an_error : Bool :=
    match studio_document_of_gltf "bad" "not json" {
        Result.err _ => true,
        Result.ok _ => false
    }

/// The sample re-emitted as `.glb` imports through the byte entry point and
/// keeps its two meshes.
#[test]
def test_the_sample_glb_imports : IO Bool := do {
    match (gltf_to_glb studio_sample_gltf) {
        Result.err _ => IO.pure false,
        Result.ok bytes => do {
            let b <- importer_buf_of bytes;
            match (studio_document_of_gltf_buf "sample.glb" b) {
                Result.err _ => IO.pure false,
                Result.ok d =>
                    IO.pure (List.length (studio_document_meshes d) == 2)
            }
        }
    }
}
