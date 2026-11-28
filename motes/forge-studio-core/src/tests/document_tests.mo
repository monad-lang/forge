// The studio document: the built-in sample's rows, roots, extras and summary.

use lib::{
    StudioDocument, StudioNode, studio_sample_document, studio_node_count, studio_node_at,
    studio_node_name, studio_node_parent, studio_node_of_entity,
    studio_document_roots, studio_rows, studio_extras_text, studio_summary
}
use forge_core::ecs {entity_id}

#[test]
def test_the_sample_has_three_rows_and_one_root : Bool :=
    match studio_sample_document {
        Result.err _ => false,
        Result.ok d0 =>
            let d : StudioDocument := d0 in
            studio_node_count d == 3
                && List.length (studio_document_roots d) == 1
                && List.length (studio_rows d) == 3
                && (match studio_node_at d 2 {
                        Option.some n0 =>
                            let n : StudioNode := n0 in
                            studio_node_name n == "rig"
                                && (match studio_node_parent n {
                                        Option.none => true,
                                        Option.some _ => false
                                    }),
                        Option.none => false
                    })
    }

#[test]
def test_rows_map_back_to_entities : Bool :=
    match studio_sample_document {
        Result.err _ => false,
        Result.ok d0 =>
            let d : StudioDocument := d0 in
            match studio_node_at d 1 {
                Option.none => false,
                Option.some n0 =>
                    let n : StudioNode := n0 in
                    let id : U64 := entity_id n.entity in
                    match studio_node_of_entity d id {
                        Option.some i => i == 1,
                        Option.none => false
                    }
            }
    }

#[test]
def test_extras_and_summary_come_through : Bool :=
    match studio_sample_document {
        Result.err _ => false,
        Result.ok d0 =>
            let d : StudioDocument := d0 in
            String.contains (studio_extras_text d 2) "hello"
                && String.contains (studio_summary d) "3 nodes"
                && String.contains (studio_summary d) "2 meshes"
    }
