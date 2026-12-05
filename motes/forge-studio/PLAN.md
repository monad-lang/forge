# Forge Studio

Forge has a renderer, an ECS, collision and a game runtime, but no editor.
Forge Studio is that editor: **web-first**, with a platform-neutral core so a
future "heavy" native app can reuse the document, editing and plugin logic.

## Shape

| Layer | Mote | What it is |
|---|---|---|
| Core | `motes/forge-studio-core` | pure, native-tested: `StudioDocument` (an imported glTF scene), node↔entity selection, mesh/material tables, the plugin registry and the built-in sample. |
| Web display | `motes/forge-studio` | `targets = ["web"]`: an Oak view over the core, a stable `<canvas>` viewport, `forge-webgl` frames, orbit/pan/zoom and picking. |
| Native display | `motes/forge-studio-native` | a native bin over the same core. Canopy `Element` chrome in an SDL3 window, plus a live 3D viewport through `motes/forge-soft` (`motes/forge-studio-native/PLAN.md`). |

The display seam is forge's existing one: the core produces a `World` +
`Assets`; `forge-render`'s `extract` → `frame_plan` is backend-neutral, and a
backend (`forge-webgl` now, a native executor later) only executes a
`FramePlan`. Editor chrome is Oak on the web; a native chrome would render the
same studio state through Canopy's `Element`/`Primitive` tree.

## Milestones

- **M0 — skeleton viewer (this change).** Import a glTF from the built-in
  sample or a URL; hierarchy with selection, inspector (name, index, entity,
  parent, TRS, mesh/material, extras), orbit/pan/zoom, click-to-select in the
  viewport, warnings for unsupported features.
- **M1 — plugin seam (this change).** A host-owned Loom-style registry
  (name, version, requires/provides, capabilities, panel slots, tool specs),
  one built-in `studio.scene-info` plugin and its panel; disable/enable.
- **M2 — editing.** Transform gizmos, undo/redo, save/export `.gltf`/`.glb`, a
  command model over `StudioDocument` (the document is already values the
  core can rewrite). Not in this change.
- **M3 — native heavy version (viewport landed).** `motes/forge-studio-native`
  runs the M0/M1 chrome and the M2 3D viewport in a Canopy/SDL3 window:
  `forge-soft` executes the same `FramePlan`, with orbit/pan/zoom and
  click-to-select. The per-draw vertex transform is Forge's first `#[kernel]`.
  Selection highlight, textures and shadows remain; see
  `motes/forge-studio-native/PLAN.md`.

## Plugins

Loom (`motes/loom`) mounts compile-time plugin values and proves a plugin's
`requires` against the host's `provides`; its `Reactor` needs fibers/channels
and is native-only. The browser cannot load code at run time, so studio keeps
the same contract as pure data:

- `StudioPlugin { name, version, requires, provides, capabilities, panels, tools }`;
- `studio_registry_add` validates names/ids/tool names and self-requires;
- `studio_registry_active` computes the requires/provides fixed point over
  the enabled plugins; `studio_registry_missing` reports what is unmet;
- panels name a slot (`left`, `right`, `bottom`, `toolbar`) and are mapped to
  an Oak view by a compile-time branch in the web app (a plugin is compiled
  into the same wasm module; capabilities are declarations, not a sandbox).

### Shuttle

`motes/shuttle` is a native agent harness with `ToolSpec { name, description,
schema }` and a `ToolRegistry`. It cannot link into wasm. `StudioToolSpec` is
the same three fields plus a capability declaration, so a future native
`services/forge-studio-agent` (Moon, like `services/forge-online`) can build a
shuttle `ToolRegistry` from the active plugins and expose the tools over HTTP;
the page would show a chat panel. No live agent is wired in M0/M1.

## glTF support and limitations

The reader (`forge-gltf`) supports glTF 2.0 with **embedded `data:` buffers**,
triangle primitives, `POSITION`/`NORMAL`/`TEXCOORD_0`, TRS or matrix nodes,
base-colour materials and `KHR_materials_unlit`. It does not read textures,
skins, morph targets, animations, interleaved views or external `.bin` files;
multi-primitive meshes import their first primitive. Studio shows these as
warnings in the Scene info panel/inspector rather than silently dropping them.

Local file opening in the browser is a follow-up: `web_wasm` at this pin
exposes file metadata but no `FileReader`/`Blob`/object-URL contents, so the
web M0 loads a URL or the built-in sample. Adding a read-file extern would
light up `Ui.file_input` without touching the core. The native display
(`motes/forge-studio-native`) opens a path directly (argv or its Path field)
and shows it in the live viewport.

## Risks

- The wasm heap is the limit for large scenes: the importer materialises F64
  vertex lists. The smoke keeps a 128 MiB ceiling and the sample is tiny.
- Oak has no docking/split-pane framework; the web M0 uses a fixed CSS grid.
  The native view uses fixed Canopy panes for the same reason. A real dock
  layout still wants `canopy_layout` rather than one-off constraints.
- Editing needs a stable node identity across saves; glTF node indices are
  stable within a document, which is what the selection stores.
