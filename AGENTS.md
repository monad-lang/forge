# AGENTS.md

Forge is a game engine written in Monad (`.mo`), set up as a workspace of
motes in `motes/forge-*`, plus an example game in `games/mo-venture`. Read
`README.md` for usage and `PLAN.md` for design, status and known toolchain
gaps (G1–G12). Read the parts you need;
don't read either file end to end.

## Commands

Run everything from the repo root, inside `devenv shell` (or prefix
`devenv shell --`).

| Goal | Command | Time |
|---|---|---|
| typecheck all | `monad check -w` | ~5–10 min, run in background |
| test all (the real gate) | `monad test -w` | ~10+ min, run in background |
| one mote, fast | `monad test motes/<mote>` (reads the root lock) | ~2–3 min |
| typecheck / test the scripts | `monad check scripts`, `monad test scripts` | seconds / ~1 min |
| wasm build + Node smoke | `monad script web-smoke [demo\|mo-venture\|studio\|coop\|levels]` | ~3 min per app |
| serve the demo / the game | `monad script web-serve [mo-venture\|studio]` (port 8080) | |
| wasm build only | `monad script web-build [demo\|mo-venture\|studio]` | ~2 min |
| native build + viewport ink + offscreen pixel gate | `monad script native-smoke` (`NO_BUILD=1` or `-- --no-build` reuses the last build) | ~3 min |
| run the desktop Studio | build, then `./target/native/forge-studio [scene.gltf\|.glb]` (see README) | |
| convert `.gltf`/`.glb` to `.glb` | `monad script gltf-convert -- <in> [out.glb]` | seconds after the build |
| page + auth broker | `monad script serve-online [mo-venture]` | |
| re-render the audio assets | `monad script render-audio` (`-- --check` to verify) | ~2 min |
| print a pinned commit | `monad script lock-rev [mote]` | seconds |
| update the monad pin | `monad update` | seconds |

- **`monad check` passing is not enough.** Some failures only show up in
  `monad test`, at lowering or at run time. Before calling work done, run
  `test`.
- **Member-scoped commands read the workspace root's `mote.lock`.**
  `monad test motes/forge-app` and `monad build games/mo-venture-assets`
  resolve the root lock directly (monad `856591f7`, `Mote.read_lock_for` /
  `Build.read_lock_for`), so a member that inherits `web_wasm` needs no
  lock copy. There is exactly one `mote.lock`, at the root; never copy it
  into a member. A leftover member lock is ignored (the root wins) but is
  still a mistake to commit.
- `games/mo-venture` compiles slowly (minutes per file); run its tests in
  the background.
- Don't put `rm` inside `bash -c '...'`: the harness blocks the whole
  command. Run removals as their own command with explicit paths.
- When polling a background job, don't `pkill -f 'monad ...'` or `pgrep`
  a pattern that matches your own shell's command line.

## The scripts

The build and tooling scripts are `[[script]]` entries in the root
`mote.toml`, not shell files:

    devenv shell -- monad script web-smoke mo-venture

A script's own file (`scripts/web-smoke.mo`) is a thin argv wrapper. The logic
and its tests live in the `forge_scripts` mote under `scripts/`, which the
scripts reach through `[script-dependencies.<name>.forge_scripts]`.

- **`monad check -w` does not cover the scripts.** `scripts/` is not a
  `motes/*`/`games/*`/`services/*` member, so the workspace-wide check skips
  it; run `monad check scripts` and `monad test scripts`.
- **`monad script` passes `--` through**: `monad script render-audio --
  --check`, because the flag would otherwise be read as the script runner's.
- The root workspace is **virtual** (no `[mote]` table), so a script declared
  there has no dependency closure of its own beyond `init`/`std`. That is why
  the shared logic lives in the `forge_scripts` mote.

### What each module owns

`scripts/src/` is split by what a module *knows*, so an entry point adds only
the part specific to it:

