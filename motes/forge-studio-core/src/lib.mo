// forge-studio-core: the platform-neutral studio document and plugins.
//
// The web app (`motes/forge-studio`) and a future native app import this
// surface; nothing here names a browser or a window.

pub use lib::document {
    StudioNode, studio_node, studio_node_index, studio_node_entity, studio_node_parent,
    studio_node_children, studio_node_depth, studio_node_name, studio_node_mesh,
    studio_node_material, studio_node_translation, studio_node_rotation, studio_node_scale,
    studio_node_local, studio_node_extras,
    StudioMesh, studio_mesh, studio_mesh_index, studio_mesh_name, studio_mesh_primitive_count,
    studio_mesh_vertex_count, studio_mesh_triangle_count,
    StudioMaterial, studio_material, studio_material_index, studio_material_name,
    studio_material_r, studio_material_g, studio_material_b, studio_material_a,
    studio_material_unlit, studio_material_roughness,
    StudioDocument, studio_document, studio_document_source, studio_document_assets,
    studio_document_world, studio_document_roots, studio_document_nodes,
    studio_document_meshes, studio_document_materials, studio_document_warnings,
    studio_document_scene_extras, studio_document_vertex_count, studio_document_triangle_count,
    studio_node_count, studio_rows, studio_node_at, studio_node_of_entity,
    studio_entity_of_node, studio_extras_text, studio_summary, studio_warnings_text
}

pub use lib::importer {
    studio_document_of_gltf, studio_document_of_gltf_buf, studio_document_of_import
}

pub use lib::registry {
    StudioPanelSlot, StudioCapability, StudioPanelSpec, StudioToolSpec, StudioPlugin,
    StudioRegistry, studio_panel, studio_panel_id, studio_panel_title, studio_panel_slot,
    studio_panel_order, studio_tool, studio_tool_name, studio_tool_description,
    studio_tool_schema, studio_plugin, studio_plugin_name, studio_plugin_version,
    studio_plugin_requires, studio_plugin_provides, studio_plugin_capabilities,
    studio_plugin_panels, studio_plugin_tools, studio_registry_empty, studio_registry_base,
    studio_registry_plugins, studio_registry_enabled, studio_registry_add,
    studio_registry_enable, studio_registry_disable, studio_registry_active,
    studio_registry_missing, studio_registry_panels, studio_registry_tools,
    studio_registry_tool, studio_registry_capabilities, studio_registry_allows
}

pub use lib::sample {
    studio_base_services, studio_scene_info_plugin, studio_sample_registry,
    studio_sample_gltf, studio_sample_document
}

pub use lib::camera {
    StudioOrbit, studio_orbit, studio_orbit_default,
    studio_orbit_target, studio_orbit_yaw, studio_orbit_pitch, studio_orbit_distance,
    studio_orbit_fovy, studio_orbit_eye, studio_orbit_rotate, studio_orbit_pan,
    studio_orbit_zoom, studio_orbit_same, studio_camera, studio_viewport_clear, studio_pick,
    studio_orbit_drag_speed, studio_orbit_zoom_speed, studio_orbit_pan_speed
}
