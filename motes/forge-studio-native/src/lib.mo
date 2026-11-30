// `forge_studio_native`'s library root -- bare `use forge_studio_native`
// resolves here.
//
// Only the pure half is re-exported. `shell.mo` reaches SDL3 and Canopy's
// desktop shell, so it is imported by `main.mo` directly and never by the
// native test binary (`src/lib.mo` is what `monad test` compiles).
pub use lib::model {
    StudioModel, StudioMsg, StudioFx,
    model_initial, model_sample, model_loaded, model_failed_load, update,
    glb_output_path, model_exported, model_export_failed,
    model_status, model_source, model_path, model_doc, model_registry,
    model_selected, model_plugins_open, model_error, model_notice,
    spaces, join_words, fmt3, mesh_label, material_label,
    node_name_text, node_row_text, node_entity_text, node_parent_text,
    node_translation_text, node_scale_text, summary_text, warnings_text,
    node_count_text, scene_counts_text, extras_text, active_plugin_names,
    tool_names, right_panels, panel_id, panel_title, plugins, plugin_enabled,
    plugin_line, registry_missing, node_rows, selected_node
}

pub use lib::view {studio_theme, view}

// Text is SDL-free (Canvas + canopy_text/raster only), so the native tests and
// the shell both reach it through here.
pub use lib::studio_text {
    StudioTextRenderer, TextGlyphMask, TextMaskCache,
    studio_text_renderer_make, studio_text_paint, studio_text_run, studio_text_probe,
    studio_text_glyph_mask, studio_text_coverage, text_probe_pixel
}
