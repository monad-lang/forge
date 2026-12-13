// forge-gltf: glTF 2.0 (`.gltf`, embedded buffers) import and export for
// forge meshes, materials and scenes. See `gltf.mo` for what is read and
// written, `jv.mo` for why it has its own JSON reader.

pub use lib::jv {
    Jv, jv_num, jv_int, jv_str, jv_bool, jv_arr, jv_obj, jv_nums, jv_ints, kv, jv_get, jv_members,
    jv_items, jv_as_num, jv_as_str, jv_as_bool, jv_num_or, jv_int_or, jv_str_or, jv_bool_or, jv_nums_of,
    jv_list_of, jv_write, jv_parse, jv_number_text, jv_quote, jv_put, jv_drop
}

pub use lib::bytes {
    f32_bits, f32_of_bits, f32_round, pow2, f32_bytes, u32_bytes, take_f32, take_uint, Took, drop_bytes,
    data_uri, data_uri_bytes, octet_prefix, b64_encode, b64_decode
}

pub use lib::glb {
    GlbChunks, glb_json, glb_bin, glb_parts, glb_read, glb_write, glb_magic_of_buf, glb_buf_text
}

pub use lib::gltf {
    GltfOut, gltf_empty, Added, added_gltf, added_index, gltf_add_mesh, gltf_add_material,
    gltf_add_image_uri, gltf_add_texture, gltf_add_material_textured, gltf_node,
    gltf_add_node, gltf_node_count, gltf_text, gltf_bin, gltf_glb,
    GltfIn, gltf_doc, gltf_read, gltf_read_glb, gltf_read_buf, gltf_doc_to_glb, gltf_to_glb,
    gltf_accessor, gltf_mesh, MeshCursor, mesh_cursor_empty, gltf_mesh_seq, NodeIn, node_name, node_mesh, node_local,
    node_children, node_extras, gltf_nodes, gltf_scene_roots, gltf_scene_extras, gltf_material_color,
    gltf_material_name, GltfTexture, gltf_texture_index, gltf_texture_scale_x, gltf_texture_scale_y,
    gltf_texture_uri, gltf_material_texture, gltf_world_matrices
}

pub use lib::world_io {world_to_gltf, world_to_glb}

pub use lib::scene_in {
    GltfImportNode, import_node_index, import_node_entity, import_node_parent,
    import_node_children, import_node_depth, import_node_name, import_node_mesh,
    import_node_material, import_node_local, import_node_extras,
    GltfImport, import_assets, import_world, import_roots, import_nodes, import_warnings,
    gltf_to_world, gltf_warnings
}
