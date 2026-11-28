// glTF -> StudioDocument: the sample's tables/totals, warnings, errors.

use lib::{
    StudioDocument, studio_sample_document, studio_document_meshes, studio_document_materials,
    studio_document_triangle_count, studio_document_warnings, studio_document_of_gltf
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
