# Forge Studio — native display

The desktop counterpart of `motes/forge-studio`. A Canopy `Element` view over
`forge_studio_core`, in an SDL3 window, built by `monad build` (Monad's native
LLVM backend).

## Status

M0/M1 chrome landed: the built-in sample (or a `.gltf`/`.glb` path on the command
line / in the Path field), the hierarchy tree, the inspector, the plugin
panel and manager, and the status bar. Text is drawn through
`src/studio_text.mo` with correctly oriented glyph masks (canopy_raster's own
text path mirrors every row; PLAN.md G34), the canvas is logical-sized (G35),
and the window reflows on resize by recreating it at the new size (G36). The
centre pane is a placeholder for the 3D viewport, which is the next cut (see
"The viewport/MLIR seam" below).

The web display (`motes/forge-studio`) is unchanged and remains the M0/M1
reference for the model's content.

## Shape

| Module | What it is |
|---|---|
| `src/model.mo` | pure: `StudioModel`, `StudioMsg`, `StudioFx`, `update`, the tree/inspector/status strings. Native-tested without SDL. |
| `src/view.mo` | pure: the Canopy `Element StudioMsg` tree. Tested with `canopy::headless::layout_frame`. |
| `src/studio_text.mo` | SDL-free text: corrected glyph masks from `canopy_text` outlines + `canopy_raster`'s public coverage helpers, the mask cache, the primitive walk, the orientation probe. |
| `src/shell.mo` | IO: the SDL3 window, event routing/painting, file loading, resize, and the offscreen pixel probe. The only file that reaches SDL3/`canopy_desktop`. |
| `src/main.mo` | argv (`[path]`, `--quit-after <ms>`, `--smoke`) and the two run modes. |
| `src/tests/` | model, view and text tests; `monad test` never links SDL. |

`src/lib.mo` re-exports `model`, `view` and `studio_text` (all SDL-free), so the
native test binary never sees `#[extern "c"]`/SDL.

## Why a local shell loop

`canopy_desktop::run_widgets` is the standard loop, but its `update` cannot
perform IO (opening a file is an effect) and it does not expose raw pointer/key
events (the viewport cut needs coordinates). `shell.mo` therefore reuses the
public pieces — `shell.to_canopy` (SDL → Canopy event), `canopy::dispatch`
(widget state/messages), `shell.frame_prims` (themed display list),
`shell.show` and our own `studio_text` painter — in a loop of about 250 lines.
If Canopy gains a `Program.on_event`/effect seam, replace this loop and delete
the duplicate.

One deliberate difference from the stock loop: text is painted through
`studio_text`, not `paint_font`. `canopy_raster::mask_row` accumulates a row
left-to-right and returns the accumulator without reversing it, so every
canopy-rasterized glyph is mirrored inside its box; `studio_text` builds the
mask with the row reversed, caches it per `(gid, px)`, and blends it with the
same `Canvas.blend`/`coverage_frac` pair. The font is parsed once and threaded
through the renderer, so a frame does not re-parse it.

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

**Why no kernel yet.** The MLIR backend at the `85b011a7` pin now lowers the
memref write path (a writable `#[kernel]` returns `IO Unit`, `Buf` load/store,
and one counted `scf.for` walk), and `motes/kernel_example` runs saxpy and
matmul through it. A glyph blit is still not expressible: every explicit `I64`
parameter is a call-site-literal dimension, and the emitter has no
`U8`↔`I64` casts, so byte pixels in the `Buf U8` canvas cannot enter
arithmetic (PLAN.md G37). The intended first kernel remains the per-frame
coverage blend (or, later, the viewport rasterizer); both need that subset
extension. `mlir-opt`/`mlir-translate`/`llc` also need to be on `PATH` (add
`pkgs.llvmPackages.mlir` to `devenv.nix` then).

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

- 33/33 native tests (`monad test motes/forge-studio-native`, with the G2
  lock copy): 20 model, 6 text (`src/tests/text_tests.mo`) and 7 view.
- The text tests pin the mask orientation (`F` at 48 px: a fully covered pixel
  whose mirror is empty), the coverage agreement with `pixel_coverage`, the
  `(gid, px)` cache, a clip on/off painter, and the one-mask-per-glyph cache
  through the primitive walk.
- `monad script native-smoke`: `forge-studio: text orientation upright`, then
  the four probes (`node-0#button`, `inspector#card`, `statusbar#card`, a blank
  corner) all `ok`, `pixels OK`.
- `--smoke` on the `gltf-convert` output of
  `games/mo-venture/web/levels/1.gltf` (`/tmp/2.glb`): `status=ready nodes=51`,
  `text orientation upright`, the same four probes pass.
- `monad script web-smoke studio` passes at the same pin (`webgl2`, `webgl1`,
  and the no-context mode), so the monad pin move did not disturb the web
  build.

## Deferred

- The 3D viewport, orbit/pan/zoom, and click-picking (`FramePlan` → the
  native software executor), and the first `#[kernel]` (blocked by G37).
- True HiDPI (the `sdl3` window flag + a texture at pixel size, G35); text
  truncation/clipping for over-long names; the `text_input` theme ink (G38).
- URL loading (the native build reads a path; the web build keeps `Fetch`).
- Textures, skins, animations, morph targets and external `.bin` — the
  importer's existing limits, unchanged.
- A native audio backend (not part of the viewer).
