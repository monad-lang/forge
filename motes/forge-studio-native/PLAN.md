# Forge Studio — native display

The desktop counterpart of `motes/forge-studio`. A Canopy `Element` view over
`forge_studio_core`, in an SDL3 window, built by `monad build` (Monad's native
LLVM backend).

## Status

M0/M1 chrome and the M2 3D viewport landed: the built-in sample (or a
`.gltf`/`.glb` path on the command line / in the Path field), the hierarchy
tree, the inspector, the plugin panel and manager, the status bar, and a live
centre pane that executes `forge-render`'s `FramePlan` through the CPU
`forge-soft` executor. Text is painted through canopy's own registered-font
path (`shell.paint_font_images`; the raster mask is upright at this pin), the
canvas is logical-sized (G35), and the window reflows on resize by recreating
it at the new size (G36). The binary's argv is a clap spec (`--help`,
`--quit-after`, `--smoke`), and every script CLI now uses the same parser.

The web display (`motes/forge-studio`) is unchanged and remains the M0/M1
reference for the model's content.

## Shape

| Module | What it is |
|---|---|
| `src/model.mo` | pure: `StudioModel`, `StudioMsg`, `StudioFx`, `update`, the tree/inspector/status strings. Native-tested without SDL. |
| `src/view.mo` | pure: the Canopy `Element StudioMsg` tree. Tested with `canopy::headless::layout_frame`. |
| `src/shell.mo` | IO: the SDL3 window, event routing/painting, file loading, resize, the viewport compositor (`ViewportCache`, `ImageStore`), viewport navigation/picking, and the offscreen pixel + viewport-ink probe. The only file that reaches SDL3/`canopy_desktop`. |
| `src/main.mo` | the clap spec (`[scene]`, `--quit-after <ms>`, `--smoke`, `--help`) and the two run modes. |
| `motes/forge-soft` | the backend: `FramePlan` -> RGBA8 + depth. Pure of Canopy; its per-draw vertex transform is Forge's first `#[kernel]`. |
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

## The viewport