| Module | Owns |
|---|---|
| `args.mo` | the `selects` rule `web-smoke` shares; each entry point's clap spec owns its argv |
| `repo.mo` | checkout root, `$MONAD`/`$MONAD_SRC`/`$PORT`, env flags, `run_in`, `fail_as`, `keep_first` |
| `apps.mo` | the app table (`demo`, `mo-venture`, `studio` -> mote, bin, page) |
| `lock.mo` | one pinned commit out of `mote.lock`, by mote name |
| `web.mo` | the wasm build, the generated web JS, `build_unless_no_build` |
| `smoke.mo` | the stub-GL harnesses, the GL-mode loop, the levels check |
| `audio/` | the WAV writer, oscillators, noise, the track tables |
| `audio_assets.mo` | the asset table over `audio/`: which effects and loops, their rates, and the write-or-check step `render-audio` runs |
| `native_app.mo` | the native Studio build (`monad build motes/forge-studio-native`), the SDL3 `LD_LIBRARY_PATH`/offscreen run line, and the `native-smoke` gate |
| `lib.mo` | the mote's index: one `pub use` per module, so `monad check` verifies every name |

The rules that fall out of that split, and are worth keeping:

- **One app-name default per script, never per step.** Each script's clap
  spec declares at most one positional, and its decoder applies the default
  (`demo` for `web-build`/`web-serve`, `mo-venture` for `serve-online`, `all`
  for `web-smoke`). The spec also gives every script `--help` and usage
  errors for free; the native binary and `games/mo-venture-assets` use the
  same `clap` parser (the native asset tool with subcommands).
- **Builds go through `build_unless_no_build`.** It wraps `web_build` *and*
  honours `NO_BUILD`; a caller never spells `web_build` plus an env check of
  its own, which is how the three copies' "unknown app" messages had already
  drifted apart. It answers the *exit code*, not just a message: an unknown
  app is a usage error (`2`) and a build that ran and failed answers its own
  status (`1`). The shell got that from `set -e` plus `web-build.sh`'s
  `exit 2`, so the returned code is part of the contract.
- **A member build reads the root lock; do not copy it into the member.**
  Monad resolves a member's workspace-root lock (G2 is fixed upstream), so
  the wasm, assets-tool and native builds all run directly. `native_app.mo`
  is the one non-wasm build, so it owns its `NO_BUILD` check rather than
  going through the wasm app table's `build_unless_no_build`.
- **`fail_as "label" message code`** is the one way a script reports a failure,
  so every message keeps its `web-build:`/`web-serve:` prefix.
- **A multi-step script folds with `keep_first`**, so it reports the first
  failure and not the last step's status.

## Keep the monad pin current

`mote.toml` tracks monad's `main`; the atproto motes are held by `rev` (their
head may require a monad newer than this pin, so `monad update` must not drag
them along — bump the rev deliberately and re-run the online tests).
`mote.lock` pins the commits. Run `monad update` when starting work. If
`git_commit` in `mote.lock` changes, check that commit out in `../monad`,
re-run `monad test -w` and `monad script web-smoke`, and commit the lock.

Nightlies lag `main`, and a compiler only accepts a lock at its own commit.
When the pin is newer than the newest `monadup` nightly (e.g. it moved for a
just-landed `init` change), build one from the checkout and use it by
absolute path:

    cd ../monad && MONAD_HOST_BIN=monad scripts/build-self-hosted.sh "$PWD/target-monad/main"

The compiler alone is not enough: it reads the ambient `init`/`std` (and the
git-mote checkouts) from the active toolchain home. Until a nightly built
from the pin ships, run with a `MONAD_HOME` whose active install is the
checkout — the compiler built above, with `init`/`std`/`runtime`/... next to
it, a `commit.txt`/`active` entry, and `cache` symlinked to the real
`~/.monad/cache` so the git motes still resolve. Then:

    MONAD_HOME=<home> MONAD=<home>/downloads/<tag>/monad MONAD_SRC=../monad \
        monad script web-build mo-venture

`init::math` (the elementary functions) is why the pin moved to `0da9c1f6`;
a compiler and toolchain older than that do not have `F64.sqrt`/`sin`/`cos`/
`abs`. The current pin `74d9b3cf` (2026-12-04) is the head that adds GPU
kernel execution (`--gpu-chip` / `MONAD_GPU_CHIP`, the CUDA driver shim), the
Phase 6 linalg front door (a `Tensor.matmul_kernel` body lowers to a tiled
`linalg.matmul`), and the ungated pure `_own` `Buf`/`ByteBuf` surface; it keeps
the `Buf`/`ByteBuf` move to `init` and the generated web JS from `7a9bd5e2`.
`nightly-2026-12-04-74d9b3cf` matches public `main`, so the `MONAD_HOME`
workaround is only for a pin newer than the newest nightly. `monadup update` installs the
newest nightly; `monadup install <tag>` installs a specific one. Canopy and
`sdl3` themselves are git motes in `mote.toml`, not part of the unpacked
toolchain.

