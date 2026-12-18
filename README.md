# Forge

A game engine written in [Monad](https://github.com/monad-lang/monad), built
as a workspace of motes (`motes/forge-*`): an affine-safe ECS, a math
library, schedules, a scene graph, reactive signals, collision detection
with a character controller, a backend-neutral renderer, and a WebGL
backend. `games/mo-venture` is an example game built on it. See
[PLAN.md](PLAN.md) for the design and its status.

## Prerequisites

- [devenv](https://devenv.sh). The dev shell provides clang, lld and a
  static Boehm GC, and sets `MONAD_WEB_CC` for wasm builds. Run everything
  through `devenv shell -- <command>` or inside `devenv shell`.
- The `monad` toolchain on `PATH`.
- [Git LFS](https://git-lfs.com): Mo Venture's sound effects and music under
  `games/mo-venture/web/audio/` are LFS objects. Run `git lfs install` once
  and `git lfs pull` after cloning, or those files arrive as pointer text.
- For the browser demo:
  - a **monad checkout** next to this repo (`../monad`, or point
    `MONAD_SRC` at it) that has the `web_wasm` commit pinned in
    `mote.lock` (`git_commit`). The three web host JS files (`web.js`,
    `web_runtime.js`, `float_format.js`) are not shipped with the toolchain,
    so the build renders them from that checkout with its
    `scripts/gen-web-js.sh`. The checkout's generator inputs must match the
    pin (check out that rev there if the build says they differ);
  - `python3`, to serve the page. Any static file server works;
  - a browser with WebGL 1 or 2.

## Tests

```sh
devenv shell -- monad check -w     # typecheck every mote
devenv shell -- monad test -w      # native tests for every mote
devenv shell -- monad script native-smoke   # desktop pixel + viewport gate (SDL3 offscreen)
```

Run these from the repo root. Member-scoped commands such as
`monad test motes/forge-app` read the workspace root's `mote.lock`, so there
is only one lock and no copy is needed. The whole-workspace `test -w`
currently trips a known compiler name-resolution gap in `web_wasm`'s
`rtc.mo` (G28); the member tests and the web/native smokes are the working
gates until a pin carries the fix.

## Keeping the monad pin current

`mote.toml` tracks the monad repo's `main` (the `web_wasm` git
dependency), and `mote.lock` records the exact commit. Keep it current:

```sh
devenv shell -- monad update     # move mote.lock to upstream main's head
```

If the commit changed, check it out in the monad checkout
(`git_commit` in `mote.lock`), run `monad test -w` and
`monad script web-smoke`, and commit `mote.lock`. If `monad update` dies on
canopy's LFS fixtures, run it as
`GIT_LFS_SKIP_SMUDGE=1 devenv shell -- monad update` (the bare mirror has no
LFS remote; Forge's own `*.wav` assets still smudge normally).

The pin is `2343fd34` (2026-12-14). **Web builds are broken at this pin** by an
upstream bug (PLAN.md G40): `json`'s fractional-literal branch calls the
host-only `f64_of_string` native, so `web-build` of `demo` or `mo-venture`
fails at `compile_loaded_modules_to_ir`. `monad check -w`, `monad test -w`,
`native-smoke` and the native Studio/game are unaffected. `web-smoke` cannot
be run until that is fixed upstream.

## Play Mo Venture

```sh
devenv shell -- monad script web-serve mo-venture
```

Then open <http://localhost:8080>. The web build needs a nightly with
monad's web collector (`nightly-2026-11-19-b0fe09df` or later, PLAN.md gap
G13). An older `monad` links the old runtime and fails with "undefined
symbol: monad_export_enter"; run `monadup default`.

Mo plays ten levels. Xiaozhu (小猪) and Xiaomao (小猫) travel together:
you control one and the other follows; `C` swaps which. They have different
abilities -- Xiaozhu body-slams and breaks crates, Xiaomao climbs walls and
spins -- and the puzzle levels need both. The last two levels are
**planetoids**: Mo walks around a spherical world with gravity toward its
centre, a cannon launches him between worlds, and enemies patrol the surface
(slam, spin or stomp them; touching one sends Mo back to a checkpoint):

1. **Skyway**: floating platforms, stairs, a narrow bridge, a climb, a gap
   that needs the air dash and a high ledge.
2. **Cloud Steps**: ledges too tall and gaps too wide for one jump. Jump
   again in the air, and once, jump again and dash.
3. **Drift Docks**: a shuttle, an elevator and a ferry over the void. Wait
   for a platform, ride it, step off.
4. **Sun Spire**: a climb that needs all of it.
5. **Vine Wall**: a five-unit wall; only Xiaomao can climb it.
6. **Brick Yard**: a wall of crates to slam, then a switch to spin.
7. **Lunar**: a small planet; walk a meridian from the south pole to the
   north, with patrolling enemies and loose crates that fall under gravity.
8. **Orbit**: a big planet and a small one, with a cannon aimed between
   them.

Zhu is the pink piggy, Mao the ginger kitty; the companion is always the
other one. Each level has sparks to collect, two checkpoints and a goal
beacon. A warm
sun lights the scene and casts shadows (a shadow map; on WebGL1 without
`WEBGL_depth_texture` the scene is lit without them).

| Input | Effect |
|---|---|
| `W` `A` `S` `D` or the arrow keys | run, relative to the camera |
| `Space` | jump (hold for a higher jump); `Space` again in the air jumps once more |
| `Shift` | on the ground (held): sprint; in the air (pressed): dash, once per jump |
| right-drag, `Q` / `E`, `R` / `F` | turn the camera |
| ☰ (on screen) | the menu: restart, autopilot, export the level, quit to the start screen |
| mouse wheel | zoom |
| `P` | autopilot: Mo plays the level by itself (a developer tool: only on a page served from localhost / 127.0.0.1) |
| `Enter` | after the goal: the next level (the finish card's **NEXT** does the same) |
| `1` to `6` | play that level |
| `Backspace` | restart the level |
| `X` | the controlled hero's ability: Xiaozhu slams (in the air; breaks crates), Xiaomao spins (trips switches). Xiaomao also climbs a climbable wall automatically while running into it |
| `C` | swap control between Xiaozhu and Xiaomao; the other follows |

The page opens on a **start screen**: sign in (when the page is served by
the game server, see below; with an atproto/Bluesky handle, the sign-in runs
in the page against your own server and needs the page opened at
`http://127.0.0.1:8080`, not `localhost`), pick a level, then **Play**, **Host this level**
for a friend, or type a code and **Join**. *Load a level (.gltf)* takes a
same-origin address or a pasted glTF document. The ☰ button in play opens
the menu: resume, restart, autopilot, **Export level (.gltf)** (a download)
and quit to the start screen. The game is paused while a screen is open.

On a touch screen the page shows on-screen controls instead of the key
list:

- **the stick**: put your left thumb down anywhere in the lower-left of the
  screen and the stick centres there. It is analog: a small tilt walks, a
  full tilt runs (there is a dead zone, so a resting thumb does not creep);
- **RUN** toggles running (lit while on); **JUMP** (tap again in the air for
  the second jump), **DASH** (in the air), and the ability (**SLAM** /
  **SPIN**, like `X`);
- **drag the scene** with a finger to turn the camera;
- **SWAP** (like `C`) and ☰ at the top (**AUTO**, the autopilot, only on a
  development server).

Reaching the **goal ends the level**: Mo stops, and a **finish card** shows
the run's **stars** (one for the goal, one for every spark, one for no
falls), its sparks, time and falls, and **NEXT ▶** (when another level
follows), **REPLAY** and **LEVELS**. The keyboard's `Enter` (next) and
`Backspace` (replay) do the same.

Each level teaches with **signs**: walk up to one and a card explains the
move the next obstacle needs (double jump, air dash, moving platforms,
climbing, slam, spin, crumbling ground, hazard bars). **Crumbling ground**
(sandy platforms) falls a moment after you land and comes back; **hazard
bars** (glowing red) shuttle across the path and send you back to the last
checkpoint. The levels float in a starry space sky.

**Sound**: the game's step names its effects and the page plays the matching
files under `games/mo-venture/web/audio/` (an effect WAV per event, a
four-bar loop per level). The files are rendered by
`scripts/src/audio/`, which captures the old synthesizer's recipes;
`web/audio.js` mixes them. Switch effects or music off in the ☰ menu. The
sound design, the asset list and regeneration are in
[`games/mo-venture/AUDIO.md`](games/mo-venture/AUDIO.md).

The page is rendered by the game itself as an Oak view
(`motes/forge-app-web/src/web.mo`); `web/index.html` is only the loader.
The native App is `motes/forge-app`; the web host is its own web-only mote,
so a native binary can link the App without the browser stack.

### Levels as glTF files

The ten levels ship as Binary glTF (`.glb`) files in
`games/mo-venture/web/levels/` (`1.glb` … `10.glb`, plus `index.json`),
which the page fetches and loads at start (the roster first, then the level
the player picks, so a phone parses one file at a time). They open in Blender
or any glTF viewer: every platform is a node with a scaled cube, and the game
data (platform kind, moving platforms' far end, sparks, checkpoints, the
goal, the autopilot's route, the sky) sits in the nodes' and the scene's
`extras`. Move or scale a platform node and the game follows. A glTF scene
that never came from Mo Venture also loads: each mesh node becomes a
platform the size of its bounds.

```sh
devenv shell -- monad run games/mo-venture-assets -- export-levels games/mo-venture/web/levels
devenv shell -- monad run games/mo-venture-assets -- check games/mo-venture/web/levels
devenv shell -- monad run games/mo-venture-assets -- export-hero piggy piggy.gltf
devenv shell -- monad run games/mo-venture-assets -- import my-level.gltf
```

The surfaces are tiled by six generated PNGs in
`games/mo-venture/web/textures/` (grass, stone, wood, brick, metal, ice).
They are rendered by a script, and `--check` compares bytes:

```sh
devenv shell -- monad script render-textures
devenv shell -- monad script render-textures -- --check
```

The levels in code (`src/level.mo`, `src/levels.mo`) are the generator's
source and the page's offline boot fallback; the shipped `.glb` files are
what the game plays. `check` fails when the shipped files differ from the
code, and `monad script web-smoke` runs it. `src/content.mo` reads the same
files from a native build (tests and the asset tool). The format is
`motes/forge-gltf` (static meshes, materials, node hierarchy, embedded
buffers, textured materials; no skins or animations).

### Characters and objects as glTF files

Heroes, robots and the reusable puzzle objects are one more Binary glTF
file: `games/mo-venture/web/models/models.glb`. The asset tool writes it
from `games/mo-venture-assets/src/models.mo`; each model is a scene root
tagged with its runtime name (`hero_xiaozhu`, `hero_xiaomao`,
`robot_scout`, `robot_brute`, `crate`, `switch`, `gate`, `spark`, `post`,
`goal`, `hazard`, `sign`, `cannon`, `prop`) and one child node per part,
with a unit cube/sphere/cylinder scaled by the part's local TRS. A part's
material is a palette name (`wood`, `stone`, `dark`, `beacon`, …) that the
game binds to the material it already loads, so a textured part keeps its
texture; the file also carries the colours and image URIs, so it reads
correctly on its own in Forge Studio or any glTF viewer.

The page fetches `models.glb` beside the level roster and does not create
the renderer until it has settled, so the first frame already has the model
meshes; Play waits too, and every level spawn (Play, a level pick, a death
replay) instantiates the model parts. A missing file falls back to simple
placeholders, so the game still runs. `src/model.mo`
parses the library; `check-models` fails when the shipped file differs
from the generator.

```sh
devenv shell -- monad run games/mo-venture-assets -- export-models games/mo-venture/web/models
devenv shell -- monad run games/mo-venture-assets -- check-models games/mo-venture/web/models
./target/native/forge-studio games/mo-venture/web/levels/3.glb   # view a level (inside `devenv shell`)
```

Falling off sends Mo back to the last checkpoint. The HUD shows the level,
sparks, time and falls.

### Play with two players

Both players sign in on the start screen. One picks a level and presses
**Host this level**, then reads out the four-letter code shown in play; the
other types it on their start screen and presses **Join**. The
host's browser runs the game and ships what it sees; the guest sends its own
controls and draws the host's world, so **player 2 is the companion** -- with
a guest connected, the follow AI stops and that hero obeys the guest. `C`
(swap) stays the host's.

Both players must be signed in and both pages must be served by the same
origin, because the co-op socket is authorised by a single-use ticket from
`GET /api/ws-ticket`:

```sh
devenv shell -- monad script serve-online mo-venture   # the broker, page and API
```

Then open <http://127.0.0.1:8080> in two windows (a second browser profile or
a private window, so the two sessions are distinct). The socket protocol is
`forge-coop-1`; the room code expires when both sides have been idle. What a
guest sees is the host's run -- there is no rollback, so a lagging guest
lags, it does not diverge.

The game is in `games/mo-venture`: `src/level.mo` and `src/levels.mo` are
the levels as data (and the source of the shipped files),
`src/content.mo` reads the shipped content, `src/mo.mo` Mo's controller (now
on the local gravity up), `src/enemy.mo` the patrol/chase AI, `src/rules.mo`
the rules and HUD, `src/game.mo` the app and the campaign, and `src/bot.mo`
the autopilot. Its
native tests play every planar level with the autopilot through forge's
frame loop. The engine side is the new `motes/forge-gravity` (planet and
uniform gravity fields, escape speed) plus `forge-physics`' per-body gravity
provider, and Mo Venture uses `forge_physics` rigid bodies for loose props.

## Run the demo in a browser

```sh
devenv shell -- monad script web-serve
```

Then open <http://localhost:8080>.

The script builds into `target/web/demo/` (`monad script web-build`) and serves
that directory on localhost. Set `PORT=9000` to change the port, or
`NO_BUILD=1` to serve the last build again without rebuilding. Open the page
through the server: ES modules and WebAssembly do not load from `file://`.

The demo is a spinning red cube with a teal cylinder orbiting it and a gold
cube spinning and bobbing on top (a forge-animate clip), above a checkered
floor:

| Input | Effect |
|---|---|
| `W` `A` `S` `D` or the arrow keys | slide the cube hierarchy across the floor, relative to the camera |
| `Shift` (held) | move faster |
| right-drag or middle-drag | orbit the camera |
| `Q` / `E` | orbit left / right |
| `R` / `F` | orbit up / down |
| mouse wheel | zoom |
| click | pick the collider under the cursor (shown bottom left) |

If WebGL is unavailable, the page shows the error in a red box at the top
left.

## Forge Studio

`motes/forge-studio` is a web-first glTF viewer/editor: a hierarchy, a
read-only inspector, orbit/pan/zoom and click-to-select, plus a small
Loom-style plugin registry with a Scene info panel. It loads the built-in
sample immediately, or a `.gltf`/`.glb` URL from the same origin, and its
**Export .glb** button downloads the current scene as a Binary glTF file.

```sh
devenv shell -- monad script web-serve studio     # http://localhost:8080
devenv shell -- monad script web-smoke studio
```

The game also runs natively: `games/mo-venture-native` builds the same `App`,
steps it with `app_frame_viewed`, renders the `FramePlan` with `forge_soft`,
and presents it in an SDL3 window (`sdl3.upload` + `present`). It does not link
Canopy's window shell yet: at this monad pin `canopy_raster` loads
`canopy_text`, whose `Bytes` type collides with `parsec`'s in one program
(PLAN.md G41). Run it inside the devshell, which supplies SDL3 and its
`libjack2` on `LD_LIBRARY_PATH`:

```sh
devenv shell -- monad build games/mo-venture-native --bin mo-venture-native \
    -o "$PWD/target/native/mo-venture-native"
devenv shell -- ./target/native/mo-venture-native
# frames-per-second counter in the top-left corner:
devenv shell -- env MO_VENTURE_FPS=1 ./target/native/mo-venture-native
# per-stage frame timings (step / raster / present):
devenv shell -- env MO_VENTURE_PROFILE=1 ./target/native/mo-venture-native
# headless frame budget:
devenv shell -- env SDL_VIDEO_DRIVER=offscreen MO_VENTURE_FRAMES=120 \
    ./target/native/mo-venture-native
```

`MO_VENTURE_FPS` draws a `60 fps` counter into the frame before it is
uploaded, so it costs no extra upload. It is a 3x5 bitmap face
(`forge_soft::soft_text`), not a text layout: the host cannot link Canopy's
font path (G41). The rate is smoothed over a short window; one raw frame is
too noisy to read, and at this rasterizer's cost the honest number is often
in the single digits.

`-o` is absolute on purpose: a relative `-o` resolves under
`target/<profile>/`.

A startup abort in `libjack.so.0` with `undefined symbol:
pw_thread_loop_set_thread_utils` means SDL3 was mixed with a different
pipewire's JACK shim. SDL3 is linked against `libjack2` + pipewire 1.6.9 and
records them on its `DT_RUNPATH`, but a desktop with pipewire's JACK front end
enabled (NixOS does this by default) exports its own shim through
`LD_LIBRARY_PATH`, which the loader searches *first*. The `LD_LIBRARY_PATH`
that `devenv.nix` exports puts SDL3's libdir and the matching `libjack2` in
front, so building and running inside `devenv shell` is all that is needed;
`ldd ./target/native/mo-venture-native | grep jack` shows which one won.

The native display (`motes/forge-studio-native`) is the same core in a
Canopy/SDL3 window: the M0/M1 chrome (tree, inspector, plugins, status bar)
plus the 3D viewport. `forge-soft` executes the same `FramePlan` the web
backend does into an RGBA8 image with a depth buffer (flat/unlit shading,
one sun, backface culling, near-plane clipping); the shell registers it in
Canopy's `ImageStore`. In the viewport:

| Input | Effect |
|---|---|
| right-drag | orbit |
| middle-drag | pan |
| mouse wheel | zoom |
| left click | select the node under the cursor |

```sh
devenv shell -- monad script native-smoke         # build + viewport ink + offscreen pixel gate
devenv shell -- ./target/native/forge-studio [scene.gltf|.glb]  # real window
devenv shell -- monad script gltf-convert -- scene.gltf scene.glb
```

The viewport re-renders only when the camera, document or pane size changes
(the shell's `ViewportCache`), blocks on events when idle, and renders at
half resolution while a drag is in progress; the per-draw 4x4 vertex
transform is Forge's first `#[kernel]` (`motes/forge-soft/src/kernel.mo`,
lowered through MLIR when the devshell's tools are present).

The window opens either format (the importer dispatches on the GLB magic) and
its **Export .glb** button writes the current scene beside the opened file.
`gltf-convert` is the standalone `.gltf`/`.glb` -> `.glb` tool. Both the
Studio and the converter build a `Buf` from the file/fetch, which is the
off-by-default `init/buf` feature (`std/buf` gates the `std/io.mo` readers
built on it, so the two move together); `devenv.nix` sets
`MONAD_FEATURES=init/buf,std/buf`, so a plain devshell build has it. The pure
`forge-gltf` library and its tests do not need the feature.

The core (`motes/forge-studio-core`) is pure and native-tested; the web and
native apps are display only. See
[`motes/forge-studio/PLAN.md`](motes/forge-studio/PLAN.md) for the
core/display split, milestones and plugin contract, and
[`motes/forge-studio-native/PLAN.md`](motes/forge-studio-native/PLAN.md) for
the native shell, the viewport/MLIR seam, and the whole-program name clashes
that mixing Forge and Canopy exposed.

### What the build produces

| File in `target/web/<app>/` | From |
|---|---|
| `app.wasm` | the app's web bin (`forge-app-web`, `mo-venture-web` or `forge-studio-web`), built for `wasm32-unknown-unknown` |
| `web.js`, `web_runtime.js`, `float_format.js` | rendered by the monad checkout's `scripts/gen-web-js.sh` at the pinned rev |
| `index.html` (and assets) | `web/` (demo), `games/mo-venture/web/` or `motes/forge-studio/web/` |

### Without a browser

```sh
devenv shell -- monad script web-smoke
```

This runs the same builds and then drives both apps in Node against monad's
recording stub DOM and stub WebGL, in WebGL 2, WebGL 1 and no-WebGL modes.
For the demo it checks setup, draws per frame, texture upload, picking,
keyboard movement and context-loss recovery. For Mo Venture it checks
running and jumping by key and the autopilot climbing the stairs. For Studio
it checks the sample hierarchy, selection, orbit/pan/zoom and the plugin
toggle. All then run long and fail if the wasm memory passes a ceiling
(`HEAP_CEILING_MIB`; `LONG_FRAMES` sets the length).
`monad script web-smoke <app>` runs one app.

`monad script web-smoke coop` (or `all`, which ends with it) plays the broker
for a two-player session: a scripted `WebSocket` and a stubbed
`/api/ws-ticket`, then Host, hello, `welcome`, state frames at the wire's
rate, a guest intent that must move the companion, and `left`. It runs once
per build -- the socket does not care which GL mode the canvas got.

## Writing a web game

Copy the shape of `games/mo-venture` with its separate browser mote
`games/mo-venture-web`: the game mote holds the logic in native modules with
tests (and no web stack in its dependency closure), and the web mote is
`targets = ["web"]` with `src/main.mo` holding the three export thunks. Its
dependencies are `forge_app` (the native App), `forge_app_web` (the Oak host)
plus the engine motes it names types from (`pub use` re-exports do not reach
across motes yet, PLAN.md gap G12). For the smallest example, see
`motes/forge-app-web/src/main.mo`:

1. Build an `App` with `forge_app`: systems, assets, initial world.
2. In systems, read input with `world_input world`, using `input_key_held`,
   `input_key_pressed`, `input_axis`, `input_pointer_x`, `input_delta_x`,
   `input_button_pressed`, `input_wheel_delta` and so on. Keys use physical
   `KeyboardEvent.code` names (`"KeyW"`, `"ArrowLeft"`, `"Space"`). Read the
   frame time with `time_delta (world_time world)`.
   For an orbit camera, call `app_add_orbit_camera app (orbit_new target yaw
   pitch distance fovy)`. To steer relative to the view, use
   `orbit_forward` / `orbit_right` of `world_orbit_opt world`.
3. Export the three thunks the web loader calls, delegating to
   `forge_app_web::web` (the web-only mote; `forge_app` itself is native):

   ```
   #[export "c"]
   def oak_mount : IO Unit := web_mount my_app my_rig   // e.g. orbit_rig my_orbit

   #[export "c"]
   def oak_dispatch_event (handler : I64) : IO Unit := web_dispatch handler

   #[export "c"]
   def oak_tick : IO Unit := web_tick
   ```

## License

Forge is licensed under the Apache License, Version 2.0. See [LICENSE](LICENSE)
for the full text.