The centre pane is a two-pass paint (documented in AGENTS.md's layout rules):

1. `forge-soft` executes the plan. `soft_render_plan` clears an RGBA8 `Buf U8`
   and a `Buf F64` depth buffer, runs the per-draw 4x4 vertex kernel over
   64-vertex blocks, clips each triangle against the near plane, projects it,
   culls back faces, fills with edge functions, depth-tests, and shades flat
   (hemisphere ambient + one sun; unlit draws show the tint). It reuses
   `forge-render`'s `Assets`, `FramePlan`, `Light` and `MeshData` and names no
   window.
2. The shell finds the keyed `viewport#image` rect from the layout, rasterizes
   at that size (half size during a drag), wraps the pixels with
   `canopy_raster::Image.of_parts`, registers them in a fresh `ImageStore`
   (handle 1), sets the handle on the model, and repaints. `ViewportCache`
   skips the raster when the orbit, document revision and pane size are
   unchanged, so chrome-only events cost little.

Input is handled by the shell from the raw `canopy::Event`s: right-drag orbits
(`studio_orbit_rotate`), middle-drag pans (`studio_orbit_pan`), the wheel zooms
(`studio_orbit_zoom`), and a left click casts `studio_pick` and selects the
node. The camera and the pick live in `forge-studio-core/src/camera.mo`, so
both are native-tested; the web Studio still uses `forge_app`'s orbit.

**The first kernel.** `soft_transform_block` transforms one 64-vertex block by
a 16-float column-major matrix. `base` is an ordinary scalar before the
buffers, which is how a runtime block offset coexists with the literal
dimensions `256 256 16` the ABI requires. The counted walk has the one
permitted shape; the ordinary body is the fallback when the MLIR tools are
absent and the differential oracle when they are not. `monad kernels
motes/forge-soft/src/render.mo -v` reports it ready, and `monad build -v`
prints `kernel: forge_soft.kernel::soft_transform_block` and links the
lowered object.

**Performance.** This cut: `ViewportCache` skips the raster when the camera,
document revision and pane size are unchanged; the loop blocks on events when
idle (a 16 ms timeout only while a `--quit-after` budget or a resize is
pending); a drag renders at a third of the pane's resolution and the release
repaints full; and the vertex pass runs through the kernel. `--smoke` prints
the first render's milliseconds (`viewport 568x686, ink=38084, ~300 ms` on this machine).
The clear was the first measurable cost: filling a row and `memmove`-ing it
per row took the sample from 1380 ms to 355 ms; the remaining fill is bounded
by the runtime call per pixel (`Buf.get_f64` + four `_own` byte stores + the
depth store), not by allocation. Next, in expected order for larger scenes:
pack each mesh into `Buf F64` once per document instead of per render, write
flat colour runs with one native span call (a `Buf` fill/span primitive does
not exist yet), cull draws against the frustum with `mesh_bounds`, and upload
only damaged rects (the pinned `sdl3::upload` is whole-texture, so that needs
a binding first).

**What a kernel still cannot do.** The pixel path stays ordinary Monad: a
`Buf`'s memref shape comes from call-site integer literals, so a runtime-sized
canvas cannot be one, and `scalar.mo` has no `U8`↔`I64` casts, so byte pixels
cannot enter arithmetic (PLAN.md G37). GPU execution (`--gpu-chip`) and the
Phase 6 structured linalg path exist in monad but Forge builds neither; the
viewport's kernel is a CPU accelerator.

## Build and run

From the repo root, inside `devenv shell` (SDL3 is in the dev shell now):

```sh
monad build motes/forge-studio-native --bin forge-studio \
    -o "$PWD/target/native/forge-studio"
SDL_VIDEO_DRIVER=offscreen ./target/native/forge-studio --smoke  # pixel gate + viewport ink
./target/native/forge-studio [scene.gltf|.glb]                   # real window
```

The devshell exports SDL3's libdir and its matching `libjack2` on
`LD_LIBRARY_PATH` (see the root `devenv.nix` and AGENTS.md), so no run line
needs to set it. `monad script native-smoke` does the build and the offscreen
probe in one step (`NO_BUILD=1` or `-- --no-build` reuses the last build).
`--help` prints the clap-generated usage.

## Verified

- 33/33 native tests (`monad test motes/forge-studio-native`, one root
  `mote.lock`): 23 model (including orbit messages and a projected-cube pick),
  2 text (`src/tests/text_tests.mo`) and 8 view (including the keyed viewport
  image).
- The text tests pin canopy's mask orientation (`F` at 48 px: a fully covered
  pixel whose mirror is empty) and the painter (`State.with_font` +
  `draw_with`: ink on the stem, background at the mirror).
- `monad script native-smoke`: `status=ready nodes=3`, then
  `viewport 568x686, ink=38084` (the sample's two cubes), the four probes
  (`node-0#button`, `inspector#card`, `statusbar#card`, a blank corner) all
  `ok`, `pixels OK`. `forge-studio --quit-after 300` under the offscreen
  driver runs the loop and exits.
- `monad kernels motes/forge-soft/src/render.mo -v` reports
  `soft_transform_block ... ok`; the native build log prints the kernel line
  and links `target/kernel/<hash>.o`.
- `--smoke` on the `gltf-convert` output of
  `games/mo-venture/web/levels/1.gltf` (`/tmp/2.glb`): `status=ready nodes=51`,
  the same four probes pass.
- `monad script web-smoke studio` (and `all`) pass at the same pin, so the
  monad pin move did not disturb the web builds.

## Deferred

- Selection highlight/wireframe and a ground grid; textures, specular,
  shadows and fog (the importer has no textures; the rest are backend work).
- A kernel rasterizer (blocked by G37: dynamic `Buf` shapes, `U8` casts) and
  GPU/structured kernels for Forge.
- True HiDPI (the `sdl3` window flag + a texture at pixel size, G35); text
  truncation/clipping for over-long names.
- URL loading (the native build reads a path; the web build keeps `Fetch`).
- Textures, skins, animations, morph targets and external `.bin` — the
  importer's existing limits, unchanged.
- A native audio backend (not part of the viewer).
