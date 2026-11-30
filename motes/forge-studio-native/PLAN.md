# Forge Studio — native display

The desktop counterpart of `motes/forge-studio`. A Canopy `Element` view over
`forge_studio_core`, in an SDL3 window, built by `monad build` (Monad's native
LLVM backend).

## Status

M0/M1 chrome landed: the built-in sample (or a `.gltf`/`.glb` path on the command
line / in the Path field), the hierarchy tree, the inspector, the plugin
panel and manager, and the status bar. The centre pane is a placeholder for
the 3D viewport, which is the next cut (see "The viewport/MLIR seam" below).

The web display (`motes/forge-studio`) is unchanged and remains the M0/M1
reference for the model's content.

## Shape

| Module | What it is |
|---|---|
| `src/model.mo` | pure: `StudioModel`, `StudioMsg`, `StudioFx`, `update`, the tree/inspector/status strings. Native-tested without SDL. |
| `src/view.mo` | pure: the Canopy `Element StudioMsg` tree. Tested with `canopy::headless::layout_frame`. |
| `src/shell.mo` | IO: the SDL3 window, event routing/painting, file loading, and the offscreen pixel probe. The only file that reaches SDL3/`canopy_desktop`. |
| `src/main.mo` | argv (`[path]`, `--quit-after <ms>`, `--smoke`) and the two run modes. |
| `src/tests/` | model and view tests; `monad test` never links SDL. |

`src/lib.mo` re-exports only `model` and `view`, so the native test binary
never sees `#[extern "c"]`/SDL.

## Why a local shell loop

`canopy_desktop::run_widgets` is the standard loop, but its `update` cannot
perform IO (opening a file is an effect) and it does not expose raw pointer/key
events (the viewport cut needs coordinates). `shell.mo` therefore reuses the
public pieces — `shell.to_canopy` (SDL → Canopy event), `canopy::dispatch`
(widget state/messages), `shell.frame_prims` (themed display list),
`shell.paint_font` (real glyphs) and `shell.show` — in a loop of about 200
lines. If Canopy gains a `Program.on_event`/effect seam, replace this loop and
delete the duplicate.

One deliberate difference from the stock loop: text is painted through
`paint_font` with the bundled Nunito face, so the live window shows real glyphs
rather than `canopy_raster`'s placeholder boxes.

## Whole-program name collisions

Mixing Forge and Canopy in one native program exposes bare-name clashes that
`monad check` does not see per-mote (PLAN.md's G19/G25 family):

- `Color` was declared by both `forge_render::command` and
  `canopy_paint::color` → the Forge type is now `RenderColor`.
- `Transform` was declared by both `forge_scene::scene` and
  `canopy_text::glyf` → the Forge type is now `NodeTransform`.
- `close` was declared by `forge_render::light` (a private epsilon check) and
  `sdl3::window` → the light helper is now `close_enough`.
- The bare `dispatch` in a shell can resolve to `canopy_desktop::desktop`'s
  window-opening `dispatch (w : Window) ...`; `shell.mo` binds it through the
  typed `route_dispatch` wrapper.
- `run` collides with `canopy_desktop::run`; the shell's entry point is
  `run_studio`. `Outcome` collides with `canopy_desktop::Outcome`; the shell's
  is `StudioOutcome`.

These are recorded in the root PLAN.md gap table. The type renames are public
API changes in Forge; the web display/games were updated in the same change.

## The viewport/MLIR seam

The next cut adds the centre pane:

1. `forge-render`'s `FramePlan` is already the backend-neutral contract. A
   native `forge-soft` mote executes it into an RGBA8 `Buf U8` with a depth
   buffer — flat/unlit shading is enough for the current glTF importer, which
   has no textures.
2. The buffer is registered in `canopy_raster`'s `ImageStore` and drawn by an
   `Element.image` in the viewport pane; the pane's rect comes from the
   `canopy::headless` layout, so resizing is a new image handle and a new
   camera aspect.
3. The raster inner loops (triangle setup, edge/coverage, depth test, span
   write) are written as `Buf`-parameterized functions with the scalar
   signatures the `#[kernel]` subset accepts.

**Why no kernel yet.** Monad's MLIR backend lowers scalar `#[kernel]` defs
only; the memref write path (`Buf` load/store and counted loops) is the next
Phase 2 item in `plans/bootstrapping/mlir-codegen.md` and is not landed at
this pin (`motes/kernel_example` says so). Marking the rasterizer `#[kernel]`
before that would not compile. When it lands, the hot loop is already shaped
for it; the differential gate is the ordinary Monad body as `__ref`.

No MLIR kernel is used in this cut. The native binary is compiled by Monad's
LLVM backend (`monad build`); MLIR is the kernel/accelerator backend, not a
whole-program one.

## Build and run

From the repo root, inside `devenv shell` (SDL3 is in the dev shell now):

```sh
monad build motes/forge-studio-native --bin forge-studio \
    -o "$PWD/target/native/forge-studio"
SDL_VIDEO_DRIVER=offscreen LD_LIBRARY_PATH=$(pkg-config --variable=libdir sdl3) \
    ./target/native/forge-studio --smoke          # CI pixel gate
LD_LIBRARY_PATH=$(pkg-config --variable=libdir sdl3) \
    ./target/native/forge-studio [scene.gltf|.glb] # real window
```

`monad script native-smoke` does the build and the offscreen probe in one step
(`NO_BUILD=1` reuses the last build).

## Verified

- 25/25 native `model`/`view` tests (`monad test motes/forge-studio-native`,
  with the G2 lock copy).
- `monad script native-smoke`: four probes (`node-0#button`,
  `inspector#card`, `statusbar#card`, a blank corner) all `ok`, `pixels OK`.
- `--smoke` on `games/mo-venture/web/levels/1.gltf`: `source=... status=ready
  nodes=51`, then the same four probes pass.
- `monad script web-smoke studio` and `web-smoke demo` pass at the same pin,
  so the `RenderColor`/`NodeTransform` renames and the `OakProgram`/
  `OakCommand` migration did not disturb the browser builds.

## Deferred

- The 3D viewport, orbit/pan/zoom, and click-picking (`FramePlan` → the
  native software executor).
- URL loading (the native build reads a path; the web build keeps `Fetch`).
- Textures, skins, animations, morph targets and external `.bin` — the
  importer's existing limits, unchanged.
- A native audio backend (not part of the viewer).