**Do not bump to `5d8a69c2` (2026-12-08) yet.** Its `json` mote parses a
fractional literal with `F64.bits_of_string`, whose `f64_of_string` native is
host-only (`web_only_natives`), and `forge-app`/`forge-online` plus
`jsonwebtoken` put that parser in every web build. Both `monad script
web-build demo` and `mo-venture` then fail at `compile_loaded_modules_to_ir`
with "native `f64_of_string` ... is not available on target
`wasm32-unknown-unknown` (web)". The fix is upstream (a portable float path in
the json parser); until then the toolchain pin stays at `74d9b3cf` and
`monadup use nightly-2026-12-04-74d9b3cf`. `monadup update` prunes older
nightlies, so reinstall it with `monadup install` before switching back.

When the bump does happen: `frame_prims` is declared by both
`canopy_desktop::widget_loop` (public) and `canopy_desktop::multi` (private),
so name the declaring module explicitly (`use canopy_desktop::widget_loop
{frame_prims}`; the shell already does). And a `monad check` cache written
before the bump can report a cfg-gated name as missing (`std::io` declares no
`IO.read_file_buf`); rerun that check once with `--no-cache`.

If `monad fetch`/`monad update` dies in the git-mote checkout with a git-lfs
smudge error on `fixtures/canopy/*.ppm`, rerun it with
`GIT_LFS_SKIP_SMUDGE=1`. The bare mirror monad creates has no LFS remote, and
those repo-root fixtures are not part of any mote's checksum, so skipping the
smudge is safe for this workspace. Do not set it devshell-wide: Forge's own
`games/mo-venture/web/audio/*.wav` assets are LFS files that must smudge.

### The `#[kernel]` subset (74d9b3cf)

`monad kernels <file-or-mote> -v` is the diagnostic; a kernel that is not
ready still compiles as its ordinary body, and `__ref` bodies are the
differential oracle. `monad kernels --probe-dir` writes a per-kernel
`mlir-runner` probe (and `mlir-runner` needs `-e`); `MONAD_KERNEL=off` builds
the reference bodies. The limits that bite when writing one:

