# Forge Studio — native display

The desktop counterpart of `motes/forge-studio`. A Canopy `Element` view over
`forge_studio_core`, in an SDL3 window, built by `monad build` (Monad's native
LLVM backend).

## Status

M0/M1 chrome landed: the built-in sample (or a `.gltf`/`.glb` path on the command
line / in the Path field), the hierarchy tree, the inspector, the plugin
panel and manager, and the status bar. Text is painted through canopy's own
registered-font path (`shell.paint_font_images`; the raster mask is upright at
this pin), the canvas is logical-sized (G35), and the window reflows on resize
by recreating it at the new size (G36). The centre pane is a placeholder for
the 3D viewport, which is the next cut (see "The viewport/MLIR seam" below).

The web display (`motes/forge-studio`) is unchanged and remains the M0/M1
reference for the model's content.

## Shape

| Module | What it is |
|---|---|
| `src/model.mo` | pure: `StudioModel`, `StudioMsg`, `StudioFx`, `update`, the tree/inspector/status strings. Native-tested without SDL. |
| `src/view.mo` | pure: the Canopy `Element StudioMsg` tree. Tested with `canopy::headless::layout_frame`. |
| `src/shell.mo` | IO: the SDL3 window, event routing/painting, file loading, resize, and the offscreen pixel probe. The only file that reaches SDL3/`canopy_desktop`. |
| `src/main.mo` | argv (`[path]`, `--quit-after <ms>`, `--smoke`) and the two run modes. |
| `src/tests/` | model, view and text tests; `monad test` never links SDL. |

`src/lib.mo` re-exports the pure `model` and `view`, so the native test binary
never sees `#[extern "c"]`/SDL.

## Why a local shell loop

`canopy_desktop::run_widgets` is the standard loop, but its `update` cannot
perform IO (opening a file is an effect) and it does not expose raw pointer/key
events (the viewport cut needs coordinates). `shell.mo` therefore reuses the
public pieces — `shell.to_canopy` (SDL → Canopy event),
`canopy::dispatch_metrics` (widget state/messages), `shell.frame_prims` (themed
display list), `shell.paint_font_images` (glyphs) and `shell.show` — in a loop
of about 250 lines. It mirrors the stock loop's order: record scroll extents,
lay out with `layout_frame_state`, route, sync SDL text input on focus changes,
fold messages, paint. If Canopy gains a `Program.on_event`/effect seam, replace
this loop and delete the duplicate.

The face is parsed once (`the_font unit`) and threaded through the loop:
`canopy_text::font` rebuilds its tables on every call, and canopy's own
`Program` carries the face for the same reason.

## Whole-program name collisions

Mixing Forge and Canopy in one native program exposes bare-name clashes that
`monad check` does not see per-mote (PLAN.md's G19/G25 family):

- `Color` was declared by both `forge_render::command` and
  `canopy_paint::color` → the Forge type is now `RenderColor`.
- `Transform` was declared by both `forge_scene::scene` and
  `canopy_text::glyf` → the Forge type is now `NodeTransform`.
- `close` was declared by `forge_render::light` (a private epsilon check) and
  `sdl3::window` → the light helper is now `close_enough`.
- `Walk` was declared privately by `forge_gltf::scene_in` and
  `canopy::render` (new at `1694892b`) → the importer's walk state is now
  `SceneWalk`; without the rename the view test driver cannot elaborate either
  type.
- The bare `dispatch` used to resolve to `canopy_desktop::desktop`'s
  window-opening `dispatch (w : Window) ...`; at the `1694892b` pin it is
  private, so the shell calls `canopy::event::dispatch_metrics m …` directly.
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

**Why no kernel yet.** The MLIR backend at the `7a9bd5e2` pin lowers the
memref write path (a writable `#[kernel]` returns `IO Unit`, `Buf` load/store,
and one counted `scf.for` walk), and it now carries the verification tooling:
per-kernel probe modules, `monad kernels --probe-dir`, `mlir-runner -e`, a
kill-gate bench, and `MONAD_KERNEL=off`. It also fixes the inlined
buffer-read `Pair` destructure (`iota_buf_pair`), so a kernel's
`Buf.get_*` lowers. The shape limits remain: a `Buf`'s shape still comes
only from call-site integer literals (`first_site_dims`), so the
runtime-sized canvas and glyph masks cannot be kernel memrefs; and
`scalar.mo` emits no `U8`↔`I64` casts, so byte pixels cannot enter
arithmetic (PLAN.md G37). The intended first kernel remains the
per-frame coverage blend (or, later, the viewport rasterizer); both need that
subset extension. `mlir-opt`/`mlir-translate`/`llc` also need to be on `PATH`
(add `pkgs.llvmPackages.mlir` to `devenv.nix` then).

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

- 29/29 native tests (`monad test motes/forge-studio-native`, one root
  `mote.lock`): 20 model, 2 text (`src/tests/text_tests.mo`) and 7 view.
- The text tests pin canopy's mask orientation (`F` at 48 px: a fully covered
  pixel whose mirror is empty) and the painter (`State.with_font` +
  `draw_with`: ink on the stem, background at the mirror).
- `monad script native-smoke`: `status=ready nodes=3`, then the four probes
  (`node-0#button`, `inspector#card`, `statusbar#card`, a blank corner) all
  `ok`, `pixels OK`.
- `--smoke` on the `gltf-convert` output of
  `games/mo-venture/web/levels/1.gltf` (`/tmp/2.glb`): `status=ready nodes=51`,
  the same four probes pass.
- `monad script web-smoke studio` (and `all`) pass at the same pin, so the
  monad pin move did not disturb the web builds.

## Deferred

- The 3D viewport, orbit/pan/zoom, and click-picking (`FramePlan` → the
  native software executor), and the first `#[kernel]` (blocked by G37).
- True HiDPI (the `sdl3` window flag + a texture at pixel size, G35); text
  truncation/clipping for over-long names.
- URL loading (the native build reads a path; the web build keeps `Fetch`).
- Textures, skins, animations, morph targets and external `.bin` — the
  importer's existing limits, unchanged.
- A native audio backend (not part of the viewer).