- **A dimension is an `I64` parameter that follows a `Buf`** (a run of
  consecutive `I64`s after the buffer all count); a standalone `I64` is an
  ordinary scalar. Every dimension value must be a call-site integer literal
  (`plan.mo`'s `first_site_dims`), and every call site must agree -- so a
  runtime-sized buffer cannot be a kernel argument. Put a runtime offset
  BEFORE the buffers (`soft_transform_block (base) (src) ...`) when a fixed
  block size must coexist with a per-block base.
- Buf shapes are flat and static.
- A kernel's `Buf.get_*` call lowers: its surface result is a `Pair`, and
  `7a9bd5e2`'s `iota_buf_pair` substitutes the read for the value field
  (the handle field must not be named, or the kernel gets a `hole`
  diagnostic).
- The subset emits `I64`/`F32`/`F64` arithmetic, `I64` comparisons,
  `memref.load/store` and counted `scf.for` walks — **no `U8`↔`I64` casts**
  (so a `Buf U8` pixel cannot enter arithmetic) and no non-`I64` literals
  (they emit as `i64` while tracked as `i8`). This is why the glyph blit
  kernel is deferred (PLAN.md G37).
- Forge's first kernel is `soft_transform_block` in
  `motes/forge-soft/src/kernel.mo`: a per-draw 4x4 vertex transform over
  64-vertex blocks with call-site dims `256 256 16`. The viewport's pixel path
  stays ordinary Monad (G37); the kernel is an accelerator, with the ordinary
  body as its fallback and differential oracle.
- GPU kernels exist too: `--gpu-dir` writes the assembled GPU module, the NVVM
  pipeline maps the outermost counted walk to a 1-D grid, and
  `monad build --gpu-chip` / `MONAD_GPU_CHIP` executes it through the CUDA
  driver shim on a real device. `monad kernels -v` marks the Phase 6 body
  `[structured]`. Forge builds no GPU kernel and no structured matmul.
- `mlir-opt`/`mlir-translate`/`mlir-runner`/`llc` are on the devshell's `PATH`
  (`pkgs.llvmPackages_21.mlir` + `llvm`); a kernel lowers in a normal
  `monad build`. Without the tools the ordinary body runs instead.

## Monad idioms that save a failed compile

- **Affine by default.** A binder of a non-`Copy` type can be used once.
  - For persistent structs, write an identity instance:
    `instance Copy T { def copy (x : T) : Pair T T := Pair.pair x x }`.
    A hand-written instance does **not** resolve from another module; a struct
    that is read many times in one body has to be destructured once or its
    fields bound to locals first.
  - `#[derive Copy Clone]` needs `use std::derive {}`; enums need the
    derive macros by name (`use std::derive {derive_copy, derive_clone}`).
  - A `<-`-bound value stays affine even when annotated (G3). Pass it to a
    helper with a typed parameter.
  - A value bound by a match arm (`Option.some x`) is reused after
    rebinding it: `let x : T := x0`.
  - `List` is not `Copy`: write helpers that make one pass over it, or
    `Clone.clone (Shared.of xs)` for a repeated read.
  - `Clone.clone` takes the `Shared` itself: `Clone.clone s`. Passing
    `Shared.get s` (a view) is accepted by the checker but can spin forever
    (G33) -- e.g. `Clone.clone (Shared.get sb)` hung on a 912-byte list while
    `Clone.clone sb` returned immediately.
- `==` and `+` work for `String`/`I64` in expression position; prefer them in
  new code, but the prelude's `I64.beq`/`String.beq`/`I64.add` are what most of
  this repo (and so the scripts) already uses, so either is fine in a match
  guard or an `if` condition. Negate with `Bool.not (e)`; there is no prefix
  `!` (G10).
- `List.get idx list` takes the index first.
- A `match` needs its scrutinee in parentheses (`match (x) {`) on the
  right-hand side of a `let` / `:=`.
- **End a match arm with a comma when its body is a function application and
  another arm follows.** Without it the application swallows the next arm's
  pattern and the parser reports `expected '('` at the enclosing `match`
  (reproduced minimally with `Option.none => String.to_list s,`; the trailing
  comma is load-bearing, not style).
- A `def` body that is a `let` chain uses `in`; a `do { }` block uses `;`.
  Mixing them is the commonest parse failure.
- No field access on a call result (`(f x).field` is "unknown variable
  'field'", G11). Bind it with `let`, or use a getter.
- `U8.of n` type-checks but does **not** convert; use `(n : U8)`, and mask
  first (`I64.and n 255`) so an out-of-range value cannot wrap.
- `String.slice s start len` takes a LENGTH, not an end index.
- `pub use` re-exports work within a mote but not across motes (G12): a
  game must depend on, and `use`, the mote that declares a type
  (`use forge_math {Vec3}`), even if `forge_app` re-exports it.
- An unresolved `use` is only a warning (G4). Read `check` output for
  "unresolved module". Don't import types from transitive dependencies
  such as `web_event` (G9).
- Whole-program test drivers resolve bare names across every loaded mote. Two
  recursive helpers with the same name in different motes can make one call
  the other's signature ("type mismatch ... found X in step_all"); give them
  unique names. Likewise, when a bare type name exists in two loaded motes
  (e.g. `Input` in `parsec::input` and `forge_app::input`), name the module:
  `use forge_app::input {Input}`. A bare `ok` collides with `Result.ok`.
- **Mixing Forge and Canopy in one native binary** exposes whole-program
  collisions that per-mote `check` does not see: `Color` (`forge_render` vs
  `canopy_paint`), `Transform` (`forge_scene` vs `canopy_text`), `Frame`
  (`forge_app::app` vs `canopy::headless`), `Clip` (`forge_animate` vs
  `canopy_raster`), `button_middle` (`forge_app::input` vs `sdl3::ffi`) and
  the `clip`/`channel` constructors (`forge_animate` vs `canopy`/
  `canopy_paint`) were renamed at their declarations to `RenderColor`,
  `NodeTransform`, `AppFrame`, `AnimClip`, `input_button_middle`,
  `anim_clip`, `anim_channel`, `GameTime` (`forge_schedule` vs
  `canopy_desktop`), `SoftClipPoly` (`forge_soft` vs `forge_physics`' private
  `ClipPoly`) and (`close`) `close_enough`; `run` or `Outcome` can
  resolve to `canopy_desktop`'s same-named def, so the native shell names its
  entry points `run_studio` / `StudioOutcome` and calls
  `canopy::event::dispatch_metrics` (the bare `dispatch` is private at this
  pin). `Walk` is declared privately by both `forge_gltf::scene_in` and
  `canopy::render`, and the whole-program test driver can elaborate neither,
  so the Forge type is `SceneWalk` (private, not a public API change). When
  adding a type or a top-level def that Canopy also names, give it a
  Forge-specific name. A
  *dependency* can collide the same way: depending on `parsec` pulls its
  `Bytes` struct in alongside `canopy_text::bytes::Bytes`, and the native build
  fails to elaborate both (G32). Prefer a small direct reader over adding a
  git mote that names a type Canopy does.
- `StateT` over `ResultT` miscompiles `pure` (G1). Use `FallibleWorld`.
- A system is `WorldM Id Unit` (pure). World resources (`Time`, `Input`)
  are singleton entities read with `world_time` / `world_input`.

## Layout rules

- `forge-webgl` and the whole `motes/forge-app-web` mote (the Oak host,
  `web.mo`/`online.mo`/`signin.mo` and its demo bin) are **web-only**. The
  native `motes/forge-app` deliberately has none of them (and none of their
  oak/web_wasm dependencies), so a native binary can link the App. Note that
  `forge_online` -> `json` still pulls `parsec` at this pin, so a native
  binary that also links `canopy_text` hits G41; the game host avoids
  `canopy_desktop` for that reason.
  Put logic in native modules and test it there; the web side gets only
  thin glue.
- `motes/forge-studio-native` is the desktop display. Its `lib.mo` re-exports
  the pure `model` and `view`; `shell.mo` is the one file
  that reaches SDL3 and `canopy_desktop`, so `monad test` never links SDL. The
  shell owns a local event loop because `canopy_desktop::run_widgets` cannot
  perform IO and does not expose raw pointer/key events; keep that loop small
  and borrow Canopy's `to_canopy`/`dispatch_metrics`/`frame_prims`/
  `paint_font_images`/`show` rather than reimplementing them.
- `games/mo-venture-native` is the game's native host (bin
  `mo-venture-native`: App -> FramePlan -> `forge_soft` ->
  `sdl3.upload`/`present`). It links no Canopy module: `canopy_text::Bytes`
  cannot coexist with the `parsec::Bytes` that `forge_online` -> `json` pulls
  in at this pin, and `canopy_raster::raster` names `canopy_text` even though
  its manifest lists it only as a dev-dependency (G41). It is a separate mote
  on purpose: `motes/forge-studio-native` depends on `clap` (which depends on
  `parsec`), and mote dependencies are shared by all of a mote's bins, so a
  game host must not sit beside a mote that names `parsec`. Its `src/main.mo`
  owns the SDL event loop.
- **The viewport is a two-pass paint.** The view always contains the keyed
  `viewport#image` element (handle 0 draws Canopy's placeholder). Pass 1 lays
  the view out, finds that key's rect, and either reuses `ViewportCache` (same
  camera/document revision/pane size) or rasterizes `FramePlan` through
  `forge_soft::soft_render_plan`, wraps the pixels with
  `canopy_raster::Image.of_parts`, and registers them in a fresh `ImageStore`
  (handle 1). Pass 2 rebuilds with the real handle, paints with the store, and
  presents. An idle loop calls `wait -1` (a `--quit-after` budget or a pending
  resize keeps a 16 ms timeout), and a drag renders at half resolution.
- **Text in the native Studio goes through canopy's registered-font paint**
  (`canopy_desktop::paint_font_images` over `layout_frame_state` +
  `frame_prims (Frame.items f)`). `canopy_raster::mask_row` was fixed upstream
  at `1694892b` (PLAN.md G34, closed), so there is no Forge-side text path;
  parse the bundled face once and thread it. Widget builders take the `Theme`
  first (`button t id label px size msg`, `text_input_sized t …`), and
  `Element.text_input` carries five fields (`id value px ink on_input`).
- The native canvas is the window's **logical** size, 1:1 with the texture
  `Window.create` allocates; a density-scaled canvas only uploads its top-left
  region (G35). `Event.resized` is coalesced: the loop records the size and
  recreates the window + canvas on the next quiet frame (G36).
- Canopy and `sdl3` are git motes at the same monad pin as `web_wasm`.
  `sdl3`'s `[link]` supplies `-lSDL3`; `devenv.nix` provides SDL3's dev output
  for the link. A direct run needs
  `LD_LIBRARY_PATH=$(pkg-config --variable=libdir sdl3)`; `native-smoke` sets
  it and `SDL_VIDEO_DRIVER=offscreen` for the gate.
- If a native link dies inside `libjack.so.0` with an undefined `pw_*` symbol
  (`pw_thread_loop_set_thread_utils`), the environment is mixing SDL3 with a
  pipewire JACK shim from a different nixpkgs than its `libpipewire` -- an
  environment mismatch, not a Forge bug. Link with
  `NIX_LDFLAGS="$NIX_LDFLAGS --allow-shlib-undefined"` (set INSIDE
  `devenv shell`, which rewrites the variable on entry); the devshell's own
  closure resolves SDL3 to `libjack2` + pipewire 1.6.9 and does not need it.
- The native shell carries `[affine] mode = "warn"` for the same reason
  `canopy_desktop` does (the window, canvas and element values are read many
  times per turn). The pure `model`/`view` modules must stay warning-free; do
  not let a new affine warning there pass.
- `forge-gltf` reads and writes both `.gltf` and `.glb`. `glb.mo` is the
  container (direct `Buf` offsets: magic, version, length, JSON/BIN chunks);
  `gltf.mo` is the document (`gltf_read_buf`, `gltf_glb`, `gltf_to_glb`,
  `world_to_glb`). Never decode the BIN chunk through `String` (lossy for
  invalid UTF-8) -- slice the `Buf` by offset. The pure library and its tests
  need no `init/buf`/`std/buf`; the callers that build a `Buf`
  (`IO.read_file_buf`, `Buf.of_bytebuf`) do, and `devenv.nix` sets
  `MONAD_FEATURES=init/buf,std/buf` (the two move together). The pure `_own`
  surface is ungated since `74d9b3cf`. Mo Venture ships its ten levels as
  `.glb`; the page fetches the roster (`levels/index.json`) and each picked
  level's bytes with `Fetch.get_bytes` + `ByteBuf.to_list_own`, while native
  code reads the same files through `src/content.mo` (`IO.read_file_buf`).
  Heroes, robots and reusable objects ship in `web/models/models.glb` (the
  page fetches it as bytes; `put_models` on `CoopHooks` rebuilds the game's
  `Looks`/`Assets` and the page re-runs renderer setup; native callers use
  `src/model.mo` + `load_with_models`). A missing file keeps the
  placeholder spawns. `world_to_gltf` writes an entity's `Name` as the node
  name (models are identified by it); unnamed entities keep `entity <id>`,
  so the level files' bytes are unchanged. Decode many meshes from one `.glb`
  on web with `gltf_mesh_seq` (meshes in ascending index order; a `MeshCursor`
  shares one buffer walk), not `gltf_mesh` per mesh: the per-accessor
  `drop_bytes` from the buffer start allocated gigabytes in one web tick.
  `bytes.mo`'s `read_le` has 1/2/4-byte fast paths for the same reason.
- Backend-neutral rendering decisions go in `forge-render`
  (`frame_plan`). `forge-webgl` only executes a `FramePlan`; `motes/forge-soft`
  is the native CPU executor (RGBA8 + depth, flat shading) and the home of the
  first `#[kernel]`. It must not depend on Canopy: it returns a pixel buffer
  and the shell wraps it in `canopy_raster::Image`.
- A game lives in `games/<name>`: game logic in native modules with tests.
  It builds its `App` with `forge_app` and names engine types from their own
  motes (G12). The browser bin lives in a sibling web-only mote
  (`games/<name>-web`, as `games/mo-venture-web` does): a web bin inside the
  game mote would put `forge_app_web`'s `oak_wasm` -> `parsec` closure in
  every native dependent and break the native host (G41).
- Collision is `forge-collide` (shapes, GJK/EPA, broad phase, queries,
  events, `move_and_slide`). Its tests are the fast loop (~30 s).
- A module file cannot share a name with a directory in the same folder:
  `audio.mo` next to `audio/` fails to load, and the error is reported
  misleadingly. Name the aggregator differently (`audio_assets.mo`).

## Shell

The shell is zsh. In `git show "$R:path"`, `$R:w` gets expanded as a
modifier, so quote it as `"${R}:path"`. Unquoted globs such as
`--include=*.mo` fail with "no matches found", so quote them too.

## Records

- Monad and mote gaps go in `PLAN.md`'s gap table and in
  `~/src/monad-plans/implementations/2026-11-17-forge-webgl-consumer-gaps.md`,
  each with a repro you have verified.
- Commit only when asked. History is linear on `main`.
