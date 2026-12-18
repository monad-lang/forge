# Forge — Game Engine Implementation Plan

## Summary

Implement the Forge game engine as a workspace of Monad motes: a flexible
core built on **monad transformers** (`StateT` over any base monad) and
**efficient data structures** (`Array`, `HashMap`, `Ref`), with MLIR/GPU and
WebGL backends landing later behind a stable render interface.

This revision supersedes the original plan. The original was written against
a much earlier `monad`: three of its "gaps" were toolchain bugs that have
since been fixed, and one of its core conventions (threading a plain struct
by value) is now a **compile error**. See "Toolchain baseline" below — every
claim there was verified against the installed toolchain with `monad check`
and `monad eval`, not inferred.

### Workspace setup

A bare `mote.toml` with just `[mote]` (name/version/edition) is enough for a
leaf mote. Cross-mote dependencies use explicit path entries:

```toml
[dependencies.forge_core]        # the KEY is what `use` spells
path = "../forge-core"           # the directory may keep its hyphen
```

then `use forge_core::ecs {World}`. A hyphen in the key is a parse error at
the `use`, so key it with `_`.

No `init`/`std`/`runtime` deps are needed: the installed toolchain supplies
those (a nightly unpacks `init`/`std`/`llvm`/`runtime` sources beside the
compiler; `MONAD_ROOT` points at another root).

### Source file preamble

No `open init` is needed — it resolves ambiently from the installed
toolchain. Source files start directly with declarations. Ambient are
`prelude` (which carries the `List`/`Pair`/`Option`/`Result` *types* and
`List.append`/`List.map`/`List.first`), `init::list`/`init::string` (and the
rest of the `init` hub), plus `std.path`/`std.io`/`std.process`. Everything
else needs an explicit `use`: `HashMap`/`BTreeMap`/`Map` from `std::map`,
`List.any`/`List.all`/`List.filter`/`List.sort_by`/`List.contains_by` from
`std::list`. (`List.length`/`List.get` are the odd ones out — they are in the
ambient `init::list`, so importing them from `std::list` errors.)

## Toolchain baseline (verified 2026-11)

This is the ground truth the rest of the plan is built on. Each row was
checked with `monad check` against a probe buffer, and the affine rule was
confirmed with `monad eval`.

### Affine-by-default is enforced — this drives the whole design

An **unannotated binder may be used at most once** unless `Copy A` resolves.
This runs on every `check`/`compile`/`run`/`test`/`eval` path. There is no
off switch; a mote may opt into warnings while migrating with:

```toml
[affine]
mode = "warn"
```

The checked-in `ecs.mo` originally failed with ~35 of these — the shape of the
diagnostic is:

```
error: `storage` : ComponentStorage is used 4 times but is affine; share it
       with `Shared`, give its type a Copy instance, or copy it with `Clone.clone`
```

`motes/forge-core/src/ecs.mo` is now rewritten and `monad check`s clean under
the rule (see Phase 1). The old plan's *"`World` is a plain struct threaded by convention ... not
linearly enforced"* is **false**, and the read-several-fields style the old
`ecs.mo` was written in is now an error.

**Three ways to satisfy the rule, in order of preference:**

1. **`#[derive Copy Clone]`** on a monomorphic struct whose fields are all
   scalars (`U64`/`I64`/`F64`/`Bool`/`String`, or a nested type that is itself
   `Copy`). This is the default for POD: `Entity`, `ComponentId`, `Loc`, all
   math types, all `RenderCommand`s. On a struct that *also* holds a
   `List`/`HashMap` the derive alone is not enough — it satisfies the affine
   gate but its generated `Copy.copy` cannot elaborate (next paragraph).
2. **A hand-written `instance Copy T`** for a *persistent* type whose fields
   are immutable and shared by pointer (`List`, `HashMap`). Duplicating the
   handle shares, never mutates — the same reasoning `std` uses for
   `Copy Nat` and `Copy (Array A)`. `World` and `ComponentStorage` use this.
   It requires the type to be monomorphic (a generic type cannot derive or
   easily write `Copy` — `MetaDecl.d_instance` carries no constraints).
3. **`Shared.of` / `Shared.get`** for a borrowed read, or a **single
   destructuring `match`** to read a non-Copy value's fields once:

   ```monad
   // rejected: `s` used 3 times
   def bad (s : Storage) : Storage :=
       { a := s.a, b := s.b, c := s.c }

   // accepted: destructure once
   def ok (s : Storage) : Storage :=
       match s { { a, b, c } => { a := a, b := b, c := c } }
   ```

`String` is `Copy` (an immutable pointer); `List`, `HashMap`, `ByteBuf` are
not. **Generic types cannot derive `Copy`** — write the generic record as a
`type` with a positional constructor and hand-write the instance, or keep it
non-`Copy` and use `Shared`/single-match.

**`#[derive Copy ...]` is a NO-OP unless the file contains `use std::derive {}`.**
Without that import a struct written with a `Copy` derive is still affine, and
the diagnostic ("`x` is used N times but is affine") points at a type that
*looks* `Copy` — a silent, expensive trap. Every file that derives `Copy` must
import `std::derive`. With the import present, `#[derive Copy]` works for a
monomorphic struct even when its fields are `List`/`HashMap`/`String`.

But a *derived* `Copy` on such a type is only half a `Copy`. The generated
`Copy.copy` body duplicates each field, so it needs `Copy (List A)` /
`Copy (HashMap K V)` — instances `init/src/copy.mo` deliberately does not
provide. The affine gate is satisfied (reads of `x.ids`/`x.k` pass), yet an
ELABORATION that actually *calls* `Copy.copy` on the value fails with
`type mismatch: expected A, found T`. That is what breaks `StateT.get`
(declared `[Monad M, Copy S]`) on a `World`-shaped state. A persistent type
therefore wants a **hand-written identity `instance Copy T`**
(`def copy (x : T) : Pair T T := Pair.pair x x`, no per-field duplication): it
satisfies the gate *and* elaboration, and it is honest — every field is an
immutable handle, so duplicating the handle shares rather than mutates.
`World`/`ComponentStorage`/`ComponentRegistry` do exactly this.

### Verified parser / API gotchas (2026-11 session)

Sharp edges of the installed toolchain, each confirmed by a `monad check` probe
(a buffer is staged as a real `.mo` in the moot, so `use` resolution is the
real thing). Non-obvious enough to have cost real time — do not re-derive them.

| Gotcha | Correct form |
|---|---|
| `#[derive Copy]` without `use std::derive {}` | **silent no-op**; the type stays affine. Always `use std::derive {}`. |
| `match x with { ... }` / `match x of { ... }` | unsupported. Use `match x { ... }`. |
| `{ x with f := v : T }` (type-ascribed `with`) | parse error. Bind first: `let s2 : T := { s with f := v }`. |
| `[Monad M]` written *after* a `{A : Type}` binder | parse error. Constraints come first: `def f [Monad M] {A : Type} ...`. |
| `fn` at top level | not a declaration form. Use `def`. |
| `U64.to_u64` | does not exist. Up-cast is `I64.to_u64`; down-cast is `U64.to_i64`. |
| `use std::list {List.length}` / `{List.get}` / `{List.reverse}` / `{List.append}` | error — those are **ambient** (`List.get`/`List.length` in `init::list`; `List.append`/`List.map`/`List.first`/`List.is_empty` in the prelude), so importing them from `std::list` says `std::list declares no List.length`; just call them. `List.any`/`List.all`/`List.filter`/`List.sort_by`/`List.contains_by` DO live in `std::list` and must be imported. |
| `Array A` named in a mote | not `pub` in `std::array`; use `List`/`HashMap`. |
| a `Pair` / `Option.some` / `match`-bound binder read twice | affine error (the binder's type is abstract). Destructure or re-bind once; or ascribe (`let l : Loc := loc`); or return a named `Copy` struct instead of a `Pair`. |
| a raw `List`/`HashMap` binder read twice | affine error. Thread it once; `Shared.of` it; or `Clone.clone (Shared.of x)` for a second owner. |
| `use lib::{Entity}` (crate root) | must name the **submodule** (`use lib::ecs {Entity}`); the root declares no such name. |
| two files with the same `#[test]` name | test-driver `qualify_modules failed`; keep test names unique per module. |
| calling a class **DEFAULT** method (`MonadState.get_map`/`modify`) that your instance omits | fails at LLVM **lowering** with `use of undefined value '@modify_get'` — AFTER `check` passes. The compiler splices the default body and it references the class-level method name. Declare `modify`/`get_map` in your own instance (see `world_m.mo`). |
| an INLINE application of a `[Constraint]`-bearing def used as an **argument** (e.g. `WorldM.run_state (WorldM.put w) s`) | compiles to a broken partial shim; the test driver dies `driver exited -1` with no diagnostic (`check` is clean). Hoist it into a top-level `def` or a typed `let` first. |
| reaching a DEPENDENCY's module | `use lib::...` always means the **current** mote's own root. A dependency is reached by its `mote.toml` **dependency key**: `use forge_core::ecs {...}`. |
| a `[dependencies.forge-core]` key with a hyphen | the key is what `use` must spell, and a hyphen is not an identifier (`use forge-core::...` is a parse error). Key it `[dependencies.forge_core]` (path stays `../forge-core`) and write `use forge_core::...`. |
| `#[derive Copy Clone Debug]` on an **enum** | the Copy/Clone derive *macros* must be imported by name: `use std::derive {derive_copy, derive_clone, derive_debug}`. An empty `use std::derive {}` is enough for a *struct* (the in-scope `Copy`/`Clone` class names substitute) but on an enum it fails with `derive_clone is not imported`. |

### The dev shell must provide a STATIC Boehm GC

`monad run`/`test` link Boehm GC **statically** on Linux
(`-Wl,-Bstatic -lgc -Wl,-Bdynamic`, toolchain `llvm/src/link.mo`), so the
link needs `libgc.a`. Plain `pkgs.boehmgc` (from the pinned
`devenv-nixpkgs`) ships only the shared object, which is what produced:

```
ld.bfd: cannot find -lgc
ld.bfd: have you installed the static version of the gc library ?
```

`devenv.nix` therefore installs `pkgs.boehmgc.override { enableStatic = true; }`
instead of `pkgs.boehmgc`; its `-L` reaches clang through the shell's
`NIX_LDFLAGS`. **Always build and test inside `devenv shell`** — that is also
what the toolchain's own packaging does.

```
devenv shell -- monad check -w
devenv shell -- monad test -w          # links + runs
```

`monad check` alone works outside the shell (it never links), so a plain
`monad check` is fine for a quick type-only pass.

`monadup doctor` does NOT catch this: it sees `libgc.so` and reports the GC as
present, while the failure is a link-time `cannot find -lgc`. The only reliable
gate is `devenv shell -- monad test`.

### Fixed: the old "gaps" and the blocking bug

| Old plan claim | Verified status |
|---|---|
| **Gap 1**: `Map` class broken → use `List (Pair String Any)` | **Fixed.** `Map.insert`/`lookup`/`empty` over `HashMap`/`BTreeMap` check and dispatch. |
| **Gap 3**: field access `.x` unusable → use `match` | **Fixed.** `p.x`, `o.inner.v`, `{ p with x := 9 }` all work. |
| **Gap 2**: no linear/affine enforcement | **Inverted.** Affine *is* enforced; linear `!`/`%` annotations parse but are dropped. |
| "Any-boxed struct reconstruction corrupts a sibling field" | **Fixed.** Re-ran the repro under `monad eval`: an unrelated `free_ids` list now holds exactly 1 entry, not the duplicated 2. |
| `Result` has no `Monad` instance | **Fixed.** `instance Monad (Result E)` is in the prelude. |
| "no real parallelism in monad yet" | **Stale.** `std::concurrent` ships real 1:1-pthread `forkIO`/`await_fiber`, `all`/`race`/`scoped`, and MVar `Channel`s (compiled backend only). |

### Monad transformers ship

`use init::transformers` (opt-in, not re-exported from `init`'s hub):

| Transformer | Shape | Notes |
|---|---|---|
| `StateT S M A` | `S -> M (Pair S A)` | `get`/`put`/`modify`, `run`/`eval`/`exec`, `lift` |
| `ReaderT R M A` | `R -> M A` | `ask`/`asks`/`local` |
| `ResultT E M A` | `M (Result E A)` | `= ExceptT`; `throw`/`catch`/`map_error` |
| `OptionT M A` | `M (Option A)` | short-circuits on `none` |
| `WriterT W M A` | `M (Pair W A)` | `tell`/`listen`/`censor` |
| `IdentityT M A` | `M A` | pass-through |

Each has `Monad` over any `[Monad M]` base, so a stack resolves one level at
a time down to `Id`/`IO`. `MonadState` (prelude, keyed on the monad head)
provides `get`/`set`/`modify`/`modify_get`/`get_map` for `do` blocks.

Caveat: instance resolution is a **run-time** step, so a missing instance
type-checks and then fails with `unresolved global:`. Exercise every stack
with a `#[test]`, don't just `check` it.

### Efficient data structures

| Type | Module | Cost / notes |
|---|---|---|
| `Array A` | `std.array` | native-backed; **O(1)** `length`/`get`; `Array A` **is `Copy`** — but not `pub`, so a mote cannot name it (see gotchas) |
| `ArrayBuilder A` | `std.array` | mutable fill under `IO` (`set_in_place` O(1) compiled), then `freeze` |
| `HashMap K V` | `std.map` | 256-bucket chaining; needs `[Hashable K, BOrd K]` |
| `BTreeMap K V` | `std.map` | AVL, ordered folds |
| `Ref A` | `std.ref` | shared mutable cell; `Ref.update` is **atomic** (fiber-safe); `Ref A` is `Copy` |
| `ByteBuf` | `std.bytebuf` | C-addressable byte buffer (`#[extern "c"]`) |

`#[derive Hashable]` is **not** a derive backend that ships (only `BEq`,
`BOrd`, `Debug`, `Lens`, `Copy`, `Clone` are registered). Key maps by a
`Copy` id (`U64`) rather than by a derived-hash struct.

### The F64 surface is tiny — forge-math supplies the rest

`init::number` gives `F64` only `+ - * /` and `beq`/`lt`/`gt` (all `#[native]`:
`f64_add`/`sub`/`mul`/`div`/`eq`/`lt`/`gt`), plus `F64.to_string`. **There is no
`sqrt`, `sin`, `cos`, `abs`, `floor`, `tan`, and no integer<->float conversion
of any kind.** Float literals (`3.14159`, and `0.5` for halving) do work.

`motes/forge-math/src/num.mo` therefore builds the missing layer out of the
four operators and the comparisons: `f64_abs`, `f64_min`/`f64_max`/`f64_clamp`,
a **Newton-Raphson `f64_sqrt`** (exact for a perfect square — the tests assert
exact values), and a Maclaurin `f64_sin`/`f64_cos` after range reduction to
`|x| <= pi/2` (accurate to ~1e-8). `num` is private to forge-math; the public
`lib.mo` re-exports only the vectors/quaternion/matrix/intersection surface.

### Targets

`monad build --target wasm32-unknown-unknown` (web, JS imports) and
`wasm32-unknown-wasip1` (wasi) both exist. `motes/web_wasm` provides the
browser boundary: `Dom.*`, `Fetch.*`, `Worker.*`, `Clipboard.*`, `Clock`,
`Storage`, `Console`, plus a `jsgen`-based loader generator.

**WebGL (2026-11-17): landed as Phase 9a.** `web_wasm` at the pin
`77ed9468` ships the GL surface (`src/gl.mo`, `src/canvas.mo`, uploads over
`std::buf`). Forge consumes it from ONE web-only mote, `motes/forge-webgl`
(the renderer), and ONE web-only module, `forge_app::web` (the frame
driver); a game depends on `forge_app` alone. The 2026-11-16 note that put
everything in a forge-app bin is superseded: the bin is now only the demo.

Toolchain facts measured on the way (the rest are in "Gaps in monad and
its motes" below):

- **Member-scoped commands cannot see a workspace git dependency.**
  `web_wasm` is a `[workspace.dependencies]` entry and the lock is the
  root's `mote.lock`, but `monad check motes/forge-webgl` (or
  `monad test motes/forge-app`) fails with "not in mote.lock":
  `Build.verify_home` reads the MEMBER's directory. Run `-w` from the root.
- **A nested struct literal infers no field types.** `Result.ok { ... }`
  inside a `match` arm inside a `do` block never reaches the checker with an
  expected type, so the fields become bare type variables and the affine
  gate fires before a `Copy` instance can be selected. Use a named
  constructor def. The `<-` form has the same problem (gap G3).

`MLIR`/GPU: monad's plan references an MLIR-based backend and a `Buf E`
heap kind (`runtime/src/runtime_core.c`, `plans/bootstrapping/mlir-codegen.md`).
Not here yet; GPU codegen is a future `forge-render` backend.

## Workspace structure

```
forge/
├── mote.toml                    # [workspace] members = ["motes/*", "games/*"]
├── devenv.nix
└── motes/
    ├── forge-core/               # ECS, WorldM transformer stack, commands, query
    │   ├── mote.toml
    │   └── src/
    │       ├── lib.mo            # re-exports
    │       ├── ecs.mo             # Entity, ComponentId, Column, Archetype, World
    │       ├── world_m.mo         # WorldM = StateT World M; Monad/MonadState
    │       ├── commands.mo        # WorldCommand, CommandBuffer, flush (WorldM)
    │       ├── query.mo           # Query, iteration, Changed filter
    │       └── tests/
    │           ├── ecs_tests.mo
    │           ├── ecs_mutation_tests.mo
    │           ├── world_m_tests.mo
    │           ├── commands_tests.mo
    │           ├── query_tests.mo
    │           └── change_detection_tests.mo
    ├── forge-math/               # Vec2/3/4, Quat, Mat3/4, intersection
    │   ├── mote.toml
    │   └── src/
    │       ├── lib.mo
    │       ├── vec.mo
    │       ├── quat.mo
    │       ├── mat.mo
    │       ├── intersect.mo
    │       └── tests/math_tests.mo
    ├── forge-schedule/           # stages, systems over WorldM, fixed timestep
    │   ├── mote.toml
    │   └── src/
    │       ├── lib.mo
    │       ├── schedule.mo
    │       ├── system.mo
    │       └── tests/schedule_tests.mo
    ├── forge-scene/              # transform hierarchy, spawn templates
    │   ├── mote.toml
    │   └── src/
    │       ├── lib.mo
    │       ├── scene.mo
    │       └── tests/scene_tests.mo
    ├── forge-reactive/           # Signal, EventStream over Ref + WorldM
    │   ├── mote.toml
    │   └── src/
    │       ├── lib.mo
    │       ├── reactive.mo
    │       ├── event.mo
    │       └── tests/reactive_tests.mo
    ├── forge-collide/            # collision detection (Phase 10)
    │   ├── mote.toml
    │   └── src/
    │       ├── lib.mo
    │       ├── shape.mo          # Pose, Shape (core + margin), Collider
    │       ├── gjk.mo            # GJK distance, EPA penetration
    │       ├── narrow.mo         # proximity / collide: closed forms + GJK/EPA
    │       ├── world.mo          # Scene of posed colliders, sort-and-sweep broad phase
    │       ├── query.mo          # raycast, overlap, penetrations, shape_cast
    │       ├── controller.mo     # move_and_slide: kinematic character controller
    │       ├── events.mo         # "forge.contacts": started / ended pairs
    │       └── tests/{narrow,scene}_tests.mo
    ├── forge-render/             # backend-agnostic render interface + soft backend
    │   ├── mote.toml
    │   └── src/
    │       ├── lib.mo
    │       ├── command.mo        # RenderCommand, Camera, MeshHandle, ...
    │       ├── extract.mo        # World -> List RenderCommand
    │       ├── backend.mo        # Renderer interface
    │       ├── soft.mo           # headless/soft backend (records commands)
    │       ├── mesh.mo           # MeshData + quad/box/disc/cylinder
    │       ├── material.mo       # Material, TextureDesc, Assets tables
    │       ├── plan.mo           # frame_plan: commands + assets -> FramePlan
    │       ├── pick.mo           # pick_entity
    │       └── tests/render_tests.mo
    ├── forge-webgl/              # WebGL executor of a FramePlan (web-only)
    │   ├── mote.toml             # targets = ["web"]
    │   └── src/
    │       ├── lib.mo
    │       ├── shaders.mo        # GLSL ES 1.00 flat + textured
    │       └── renderer.mo       # WebGlRenderer: programs, uploads, submit
    ├── forge-app/                # App builder, plugins, IO main loop
    │   ├── mote.toml             # targets = ["web"]; bin forge-app-web
    │   └── src/
    │       ├── lib.mo
    │       ├── app.mo            # App, app_frame / app_frame_dt, CameraRig
    │       ├── plugin.mo
    │       ├── input.mo          # Input: keyboard/pointer state as a world resource
    │       ├── orbit.mo          # Orbit camera driven by Input; follow; editor nav
    │       ├── hud.mo            # HUD key -> text resource, mirrored to data-hud-* on the web
    │       ├── pick.mo           # world_pick: collider raycast, else mesh bounds
    │       ├── web.mo            # forge_app::web: browser frame driver (web-only)
    │       ├── main.mo           # demo bin
    │       └── tests/app_tests.mo
    ├── forge-studio-core/        # platform-neutral studio document + plugins (native)
    │   └── src/{document,importer,registry,sample}.mo, tests/
    └── forge-studio/             # the web editor (targets = ["web"]; bin forge-studio-web)
        ├── src/{app,main,lib}.mo
        └── web/index.html
games/
└── mo-venture/                    # the example game (targets = ["web"]; bin mo-venture-web)
    ├── src/{tune,level,mo,look,rules,controls,bot,game}.mo, main.mo, tests/
    └── web/index.html
monad script web-build [app]       # wasm build + host JS into target/web/<app>
monad script web-serve [app]       # build + serve for a browser (README.md)
monad script web-smoke [app]       # build + stub-GL smoke in Node, per app
tests/web/forge_webgl_smoke.mjs, mo_venture_smoke.mjs, studio_smoke.mjs
web/                               # index.html + floor texture for the demo
```

Each mote depends on `forge-core` (and its own extra deps) via `path`.

## Verified end-to-end (2026-11-11)

Everything in Phases 1-2 was verified against the installed toolchain
`monad 38e2790` (`~/.monad/downloads/nightly-2026-11-11-38e27906`), from the
forge root, in the `devenv` shell:

```
monad check -w                     # 39 files, 0 errors
monad test -w                      # 241/241 tests passed
```

By mote: forge-core 40 (13 in-`ecs` unit tests, 4 change-detection, 3 commands,
5 ECS mutation, 4 ECS shape, 5 query, 6 `world_m`), forge-math 75 (12 `num`,
12 `vec`, 9 `quat`, 14 `mat`, 17 `intersect`, 11 cross-module); forge-schedule 37
(14 `system`, 12 `schedule`, 11 cross-module); forge-scene 13 cross-module;
forge-reactive 31 (14 `reactive`, 11 `event`, 6 cross-module); forge-render 29
(7 `command`, 8 `backend`, 2 `soft` (re-exported), 13 cross-module);
forge-app 15 (8 `app`, 2 `plugin`, 5 cross-module). `ecs.mo` alone also reports `ok` under a plain
`monad check` outside the shell.

**Re-verified 2026-11-17** (`monad 7a9b25f`, after Phase 9a): `monad check
-w` 48 files, 0 errors (forge-webgl and `forge_app::web` included);
`monad test -w` **312/312** — forge-core 47, forge-math 91, forge-schedule
42, forge-scene 15, forge-reactive 35, forge-render 60, forge-app 22.
`monad script web-smoke`: the demo builds for `wasm32-unknown-unknown` and
passes the stub-GL smoke in webgl2, webgl1 and no-WebGL modes.
After web input (same day): forge-app **37/37** (+14 `input.mo`, +1
`app_frame_input`), so 327 in all; the other motes are unchanged. The
smoke also asserts the keyboard move, and `monad script web-serve` serves
`app.wasm` as `application/wasm`.

**`monad check` is not the gate.** Of the failures that had to be fixed here,
one (`monad check`) was a type error; the other three type-checked and only
failed under `monad test`, at LLVM lowering or at run time:

- a class-default method (`MonadState.get_map`) spliced into an instance, whose
  body referenced `@modify_get` — an undefined symbol at lowering;
- an inline `[Constraint]`-bearing call used as an argument
  (`WorldM.run_state (WorldM.put w) s`) — a miscompiled partial shim, driver
  `exited -1` with no message;
- my first hand-written `get_map`, which returned the value instead of the
  value *paired with the threaded state*, so the driver destructured a
  non-constructor.

Every transformer-stack path is now executed by `world_m_tests.mo`, so a
regression in any of these three shapes fails loudly again.

## Implementation phases

### Phase 0: Toolchain re-baseline (P0) — **done**

- [x] Re-verify every old "gap"/"blocking bug" against the installed
      toolchain; record results in "Toolchain baseline".
- [x] Confirm the affine rule and its three escape hatches.
- [x] Confirm the old Any-boxed sibling-corruption bug is gone (`monad eval`).

### Phase 1: forge-core — affine-safe ECS on efficient structures (P0) — **done**

**Mote:** `motes/forge-core/`

As built (and verified: see "Verified end-to-end" above):

1. `src/ecs.mo` — the data model. One column per component, rows strictly
   parallel to an archetype's sorted component ids.
   - `Entity { id, generation }`, `ComponentId { id : I64 }`, `Loc
     { archetype, row }`, `Freed { id, generation }`, `Column { data : List Any,
     len : U64 }` — `#[derive Copy Clone ...]` (all-scalar, except `Column`
     whose single `List Any` is only ever read).
   - `ComponentRegistry { by_name : HashMap String I64, by_id : HashMap I64
     String, next : I64 }` interns each component name to a dense `I64` once.
   - `Archetype { key : String, ids : List ComponentId, columns : List Column,
     entities : List Entity }` — `key` is the canonical (sorted) id list
     rendered as a string, so a `HashMap` indexes archetypes in O(1).
   - `ComponentStorage { archetypes, archetype_index, entity_location : HashMap
     U64 Loc, free_ids : List Freed, next_id, clock, last_changed : HashMap U64
     (HashMap I64 U64), registry }` and `World { storage }`.
   - **`Array` is not usable**: the installed `std::array` declares `Array`
     without `pub`, so a mote cannot name it. Columns are `List Any` with an
     O(1) `len`. (Replace with `Array` if it ever becomes public — the column
     API is the only surface that would change.)
   - **`Copy` policy:** `ComponentStorage`/`World`/`ComponentRegistry` carry a
     **hand-written identity `instance Copy`** (`Pair.pair x x`) — every field
     is an immutable handle, so the duplicate shares. `Column`/`Archetype`
     derive `Copy` (they satisfy the affine gate; nobody elaborates
     `Copy.copy` on them, and a derived copy of a `List` field could not).
   - **No `Pair` in the result position.** Multi-field results are named
     monomorphic `Copy` structs — `Interned`, `InternedAll`, `Located`,
     `Spawned`, `Pushed`, `Moved`, `RemoveResult`, `SetResult`, `Alloc` — because
     a `Pair`'s two halves cannot both be read under the affine rule.
   - Pure operations: `spawn` / `despawn` / `insert_component` /
     `remove_component` / `set_component` / `get_component` /
     `get_component_named` / `changed_since` / `mark_changed`. They are pure
     `World -> World` (or `-> Spawned`/`-> SetResult`); the `WorldM` wrappers
     are the app's concern (Phase 2 / Phase 4), not the model's.
   - Archetype migration finds-or-creates the archetype for the new component
     set, moves the row, and updates `entity_location`.
   - Row removal is **swap-remove**: the last row fills the freed slot and the
     moved entity's location is rewritten in one place, so despawn/insert/remove
     stay O(1) in the archetype.
   - Non-`Copy` recursive helpers take reused arguments as `Shared` (the
     `std/map.mo` pattern) or take a second owner via
     `Clone.clone (Shared.of x)`.
2. `src/world_m.mo` — the transformer stack (Phase 2).
3. `src/commands.mo` — `WorldCommand` sum type, `CommandBuffer`, `Commands`, and
   `flush : World -> CommandBuffer -> World`:
   `commands_spawn` / `commands_despawn` / `commands_insert` / `commands_remove`.
4. `src/query.mo` — `query_iter` / `query_entities` / `row_select`, plus
   `ChangedFilter { key : String, last_seen : U64 }` and
   `passes_changed_filter`.
5. Tests: the three previously "blocked" files (`ecs_mutation_tests`,
   `change_detection_tests`, and the query tests) are folded back into the
   normal suite and are green; the stale "blocked by toolchain bug" headers are
   gone.

### Phase 2: forge-core — the WorldM transformer stack (P0) — **done**

**Mote:** `motes/forge-core/`

The flexibility requirement: systems are described as computations, not as
`World -> World` functions, so the same system runs purely in a test, over
`IO` in the app, and over `ResultT String IO` when fallible.

```monad
use init::transformers {StateT}

/// A world-threading computation over ANY base monad M.
pub type WorldM (M : Type -> Type) (A : Type) { mk (un : StateT World M A) }
```

1. `WorldM.run` (to the underlying `StateT`) and `WorldM.run_state (m) (w) :
   M (Pair World A)`.
2. `WorldM.get` / `WorldM.put` / `WorldM.modify` / `WorldM.lift` (delegating
   to `StateT`).
3. `instance [Monad M] Monad (WorldM M)` and `instance [Monad M] MonadState
   (WorldM M)`. The `MonadState` instance **re-declares `modify` and
   `get_map`** even though they are class defaults: omitting them makes the
   compiler splice the default body, which references the class-level
   `modify_get` and dies at LLVM lowering (see the gotchas table).
4. `type PureWorld A { mk (run : WorldM Id A) }` and
   `PureWorld.run (m : WorldM Id A) (w : World) : Pair World A`. (`run` takes
   a `WorldM Id A`, not a `PureWorld A`.)
5. `AppWorld` (`WorldM IO`, run with `AppWorld.run`) and `FallibleWorld`
   (2026-11-17, both executed by `world_m_tests.mo`). **`FallibleWorld` is
   NOT `WorldM (ResultT String IO)`**: that stack type-checks but
   `Monad.pure` through a transformer over a transformer is miscompiled
   (gap G1), so `FallibleWorld A` is its own monad over
   `World -> IO (Result String (Pair World A))`, with `lift` from
   `WorldM IO`, `fail`, `of_result`, `get`, `modify`.

**Verified end-to-end:** `motes/forge-core/src/tests/world_m_tests.mo`
executes every stack path (6 tests): `bind` reading the world, `.run_state`
preserving it, `put`, `modify`, the `MonadState.get_map` class method, and the
`PureWorld` alias. **This is the gate that matters** — the `Monad`/`MonadState`
instances type-checked long before they ran, and three separate codegen/lowering
bugs only appeared when the test was executed.

### Phase 3: forge-math (P1) — **done**

**Mote:** `motes/forge-math/`

As built (52 unit tests + 11 integration tests, all green):

- `src/num.mo` — the F64 layer above (`f64_sqrt`/`sin`/`cos`/`abs`/`min`/`max`/
  `clamp`, `pi`/`tau`, `f64_approx`). Not exported from `lib.mo`.
- `src/vec.mo` — `Vec2`/`Vec3`/`Vec4` as monomorphic `#[derive Copy Clone Debug]`
  structs with `.x`/`.y`/`.z`/`.w`. Operations are suffixed by size (`v3_add`,
  `v2_dot`, ...) rather than class-based. `v3_cross`, `v3_normalize`,
  `v3_reflect`, `v2_perp`, `v4_to_v3` (perspective divide as a value).
- `src/quat.mo` — `Quat` (`w = cos(theta/2)`); `quat_from_axis_angle`,
  `quat_mul` (Hamilton), `quat_rotate` (`v + 2 q_v x (q_v x v + w v)`),
  `quat_rotate_inv`, `quat_normalize`, `quat_slerp` (**nlerp** — there is no
  `acos`), `quat_same_rotation` (sign-insensitive), `quat_angle`.
- `src/mat.mo` — `Mat3`/`Mat4` stored as **columns of `VecN`** (column-major,
  which is what a GPU wants and makes `m * v` a weighted column sum).
  `mat4_identity`, `translate`, `scale`, `mat4_from_quat`,
  `mat4_rotate_axis_angle`, `mat4_trs` (`T*R*S`), `mat4_transform_point` /
  `_dir`, `mat4_mul`, `mat4_mul_vec4`, `mat4_transpose`, `mat4_perspective`,
  `mat4_orthographic`, `mat4_look_at`, `mat4_to_mat3`. **One stated convention:**
  right-handed, depth to `[-1, 1]` (OpenGL).
- `src/intersect.mo` — `Ray`/`Plane`/`AABB`/`Sphere`;
  `ray_intersects_sphere`, `ray_intersects_aabb` (slab method),
  `aabb_intersects_aabb`, `sphere_intersects_sphere`, `ray_intersects_plane`,
  `plane_distance`, `aabb_contains`.
- `src/tests/math_tests.mo` — the cross-module pipeline: MVP composition, TRS
  ordering, a projection landing a point at NDC center, slerp, and camera-ray
  picking.
- `src/lib.mo` re-exports the whole surface (not `num`).

**Acceptance met:** `monad check -w` clean, `monad test -w` green (see
"Verified end-to-end").

### Phase 4: forge-schedule (P2) - **done**

**Mote:** `motes/forge-schedule/` (depends on `forge-core`)

As built (37 tests: 14 `system`, 12 `schedule`, 11 in `tests/schedule_tests.mo`):

- `src/system.mo` - the 12-stage `ScheduleState` enum with `stage_ordinal`
  (pipeline order, not declaration order), `stage_name`, `all_stages`; the
  `System` record (`name`/`stage`/`reads`/`writes`/`run`); conflict analysis
  (`ids_overlap`, `systems_conflict`) and greedy batching (`batches`,
  `batch_count`); and the fixed-timestep `Clock` (`clock_advance` -> `{clock,
  steps}`).
- `src/schedule.mo` - the `Schedule` builder (`add_system`, `add_system_to`),
  stage queries, and the runners: `run_stage`, `run_schedule[_pure]`,
  `run_fixed_steps`. Plus the `Time` resource (`time_advance` folds
  `clock_advance` and carries `fixed_steps`).
- `src/lib.mo` re-exports both; `src/tests/schedule_tests.mo` drives the
  pipeline (frames, fixed steps, ordering, batching-as-metadata).

**Two deliberate deviations from the plan**, both because the pure schedule is
what `monad test` can actually run:

1. **`System` carries `WorldM Id Unit`, not `WorldM IO Unit`.** Everything is a
   pure `World -> World` schedule, so it runs (and is tested) with no IO. The
   `WorldM IO` app variant is Phase 7.
2. **Systems run in registration order within a stage, sequentially.** The
   conflict-based `batches` are computed and tested, and exposed as
   `stage_batches` metadata, but *executing* a batch on fibers -- with the
   `CommandBuffer` handle a `WorldM IO` system needs to enqueue anything --
   is Phase 7's job. A pure reorder would also be wrong: a later system may
   depend on an earlier one's side effect with no declared read/write overlap.

### Phase 5: forge-scene (P3) - **done**

**Mote:** `motes/forge-scene/` (depends on `forge-core`, `forge-math`)

As built (13 tests in `src/tests/scene_tests.mo`):

- `src/scene.mo` - `NodeTransform` (translation/rotation/scale), `Parent`,
  `GlobalTransform`, all `#[derive Copy Clone Debug]`; the component-name
  constants (`forge.transform`/`forge.global_transform`/`forge.parent`);
  spawners (`spawn_transform`, `spawn_transform_child`, `spawn_child_at`);
  typed accessors (`entity_transform`/`entity_global`/`entity_parent`); and
  the top-down propagation pass (`propagate_transforms`).
- `src/lib.mo` re-exports the surface.

Component values are boxed into the ECS as `Any`; the accessors unbox them
with a typed `let` (`match v { Any.any x => let t : NodeTransform := x in t }`) --
the only route back from `Any`, which erases the payload type. Everything the
mote needs from a `World` goes through forge-core's public API
(`get_component_named`, `query_entities`); it never reaches into
`Archetype`/`ComponentStorage` internals, so a cross-crate field access is not
a hazard here.

**`Children` is not stored** (the plan listed it). Children are found by
reading every entity's `Parent`, which keeps one source of truth.
`propagate_transforms` builds a `parent id -> children` index in ONE pass
first (2026-11-17), so propagation is linear; the old per-node scan was
O(n^2).

**`#[terminating]` on the propagation recursion is load-bearing:** it descends
into a FILTERED child list, not a structural subterm, so the checker cannot
see the decrease. (A cyclic parent graph would therefore loop; component
chains are assumed acyclic, as in every ECS.)

**This phase found a real forge-core bug.** `archetype_swap_remove` moved the
swapped row's COLUMNS but not its ENTITY handle, so after any mid-list removal
`entities[row]` kept naming the departing entity -- and every walk by row index
(`query_iter`, forge-scene's `all_transformed`) returned the wrong entity. It
was invisible until forge-scene's tests exercised a depth-3 hierarchy: every
existing forge-core test either appended rows or removed the LAST one
(`archetype_truncate`), and a depth-2 parent/child case only ever appends, so a
single propagation looked correct while a grandchild was silently never
reached.
Fixed in `ecs.mo` (`copy_row` now copies the handle too), pinned by
`test_mid_list_swap_remove_moves_the_entity_handle`.

### Phase 6: forge-reactive (P4) - **done**

**Mote:** `motes/forge-reactive/` (depends on `forge-core` (path only), `std::ref`)

As built (31 tests: 14 `reactive`, 11 `event`, 6 cross-module):

- `src/reactive.mo` - `Signal A` (`value` + a `version` bumped per write);
  `signal_new`/`signal_get`/`signal_version`/`signal_set`/`signal_update`;
  `Derived A` (a recompute-on-read view) with `derived_get`;
  `signal_map`/`derived_map`/`signal_zip2`/`signal_zip3`/`signal_fold`.
- `src/event.mo` - `EventStream A` (a `Ref (List A)` + a per-frame budget);
  `event_send`/`event_pending`/`event_drain`/`event_drain_all`/`event_clear`.
- `src/lib.mo` re-exports both; `src/tests/reactive_tests.mo` drives them
  together (a budgeted drain feeding a signal, a derived chain, a zip).

**Everything is `IO`** (`std::ref`'s natives), and both types are
parameterized -- so neither is `Copy` (a parameterized type cannot have a
`Copy` instance) and both travel as `Shared (...)`; each accessor destructures
the handle exactly once. This is the same shape `init` uses for `ReaderT`'s
non-`Copy` environment.

**Two deliberate design choices, both simplifications of the plan:**

1. **`Derived` recomputes on read** instead of a subscription graph. A real
   graph needs mutable listener lists and set-time callbacks; a thunk that
   reads its sources is always current and needs no invalidation. `Memo`
   (`signal_memo`, 2026-11-17) is the cached form: last value + the source
   version it was computed at, recomputed only after a write.
2. **`EventStream` is one queue, not `EventWriter`/`EventReader` handles.**
   `event_drain` returns the batch under the budget; a per-reader cursor would
   be the next step if two consumers ever need independent views.

`event_drain`'s read-then-truncate is a `Ref.get` followed by a `Ref.set`,
NOT one atomic `Ref.update`: `Ref.update` returns the NEW value, so it cannot
hand back the prefix it removed. That is sound for one writer + one reader per
frame, which is the intended shape, and it is documented in the module.

### Phase 7: forge-app - App builder, plugin, IO main loop (P5) - **done**

**Mote:** `motes/forge-app/` (depends on all five others)

As built (15 tests: 8 `app`, 2 `plugin`, 5 cross-module):

- `src/plugin.mo` - `Plugin` = a name + an `IO Unit` setup, plus the named-only
  constructor. `Copy` (hand-written): a plugin is a value.
- `src/app.mo` - `App`, a PURE description (schedule + plugins + renderer +
  initial world + camera + clear colour + frame budget); the builder
  (`app_add_plugin`, `app_add_system`, `app_set_*`); and the loop
  (`app_step`, `app_run`).
- `src/tests/app_tests.mo` - the WHOLE stack on one path: forge-scene builds a
  meshed hierarchy, forge-render extracts it, the recording backend shows the
  frame came out `clear, set_camera, draw, present`.

`app_step` is, in order: `propagate_transforms` -> `run_schedule_pure` ->
`extract` -> `renderer_submit` + `renderer_present`. Those last two are the
only IO in the mote, and `App` itself is inert until `app_run` -- which is
exactly what makes the loop testable.

**Deviations from the plan:**

1. **`app_run` returns the final `World`**, not `IO Unit`. A caller that does
   not want it ignores it, and every frame's effect stays observable in a test.
2. **The fixed-timestep accumulator is wired in (2026-11-17), as
   `app_frame_dt`.** The clock is a `Time` resource IN the world (a singleton
   entity, `world_time`), advanced by `dt` each frame, and
   `run_schedule_timed` repeats `fixed_update_s` by the accumulated step
   count. The real clock source is the browser's rAF timestamps
   (`forge_app::web`). `app_run` still runs a fixed frame count with no clock.
3. **No `DefaultPlugins` list.** There is nothing in the stack a default set
   would have to register yet (the renderer and camera are plain `App` fields,
   not resources). It becomes meaningful once there are resource-bearing
   plugins to package.

### Phase 8: forge-render - backend-agnostic render interface (P6) - **done**

**Mote:** `motes/forge-render/` (depends on `forge-core`, `forge-math`, `forge-scene`)

The whole point: **the core never knows which backend draws.** `extract` turns
a `World` into a pure `List RenderCommand`, and a `Renderer` consumes it;
adding a GPU or WebGL backend is a new `Renderer` variant, not a core change.

As built (29 tests: 7 `command`, 8 `backend`, 2 `soft`, 13 cross-module):

- `src/command.mo` - `MeshHandle`/`MaterialHandle`/`RenderColor`/`Camera`, and
  `RenderCommand` as a **payload-carrying `Copy` enum** (`clear_cmd`,
  `set_camera_cmd`, `draw_mesh_cmd`, `present_cmd`) with smart constructors
  and `command_kind`/`is_draw`/`count_draws`.
- `src/backend.mo` - the `Renderer` interface as an **enum** (`soft` records
  into a `Ref (List RenderCommand)`, `headless` drops), with `submit`,
  `present`, `resize`, `shutdown`, and inspection (`recorded`, `size`).
- `src/soft.mo` - thin named entry point for the recording backend
  (`soft::new`, `soft::recorded`).
- `src/extract.mo` - the `forge.mesh` component, its typed `Any` accessor, and
  `extract (world) (camera) (background) : List RenderCommand` =
  `clear, set_camera, draw* <, present>`. An entity is drawn iff it carries
  BOTH a mesh and a `GlobalTransform`.
- `src/tests/render_tests.mo` - the whole pipeline with no GPU: build a scene,
  extract, hand it to the soft backend, assert the recording.

**Two design points:**

1. `Renderer` is an **enum, not a record of closures**. A struct cannot hold a
   `-> IO Unit` field (`term_to_expr_value: unsupported term shape`); an enum
   also makes the backend choice exhaustive.
2. `extract` takes the `Camera` as a **plain argument** rather than reading a
   camera resource out of the world. Components are `Any` and a camera is a
   natural value for the caller (the app) to own; storing it would add an
   interning round trip for no benefit yet.

**Later backends (no core change):** a `web_wasm` WebGL `Renderer` variant, and
a GPU/MLIR one, exactly as the interface promises.

### Phase 9a: WebGL backend (P6b) - **done**

The design is `plans-monad/implementations/web-webgl.md` (Forge P3–P5).
As built (2026-11-17):

1. **forge-math picking.** `mat4_inverse : Option Mat4` (2x2
   sub-determinants), `mat4_to_list` (column-major, the `uniformMatrix4fv`
   layout), `ray_sphere_hit`/`ray_aabb_hit`/`ray_plane_hit : Option F64` with
   the `Bool` forms rewritten on top, and `screen_to_ray (inv_view_proj) (w)
   (h) (x) (y)` (top-left pixel origin). `num`'s `sin`/`cos`/`sqrt`/`pi` and a
   new `f64_of_i64` are now re-exported (a mesh builder needs them).
2. **forge-render data + the shared core.** `mesh.mo` (`MeshData`:
   interleaved `x y z u v`, CCW triangle indices; `mesh_quad`/`box`/`cube`/
   `disc`/`cylinder`, `mesh_bounds`), `material.mo` (`ShaderKind
   {flat, textured}`, `TextureDesc`, `Material`, and `Assets`: dense
   handle -> data tables), `plan.mo` (`frame_plan assets cmds : FramePlan` —
   clear, camera, resolved `DrawCall`s in order, unknown meshes skipped and
   counted, unknown materials -> flat white) and `pick.mo` (`pick_entity`:
   nearest hit of a ray against each drawable's local bounds).
   **`frame_plan` is the shared core:** every decision a backend could
   disagree on is made here, purely, and is natively tested. Packing moved
   to `Gl.f32_buf`/`i32_buf` (`std::buf`), so forge-render has no IO.
3. **`app_frame`.** `app_frame (a) (w) : Frame {world, commands}` is
   propagate -> schedule -> propagate -> extract; `app_step` is `app_frame`
   + submit/present (existing tests unchanged; a new one asserts the
   equivalence). `app_frame_dt` adds the clock; `app_plan` resolves against
   `App.assets`. The second propagate means a system's moves are drawn the
   same frame.
4. **`motes/forge-webgl`** (`targets = ["web"]`, no tests of its own):
   `WebGlRenderer` holds two GLSL ES 1.00 programs (work on WebGL1 and 2),
   per-mesh VBO/IBO (32-bit indices; setup fails clearly without
   `OES_element_index_uint`), per-texture `GlImage` polled each frame (a
   textured draw is drawn flat until its image is ready). `webgl_submit`
   executes a `FramePlan`; on context loss it draws nothing and the first
   frame after restore relinks and re-uploads everything.
5. **`forge_app::web`** (web-only, not re-exported by `lib.mo`):
   `web_mount app rig` / `web_dispatch` / `web_tick` are the bodies of the
   three loader exports. `web_tick` takes no app: the mounted model lives in
   oak's state, and passing the app would rebuild it (and its level) on every
   frame. rAF timestamps -> `dt` (clamped to 0.25 s) ->
   `CameraRig` camera for the canvas aspect -> `app_frame_dt` -> `app_plan`
   -> `webgl_submit`; a canvas click picks against the last frame's world
   and sets `data-picked`. The page is an Oak program: the canvas, HUD and
   touch UI are `Oak.Node`s, and the animation-frame subscription drives
   the frame effect.
6. **Demo + parity.** `src/main.mo`: a spinning cube with an orbiting
   cylinder and a spinning cap over a textured floor. Parity is structural
   (both backends consume the commands `frame_plan` resolves) and asserted
   natively (`test_soft_recording_and_plan_agree`); on the web side
   `monad script web-smoke` builds the bin for `wasm32-unknown-unknown` and
   runs `tests/web/forge_webgl_smoke.mjs` over monad's `stub_dom`/`stub_gl`
   in webgl2, webgl1 and no-WebGL modes.

7. **Input** (2026-11-17, after 9a). `forge_app::input` (native, tested):
   a pure `Input` (held / pressed / released keys by physical
   `KeyboardEvent.code`, pointer position and per-frame motion, buttons,
   wheel) folded from `InputEvent`s with `input_apply` and cleared per frame
   with `input_end_frame`; installed in the world as the `"forge.input"`
   singleton resource by `app_frame_input`, read by systems with
   `world_input`. `forge_app::web` registers one handler id for
   `keydown`/`keyup`/`blur` on `window` and
   `pointermove`/`pointerdown`/`pointerup`/`pointerleave`/`wheel` (no page
   scroll) on the canvas, prevents the scroll default for Space and arrows,
   and reads only the fields each event kind carries. The demo moves its
   hierarchy with WASD/arrows; the smoke asserts the move through the real
   loader.
9. **Orbit camera** (2026-11-18). `forge_app::orbit` (native, 11 tests):
   `Orbit {target, yaw, pitch, distance}` updated from `Input`
   (secondary/middle drag and Q/E/R/F rotate, the wheel zooms, pitch and
   distance clamped); `app_add_orbit_camera` adds the system, which
   publishes `"forge.orbit"` and a `"forge.camera_rig"` resource.
   `app_frame_viewed` extracts with a camera chosen from the world AFTER the
   systems ran, so the web host draws and picks with the published rig (its
   `web_mount` rig until then) and a camera move shows the same frame. The
   canvas suppresses its context menu. The demo's WASD is camera-relative
   (`orbit_forward`/`orbit_right`); the smoke asserts that and that a drag
   and the wheel change the view while an idle frame repeats exactly.
8. **Browser run.** `monad script web-serve` builds into `target/web/` (via
   `monad script web-build`, shared with the smoke) with `web/index.html` and
   a generated checker `forge-floor.png`, and serves it on localhost.
   README.md has the instructions.

**Not done:** a manual check in a real browser (no browser in this
environment); `monad script web-serve` is the way to do it.

### Phase 10: forge-collide — collision detection (P7) — **done**

As built (`motes/forge-collide`, 46 tests):

- Shapes are a CORE (point, segment, box, hull) plus a MARGIN (radius), so
  spheres and capsules are exact and a new convex shape needs only
  `support_core`. A `Pose` is position + orthonormal axes, from the root's
  `NodeTransform` or a child's `GlobalTransform`; scale is ignored.
- `proximity` (signed distance, normal A->B, surface points) uses closed
  forms for planes, sphere/capsule pairs (segment-segment) and sphere-box;
  everything else is GJK on the cores, then SAT for box-box and EPA for the
  rest when the cores overlap. GJK/EPA agree with the closed forms to 1e-6
  over a table of poses. **Deviation:** a contact is one point (the
  deepest); the clipped 4-point box manifold is left for Phase 12.
- Broad phase: merge sort on min x, then sweep; planes pair with all.
  Equals brute force on a 25-shape scatter.
- Queries: `raycast` (exact for sphere/box/plane, conservative advancement
  for capsule/hull), `overlap`, `penetrations`, `shape_cast` (conservative
  advancement; only obstacles the motion approaches count).
- **Moved here from Phase 12:** the kinematic character controller,
  `move_and_slide`: depenetrate, then horizontal and vertical passes of
  cast-and-slide (up to 4 hits), stepping up to 0.3 against walls when
  grounded, ground snap. Tested: lands, slides along walls, climbs a step,
  refuses a 1.0 ledge, slides down a 60° slope, snaps down a small drop.
- Contact events: `contacts_update` / `collision_system` diff the touching
  pairs per frame into `"forge.contacts"` (current, started, ended).
- Picking: `forge_app::pick::world_pick` raycasts colliders and falls back
  to mesh bounds; the demo's meshes have box colliders.
- **Budget, not met yet:** 200 densely touching colliders (~400 narrow
  pairs) take 27 ms natively, above a 60 Hz frame. Mo Venture's scale
  (about 50 colliders, few touching) is well inside. Optimise before Phase
  12 (cheaper box-box, fewer `sqrt`, cached poses).
- forge-math: `f64_sqrt` now rescales into [0.25, 4) before Newton
  (`sqrt 0` was 6e-8, which broke every zero-length check).

The original design follows.

A new native mote, `motes/forge-collide` (deps: forge-core, forge-math,
forge-scene). Pure functions over the `World`, tested natively. Physics
(Phase 12) is its first consumer, but games use it on its own for
triggers, overlap tests and ray queries.

1. **Shapes and the `Collider` component.** `Shape` enum: `sphere r`,
   `box half_extents` (oriented by the entity's `GlobalTransform`, so an
   OBB), `capsule r half_height` (along local y), `plane normal d`
   (static, infinite), `convex points` (a hull given as points).
   `Collider {shape, offset : NodeTransform, layer : I64, mask : I64,
   is_trigger : Bool}` stored under `"forge.collider"`. Each shape has a
   world-space AABB and a support function (`support shape xf dir : Vec3`).
2. **Narrow phase.** `Contact {normal, depth, point_a, point_b}`. Closed
   forms where they are cheap and exact: sphere–sphere, sphere–plane,
   sphere–box, capsule–sphere, capsule–capsule (segment–segment), box–plane,
   and box–box by SAT over 15 axes with a clipped manifold of up to 4
   points. Every other pair goes through **GJK** (intersection and distance)
   plus **EPA** (penetration depth and normal) on the support functions, so
   any new convex shape only needs a support function. `collide a xa b xb :
   Option Manifold`.
3. **Broad phase.** Sort-and-sweep on x over world AABBs (`List.sort_by`),
   O(n log n) per frame, with a layer/mask filter. A uniform grid is the
   fallback if large flat scenes need it. The output is a list of candidate
   pairs.
4. **Queries.** `raycast world ray max_t mask : Option RayHit` (nearest:
   entity, t, point, normal), `overlap world shape xf mask : List Entity`,
   and `shape_cast` (a swept sphere or box, by conservative advancement on
   GJK distance) for character movement. `forge-render`'s `pick_entity` can
   move onto `raycast` once meshes get colliders.
5. **Contact events.** A `collision_system` (update stage) writes this
   frame's overlapping pairs to the `"forge.contacts"` resource. It diffs
   them against the previous frame to emit `CollisionStarted` /
   `CollisionEnded` (and trigger enter/exit), which systems read like
   `Input`.
6. **Tests.** Analytic cases for every closed-form pair (touching,
   separated, deep, edge-on). GJK/EPA must agree with the closed forms
   (within 1e-6) over a fixed table of poses. The broad phase must return
   exactly the brute-force pair set. Raycasts get hit distances and
   normals. Events get start/stay/end over three frames.
7. **Demo and smoke.** Colliders on the demo meshes. Clicking uses
   `raycast` instead of the render bounds. The moving cube can't pass
   through a new static wall (a slide along the contact normal). The smoke
   asserts the wall stops the move.

Risks: F64 robustness in GJK/EPA (degenerate simplices, tolerance
selection) and the cost of persistent lists in the broad phase. Budget: 200
colliders at 60 Hz in wasm, checked with a bench before Phase 12 builds on
it.

### Mo Venture — the example game — **v3 done**

`games/mo-venture`: a 3D platformer starring Mo, forge's acceptance test.
Each engine phase lands with the game features that need it.

- **v1 (on Phase 10).** The Skyway level as data (14 platforms, 20 sparks,
  2 checkpoints, a goal). Mo is a capsule moved by `move_and_slide`, with
  momentum, a variable-height jump, coyote time, jump buffering and one air
  dash per jump. The camera is an orbit that follows Mo. Rules: sparks,
  checkpoints, kill plane and respawn, goal, and a HUD through
  `forge_app::hud`. An autopilot (`bot.mo`, P in the browser) runs the
  level's landing spots the way a player does: it jumps where a downward
  `raycast` just ahead finds no ground, or at a step up; it aims in the air
  for the landing spot, and air-dashes at the apex over the dash gap.
- **Engine work it pulled in:** vertex normals and a diffuse light in
  forge-render/forge-webgl (stride 8), `mesh_sphere`, `orbit_follow`, the
  HUD resource mirrored to `data-hud-*`, collider picking, and per-app web
  scripts.
- **Tests:** jump apex and short hop, coyote time, buffered jump, one dash
  per airtime, run speed; every Skyway gap is under 80% of the simulated
  jump (or dash) reach; formatting; bot playthroughs of a tiny level and the
  whole Skyway (goal reached, no falls, both checkpoints, at least 15 of the
  20 sparks: the bot's line passes over a few); determinism. 16 tests. The
  smoke (`mo_venture_smoke.mjs`) runs and jumps by key and lets the
  autopilot climb the stairs, then runs 900 more frames under a 256 MiB
  heap ceiling (peak 50.6 MiB).
- **Runs in the browser since G13 closed:** the game still makes about
  11 MB of garbage per frame, but monad's web collector takes it (peak
  50.6 MiB over ~1140 smoke frames; it used to run out of 4 GB in ~360).
  Native frame cost is high (the Skyway playthrough takes
  ~15 s natively); building the collision scene once per frame instead of
  three times is the first saving.
- **v2 (on Phase 11, 2026-11-20).**
  - **Fixes.** The goal gem used to blow up after about 90 s: forge-math's
    `sin`/`cos` stopped reducing past 21π. Now `f64_wrap_angle` reduces by
    binary long division, and spins wrap their angle. Taps used to be
    dropped: a jump released in its first frame (a one-frame tap, or a
    buffered press let go before landing) was cut at once to about 0.4.
    Now the short-hop cut waits 0.12 s (`min_hop`). A test also checks
    that grounding holds across seams and small steps at 30, 60 and 144 Hz.
  - **New.** One mid-air jump per airtime (Space again). Moving platforms
    (`mover` in the level data, a ping-pong clip) carry Mo through a
    `Carrier` delta and pass their momentum on when Mo jumps off. Squash
    and stretch on take-off and landing, spark pops, waving flags and a
    bobbing gem. A sun (`mo_sun`) that the shadow box and the disc follow,
    casting shadow-mapped shadows (2048², 3×3 PCF; lit-only where depth
    textures are missing).
  - **Touch.** On a touch screen the page shows a stick, JUMP, DASH,
    camera ◀ ▶ and autopilot/restart/next buttons. It is page glue in
    `web/index.html` that sends the same `KeyboardEvent`s the keys do, so
    the game itself is unchanged.
  - **Heroes.** Xiaozhu the piggy and Xiaomao the kitty travel together
    (`look.mo`: `dress_mo`). One is controlled, the other follows, and `C`
    swaps (`mo.mo`: role markers, `mo_swap`). Both are spawned in every
    level; only the controlled one collects.
  - **Levels.** A `Campaign` of four: Skyway, Cloud Steps (air jump),
    Drift Docks (movers) and Sun Spire (everything). `1`-`4` pick a level,
    `Backspace` restarts it, and Enter goes on after the goal. The
    autopilot also handles `act_double`, `act_double_dash`, `act_wait` and
    `act_ride`.
  - **Still to come:** a run cycle.
- **v3 (companions and abilities, 2026-11-22).**
  - **Two characters.** Every level spawns both heroes: the player-marked
    root is controlled, the companion-marked one follows. `find_mo`
    returns the controlled one, so the camera, rules, bot and HUD are
    unchanged. The follower steers to a spot behind the player, jumps
    gaps with the autopilot's probes, and is leashed back when stranded
    (`companion.mo`). Characters do not block each other (collision
    layers).
  - **Abilities.** `X` is contextual (`hero.mo`, `mo.mo`): Xiaozhu's
    body slam falls at 24 u/s and breaks crates it lands among; Xiaomao's
    spin trips switches. Xiaomao also climbs a climbable wall
    automatically while running into it: a short `raycast` from the
    capsule along the push direction (the controller reports a wall but no
    normal), with the wall on the `layer_climb` bit.
  - **Puzzles.** Level data gains climb walls, crates, switches and gates
    (`level_puzzles`, additive so the first four levels are untouched).
    Two new levels, Vine Wall (climb) and Brick Yard (slam, then spin),
    are in the campaign; the autopilot's route learns
    `act_as_kitty`/`act_as_piggy`, `act_climb`, `act_slam` and `act_spin`.
  - **UI.** The page is now an Oak program (`forge_app::web`): canvas,
    HUD, help and the touch controls (stick, JUMP, DASH, camera, ability,
    SWAP, autopilot, restart, next) are `Oak.Node`s drawn from the model;
    `web/index.html` is only the loader.
  - **The companion's slot (2026-11-24).** Two defects, one cause: the
    follower aimed at "behind the player along the player's facing", which
    is the camera->player axis whenever the camera is behind Mo, so it
    stood in the middle of the screen; and that slot jumped by the whole
    follow distance on every turn, so it ran back and forth.
    - The slot is now placed in **camera space**: `follow_behind` (2.6)
      toward the camera and `follow_side` (2.2) to its right, so the
      companion sits low and off-centre, never on the sight line
      (`companion.mo`: `follow_slot`). Candidates shrink toward the player
      until one has ground under it (`scan_step`), and a slot with no
      ground is `Option.none` rather than the player's own feet.
    - **No oscillation.** The slot lives in the `mo.follow` resource
      (`Follow`): the walk latches on at `follow_start` (2.4) and off at
      `follow_stop` (0.9), and a walker keeps the slot it set out for so
      the destination cannot slide under it. The leash fires only after
      `leash_delay` (12 frames) of being stranded and then not again for
      `leash_cooldown` (90), so an outrun player gets one catch-up rather
      than a teleport per frame; it lands the follower *standing on the
      ground* under its slot, never at a guessed height (the old code
      dropped it, which re-fired the leash next frame).
    - **Tests** (`game_tests.mo`): the slot is off the camera axis, on the
      ground, `Option.none` without ground, does not chase small moves,
      latches between start and stop, keeps its slot while walking, and a
      settled follower asks for zero movement.
  - **v4: two players over the web (2026-11-24).** A host's page steps the
    game it already has and ships what it sees; a guest's page sends its own
    hero's intent and draws the host's pose. The broker relays frames and
    decides nothing about the game. Player 2 *is* the companion: with a
    guest present the companion's follow AI is displaced by the guest's
    intent (`mo.mo`'s `intent_for`), and with no guest the code path is the
    single-player one — which every existing playthrough still pins.
    - **The seam in the game** (`games/mo-venture/src/coop.mo`): the guest's
      intent is a world component (`mo.coop.guest`) that wins over the
      follow AI, the host's `state` frame is a pure read of the world, and a
      guest's world takes the host's two poses. `mo_coop_hooks` bundles the
      five functions `forge-app` cannot know (the state text, its inverse,
      the intent write, the clear, and this game's keys-plus-camera intent).
    - **The wire** (`forge_online::net`, 29 tests): every number is an
      INTEGER. `init` has no F64 parser and `Json`'s number reader only
      yields `I64`, so positions travel as milli-units and axes quantized to
      `-1000..1000`. That makes the whole contract exactly round-trippable,
      and a hostile peer cannot hand the game a NaN or a `1e300`.
    - **Rooms, tickets and the relay's policy** (`forge_online::rooms`, 52
      tests): one host and at most one guest per 4-char code drawn from an
      alphabet without `0/O/1/I/L`; codes expire; tickets are single-use,
      short-lived and bound to the signed-in subject.
    - **The broker** (`services/forge-online`): `GET /api/ws-ticket` mints
      the ticket (session-gated, origin-checked) and the upgrade is
      `/api/ws/<ticket>` — a path segment, because a browser cannot set a
      header on a `WebSocket` and `Ctx` exposes no query. The broker now
      serves through moon's TRANSFORMER path (`Server.run_t` +
      `dispatch_t`): a 101 needs the connection's takeover slot, which a
      `Request -> IO Response` route cannot carry. That is the one routing
      change; everything else is a scoped handler. `broker_tests` pins that
      `/api/ws/<bad ticket>` answers 401 rather than falling through to 404.
    - **The page** (`forge-app/src/coop.mo` + `web.mo`): roles, the socket
      URL, the send rates (a host 15 Hz, a guest 20 Hz — COUNTS of frames,
      so no clock and no drift) and what an incoming frame means are native
      and tested (35 tests). The socket is opened IMPERATIVELY and drained
      one frame per tick, because oak applies subscriptions only at mount;
      a browser `fetch` resolves between frames, so the ticket is a
      per-frame state machine, never an effect loop.
    - **End-to-end**: `monad script web-smoke coop` plays the broker with a
      scripted `WebSocket` and a stubbed `/api/ws-ticket`, and checks that a
      guest's intent moves the companion (the discriminator against the
      follow AI), that `welcome` shows the code, that state frames carry
      integers inside the wire's bound, and that `left` ends the session and
      stops sending.
  - **Still ahead:** enemies, a run cycle. Two real browsers over
    `monad script serve-online` remains a manual check (see README).

- **v5: mobile, speed, shading, glTF levels and a start screen (2026-11-25).**
  - **Speed.** The mo-venture smoke (Node, stub GL) went from 193–257
    ms/frame to 61–62 ms/frame (about 3.5x). Its peak is 75 MiB (was 57.6):
    the run now also parses two shipped glTF levels; parsing all six in
    one tick at mount reached 247 MiB, so a level file is fetched only when
    its level is picked. The fixes, in order of effect:
    - `insert_component` writes IN PLACE when the entity already has the
      component (`set_component`); only a new component relocates. Every
      write used to swap-remove and re-append the row, copying each column
      of the archetype several times.
    - `get_component_named` reads the one column instead of rebuilding the
      entity's whole row.
    - transforms propagate once per frame (after the schedule), and a global
      that did not change is not rewritten.
    - the collision scene is built three times per frame, not 5–6:
      `mo.think` (intent + control) shares one, `mo.move` (both heroes'
      moves + the rules) one built after the animators, and the leash (which
      runs after crates may break) its own. Scenes are passed as arguments.
      A first version cached the scene in a resource entity; merely having
      that extra entity changed two bot playthroughs (a missed spark, missed
      checkpoints), which points at a latent entity-handle/id dependency
      somewhere in the game that is still to be found.
    - `overlap` filters by mask and box BEFORE the GJK test; `raycast` skips
      colliders whose box misses the ray's segment.
    - HUD entries, the campaign and the guest intent are written only when
      they change.
    - the web pacer (`forge_app::pace`) steps at most ~60 times a second: a
      120 Hz phone steps every other display frame (and draws nothing in
      between) instead of doing twice the work.
  - **Fixes.** Relocated entities kept generation 0 (`relocate` re-appended
    `entity_new eid 0`), so handles from `spawn` and from queries disagreed
    and a stale handle could despawn a newer entity; now generations are
    kept and `despawn` checks them. `free_ids` was an O(n) append per
    despawn. A level change kept the follower's old slot and intent. The
    bot's and the follower's ground/wall probes hit the heroes' own capsules
    (`layer_all`; now `mo_move_mask`). `ray_box` divided by an exactly-zero
    direction (every vertical probe), which is NaN for a ray starting on a
    face. The step's dt is clamped to 0.1 s (was 0.25).
  - **Shading.** `LightEnv` on `Light`: a hemisphere ambient (sky and
    ground tints), distance fog, and a Blinn-Phong highlight per material
    (`material_with_specular`). Normals are turned by the model's
    inverse-transpose (computed in the vertex shader from the column
    lengths), so scaled hero parts light correctly. The shadow box is
    FITTED to each level once (`light_fit_bounds`), so every platform is
    shadowed, not just the 44 units around Mo. Each level has a `LevelSky`
    (noon, pale, dusk, golden, green, warm). Phones get a 1024² shadow map
    (`webgl_set_shadow_cap`); the map is remade when its size changes.
  - **Mobile.** A floating analog stick (`forge_app::stick`: centred where
    the thumb lands, 0.25/0.15 hysteresis, a `t^1.5` curve; `Input` carries
    it as `TouchAxes`), a RUN toggle (the latched `TouchRun` key), a
    one-finger camera drag on the canvas, a ☰ menu, `dvh` and safe-area
    insets, narrow-screen and short-landscape layouts, keys released on
    `visibilitychange`/`pagehide`, no keys reaching the game while a text
    field has focus, and the ability button finally has a position.
  - **Start screen.** Sign-in (`/api/me`, `/api/providers`, the provider's
    start path; "offline" without a broker), the level list (from the
    campaign), Play, Host this level / Join, and *Load a level (.gltf)*.
  - **glTF** (`motes/forge-gltf`): its own exact-number JSON reader (`jv`),
    an arithmetic binary32 codec, a builder and a reader for static meshes,
    materials and node trees with embedded buffers, and `world_to_gltf` for
    any forge world. Binary glTF (`.glb`) is read and written too: `glb.mo`
    scans the header/chunks by offset over the caller's `Buf` (a direct
    length-prefixed reader; parsec's binary `Bytes` type collides with
    `canopy_text`'s in the native Studio, gap G32), a URI-less buffer 0
    resolves to the BIN chunk, `gltf_glb`/`world_to_glb` emit the container,
    and `gltf_to_glb` converts a loaded single-buffer document (the
    `gltf-convert` script). `level_gltf.mo` maps a level to a scene with
    game data in `extras` and back; a foreign scene of meshes imports as
    platforms. The eight game levels ship as `web/levels/*.gltf`, generated
    and checked by `games/mo-venture-assets`; planetoids, enemies, cannons
    and props travel in the scene/node `extras` too.

- **v6: sign-in fix, signs, obstacles, space sky, sound (2026-11-25).**
  - **atproto sign-in (a v5 regression).** v5 sent every provider to
    `/auth/<provider>/start`, which the broker never had. Now
    `forge_app::signin` maps a provider to its real path:
    - atproto runs in the page (`forge_app::online`): `atproto_web`'s login
      machine, stepped once per frame. Back from the player's server, it
      signs a DPoP proof for `POST /api/atproto/session` (`exchange_claims`:
      `htm`, `htu`, `iat`, `jti`, `ath`) with the key in IndexedDB, and the
      broker answers with a session;
    - dev goes to `/auth/dev`;
    - Discord and Steam are not offered (the broker does not implement them).
  - **Obstacles.** Two new obstacles:
    - crumbling platforms (`kind_crumble`): they fall 0.75 s after the player
      lands and come back 3 s later (`rules.mo`: `crumble_step`);
    - hazard bars (`Hazard`, on `layer_hazard`): they shuttle like movers, and
      a touch sends the player to the checkpoint and counts a fall.

    The autopilot learns `act_wait_hazard`: it waits while a bar is near or
    closing (it remembers last frame's distance, `Bot.hz`). Every level is
    longer, with new sections built on these obstacles.
  - **Signs.** A `Sign` in level data stands before each new move. The
    nearest sign within 2.5 units puts its title and text in the HUD, and the
    page shows a card that can be closed.
  - **Swap safety.** A swap now waits until the other hero stands on ground.
    The longer Brick Yard showed the companion falling off the level near the
    first crate wall (the leash fetches it back); swapping to it then counted
    as the player's fall. The companion's fall itself is still to be found.
  - **Space sky.** `LightEnv` gains a backdrop: a zenith colour, stars and a
    planet; the horizon is the fog colour. `forge-webgl` builds a sky
    program on the first frame that wants one and draws a full-screen
    triangle first, with depth off.
  - **Sound.** Each frame's events go into the HUD entry `sfx` (cleared first
    every frame), and the music id into `music`. The hidden `#forge-audio`
    element mirrors them, and `web/audio.js` plays the matching files under
    `web/audio/`: an effects WAV per event and a four-bar loop per level.
    `monad script render-audio` renders them from the old synth recipes
    (sweeps, filtered noise, arpeggios, ducking); `AUDIO.md` is the sound
    design.
  - **Page.** The goal **ends the level**: `mo.banner` writes `won`,
    `has-next` and `stars` to the HUD, and the play systems (`think`, `move`,
    `signs`) stop, so Mo cannot run off the goal behind the card. The page
    shows a finish card with the stars (goal, every spark, no falls; 1..3,
    `rules.mo`'s `stars_for`), the run's sparks/time/falls, and NEXT / REPLAY
    / LEVELS. Enter and Backspace still do the same from the keyboard. The
    menu has *Next level*. AUTO and `P` work only on localhost / 127.0.0.1.

### Phase 12 (V8, done): advanced physics — planets, radial gravity, escape

**Landed in V8:** `motes/forge-gravity` (planet/uniform fields, field sum,
escape speed), `forge-collide`'s `move_and_slide_up` with the `+y` path kept
verbatim, `forge-physics`' `physics_step_dt_field` per-body provider and
early-out, Mo's smoothed local up and cannon launch lock, the Lunar and Orbit
levels, enemies, dynamic props, and the surface textures. The autopilot stays
planar; the planetoid levels are covered by controller/reachability tests.

The requested shape: Mo can land on **spherical planets with inward
gravity**, walk around them, and **escape the gravity field** with a cannon
or another launcher. Today `move_and_slide` is single-plane: gravity is
`-y`, "ground" is `normal.y >= ground_y` (`forge-collide/src/controller.mo`),
and the snap and step probes all assume up. This is a controller rewrite, not
a tuning change; the plan keeps the single-plane path intact and adds a
gravity-frame path beside it.

1. **A gravity frame, not a gravity constant.** `Gravity` becomes a resolved
   field at a point: `gravity_at (world) (p) : Pair Vec3 F64` (direction,
   magnitude), computed by a new `forge-gravity` mote from
   *gravity volumes* — a planet (centre, radius, surface g, falloff
   `r^-2` inside a `field_radius`, zero outside) and a uniform plane (the
   current levels, unchanged). `mo_step` reads `gravity_at` instead of
   `tune.gravity`. **Pure and testable:** a sphere's field points at its
   centre and falls as `1/r²`; a plane's is constant; two sources sum; the
   field is zero outside every `field_radius` (that is what "escape"
   means). A test asserts a ballistic arc launched from a planet surface
   leaves the field iff its speed exceeds the escape speed
   `sqrt(2gR)` computed by the same code — the physical claim, checked in
   a unit test.

2. **An oriented mover.** `move_and_slide` takes an *up* vector and a capsule
   axis: cast the capsule along `up = -gravity_dir`, project the motion on
   the plane perpendicular to `up`, and define "ground" as
   `dot(normal, up) >= ground_y` rather than `normal.y >= ground_y`. The step
   and snap probes point along `up`. The existing call sites pass
   `up = +y`, so the present behaviour is the `up = +y` case of the new
   signature, pinned by all existing controller tests.

3. **An up vector that turns smoothly.** A planet's field rotates as Mo
   walks; snapping `up` to the local field each frame makes the character
   spin in one-frame jitters at the poles and at seams between volumes.
   Carry a smoothed `up` in `MoState` and rotate it toward
   `-gravity_dir` at a capped rate (`turn_rate` already exists for this)
   with a slerp, so the character banks around a small planet the way it
   should and never snaps. The camera follows the same smoothed up
   (`orbit` gains an `up`).

4. **Sphere collision.** `forge-collide` has boxes and capsules but no
   sphere-as-world. Add a `sphere_solid` collider (already have
   `mesh_sphere` for rendering) and a **sphere-vs-capsule** query, or reuse
   the existing GJK/EPA path with a sphere shape (preferred: it exists).
   Landing on a curved surface is then the ordinary contact path with a
   curved normal, which is exactly what step 2 needs. A test walks a capsule
   around a sphere for a full turn and asserts `grounded` every frame and
   constant height above the surface.

5. **The cannon (escape).** A launcher is a level entity with a direction
   and a speed. Firing sets `MoState.vel` and a short "launched" window
   (input does not damp the launch velocity for `launch_lock` seconds, or
   the controller's `ground_friction` eats it). Once `gravity_at` is zero
   the ordinary ballistics of step 1 carry Mo; when it re-enters a field
   the frame turns and it falls toward that planet. **Tests:** a cannon at
   a planet's surface launches to the neighbouring planet's field and lands
   (a whole trip, assert `grounded` on arrival and the frame switched); a
   launch below escape speed falls back to the same planet.

6. **The levels and the HUD.** A `Lunar`/`Orbit` pair of levels in the
   campaign data (a small planet next to a big one with a cannon between),
   a HUD line for the current gravity ("1.0 g", "0.0 g — free fall"), and
   the autopilot's route unchanged (the bot is planar; the new levels get
   their own simple route or are left to the player).

7. **Where it lands.** `forge-gravity` is a new native mote with tests.
   `forge-collide` gains the oriented mover and the sphere tests.
   `games/mo-venture` gains the levels, the cannon and the HUD line.
   Estimated order: 1 and 2 first (both fully testable without any new
   rendering), then 3, then 4, then 5-6. The single-plane campaign must
   stay green at every step — that is the regression gate.

### Phase 13 (V9, done): content files, bigger planetoids, robots, replay

**Landed in V9:** the ten campaign levels export as **Binary glTF**
(`games/mo-venture/web/levels/<n>.glb` plus `index.json`), and the page
fetches the roster and each picked `.glb` and plays it (a failed fetch keeps
the built-in boot level). `src/content.mo` is the native twin: content-root
resolution, `index.json` parsing, `load_campaign`/`load_level_bytes`, and
tests that load every shipped file. The asset tool writes and byte-checks
`.glb`. `forge-gltf` gained images/textures and textured materials.

Gameplay: planetoids are 3–4× bigger with surface and bridge platforms;
Lunar/Orbit gained moons, and the campaign gained Twin Moons and Ring Run
(ten levels, keys 1–9/0). The camera trails Mo's facing on a planetoid
(an anchored orbit basis, no world-reference snap). Enemies are robot models
and are removed as a tree on slam/spin/stomp. A death replays the section:
the level respawns from its file and the checkpoint run state (sparks kept,
enemies/platforms/crates/switches/gates restored, timer running) comes back.

Models: `games/mo-venture/web/models/models.glb` holds every hero, robot and
reusable object (`hero_xiaozhu`, `hero_xiaomao`, `robot_scout`,
`robot_brute`, `crate`, `switch`, `gate`, `spark`, `post`, `goal`,
`hazard`, `sign`, `cannon`, `prop`), written by
`games/mo-venture-assets/src/models.mo` (one tagged root per model, one
child node per part with a unit mesh and local TRS, palette-named
materials). `src/model.mo` parses it into `Models`; `look.mo` spawns the
parts and the in-code hero/robot/object part tables are gone. The page
fetches `models.glb` (`put_models`/`coop_put_models`), rebuilds the
campaign's `Looks`, and defers the first renderer setup (and Play) until it
settles, so the renderer is created once with the model meshes; a missing
file keeps the placeholder spawns. `export-models`/`check-models` write and byte-check it.
`forge-gltf`'s world writer now keeps an entity's `Name` as the node name
(unnamed nodes keep `entity <id>`, so level files are unchanged).

Decoding a 326 KB model BIN in one wasm tick needed two `forge-gltf` fixes:
`read_le` reads 1/2/4 bytes in one match instead of allocating an
`Option`/`Pair` per byte, and `gltf_mesh_seq` decodes meshes in ascending
order with a `MeshCursor`, so the accessors share one walk of the buffer
instead of re-dropping from its start per accessor (the first cut peaked at
~2.4 GiB before the web collector could run). The model primitives are also
lower-poly (10x16 spheres), and the shipped file is 128 KB. The four-mode
smoke now peaks at 160.8 MiB; frame time after the goal is ~22-32 ms, so the
V9 20 ms target remains Phase 8 work.

Still open from the V9 plan: the one-collision-scene and spawn-index
performance work, and migrating the remaining native playthrough tests from
`src/levels.mo` to the shipped files.

### Phase 11: forge-animate — animation (P8) — **done**

A new native mote, `motes/forge-animate` (deps: forge-core, forge-math,
forge-scene, forge-schedule).

1. **Interpolation and easing.** `class Lerp A` with instances for `F64`,
   `Vec3`, `Quat` (shortest-path `quat_slerp`) and `RenderColor`. `Easing` enum:
   linear, quad/cubic/quart in, out and in-out, sine, back, bounce, and
   `step`. Easing is a pure `F64 -> F64` on [0,1] that is exact at the
   endpoints.
2. **Tweens.** `Tween A {from, to, duration, easing, elapsed}` plus a
   `tween_system` driving a target field: translation, rotation, scale, or
   a material tint override. This covers simple game feedback such as pops,
   slides and fades.
3. **Keyframe clips.** `Track A` holds keys `(time, value, easing)` sorted
   by time, sampled by binary search with `track_sample : F64 -> A`. A `Clip`
   is a set of channels (translation/rotation/scale tracks), each bound to
   an entity: a child is addressed by a `Name` component (new, in
   forge-scene) and resolved once at bind time. Clips live in `Assets` next
   to meshes.
4. **`Animator` component.** It holds the clip handle, time, speed, loop
   mode (once, loop, ping-pong) and playing flag, plus an optional
   crossfade to a second clip with a weight. `animate_system` (update
   stage) advances by `time_delta` and writes `NodeTransform`s. `app_frame`
   already propagates after systems, so the pose is drawn the same frame.
   Clip markers (named times) emit events to `"forge.anim_events"`.
5. **Not in this phase:** skeletal skinning (bone weights in `MeshData`, a
   joint-palette uniform in forge-webgl's vertex shader, glTF import). It
   is 11b, after the CPU side is proven.
6. **Tests.** Easing endpoints and monotonicity. Track sampling at, between
   and outside keys. Loop wrap and ping-pong reflection. Slerp
   shortest-path. The system's output is deterministic for a given dt
   sequence, and crossfade weights sum to 1.
7. **Demo and smoke.** The gold cube bobs on a looping clip, and picking
   an entity plays a short "pop" tween. The smoke asserts that the cube's
   model matrix follows the clip at known timestamps.

**As built (2026-11-20).** `motes/forge-animate`: `ease` (17 curves, exact
at 0 and 1), `pose` (`Property`: translation, rotation, scale, all as
`Vec4`), `track`, `animator` (clips, `Name`-bound channels, once, repeat
and ping-pong, crossfade, markers into `"forge.anim_events"`) and `tween`
(hold, remove or despawn at the end), plus `Name`/`find_named` in
forge-scene. There are 19 tests. Where it differs from the plan above:
- **No `class Lerp A`, no generic `Track A`.** A generic type can't be
  `Copy`, and class dispatch happens at run time (see vec.mo). Every
  animated value is a `Vec4` with a `Property` tag, and rotations blend
  by shortest-arc nlerp.
- **Sampling is one linear pass**, not a binary search. `List` is affine
  and tracks are short. A binary search needs an indexed persistent
  vector.
- **Clips live in the `Animator`**, not in `Assets`. They're persistent
  lists, so sharing them costs nothing.
- **The type is `Property`, not `Prop`.** A user type named `Prop` is
  shadowed by a built-in, so its `Copy` instance is ignored (gap G15).
- **Tint tweens wait** for per-entity tint overrides in forge-render.
- **Demo:** the gold cube bobs on a ping-pong clip. The pop on pick waits
  for the web pick to reach the world (today it only sets `data-picked`),
  and the smoke doesn't yet sample the cube's matrix.

### Phase 12: forge-physics — generic rigid-body physics (P11) — planned

A new native mote, `motes/forge-physics` (deps: forge-collide plus the
above). "Generic" means it isn't tied to one game or shape set: shapes come
from forge-collide's support functions, and every interaction, contacts
included, is a `Constraint`.

1. **Bodies.** `RigidBody {kind : dynamic | kinematic | static,
   inv_mass, inv_inertia_local (diagonal), velocity, angular_velocity,
   restitution, friction, linear_damping, angular_damping, gravity_scale,
   sleeping}`. Mass and inertia are derived from the collider's shape and a
   density (`body_from_collider`). Forces and impulses are applied through
   an `"forge.physics.commands"` buffer (`apply_force`, `apply_impulse_at`),
   so gameplay systems don't touch solver state.
2. **The step** (a `physics_system` in `fixed_update_s`, which already
   runs once per `fixed_delta`):
   1. integrate forces into velocities (semi-implicit Euler, gravity,
      damping);
   2. broad and narrow phase through forge-collide;
   3. build and **persist contact manifolds** by pair key, for warm
      starting;
   4. run the **sequential-impulse solver** over all constraints for N
      velocity iterations, with friction clamped to `mu * normal impulse`
      and restitution above a velocity threshold;
   5. integrate positions and orientations (quaternion integration plus
      normalize);
   6. run split-impulse / NGS position correction for penetration;
   7. update islands and sleeping;
   8. write `NodeTransform`s.
3. **`class Constraint`** with `prepare`, `solve_velocity` and
   `solve_position`, and instances for contact, distance, ball-socket,
   hinge (with limits and motor), fixed and slider. Joints are components
   naming two entities.
4. **Render interpolation.** Each body keeps its previous pose. The host
   draws `lerp(prev, current, accumulator / fixed_delta)` so motion is
   smooth at any frame rate. `Time.accumulator` already exists.
5. **Determinism.** Everything is pure and fixed-step, so the same inputs
   give identical worlds. That is the base the deferred rollback
   networking (P12 in "What is deferred") needs. A test enforces it.
6. **Character controller.** Done in Phase 10 (`move_and_slide`). Here it
   gains pushing dynamic bodies through the command buffer.
7. **2D.** The solver is written against small vector helpers, so a 2D
   instantiation (`forge-physics2d`) is possible later. It isn't part of
   this phase.
8. **Tests.**
   - Free fall within the semi-implicit Euler error bound.
   - A box resting on a plane shows no visible drift or jitter after 600
     steps.
   - A 5-box stack stays standing.
   - Restitution bounce heights.
   - A box on an incline sticks or slides around `atan(mu)`.
   - Elastic collisions conserve momentum.
   - Distance and hinge joints hold within tolerance.
   - Sleeping bodies wake on contact.
   - Two runs are bit-identical.
9. **Demo and smoke.** Click to drop a box or ball from above the cursor.
   The bodies pile up on the floor and the hierarchy pushes them. The
   smoke asserts that a dropped box comes to rest on the floor (y within
   tolerance) after N frames.

Risks: solver cost in wasm with persistent maps (warm-start lookups by
pair key). Benchmark early: target 100 dynamic bodies at 60 Hz. There may
also be F64 cost without fast `sqrt`/trig. Toolchain gaps apply (G1:
keep the physics state out of monad stacks and pass worlds explicitly).

## What is deferred

- **Physics (P11)**: now planned as Phases 10 (collision) and 12 (physics).
- **V8 follow-ups**: frame-frustum culling and the one-collision-scene-per-frame
  cache (the game still gathers two/three scenes), the companion's follow AI
  on planetoids (it is still `+y`-based), the autopilot on Lunar/Orbit, vertical
  intent in the co-op wire protocol, dynamic-player shoving, and CCD for fast
  props.
- **Skeletal animation (11b)**: skinning, bone weights, glTF skins and
  animations; after Phase 11. (Static glTF import/export is done:
  `motes/forge-gltf`.)
- **Audio (P10)**: native audio backend — deferred.
- **Networking (P12)**: UDP transport + rollback — deferred.
- **UI (P9)**: retained-mode tree + flexbox — deferred (depends on rendering).
- **Input/Window (P6)**: native OS bindings — deferred; the `Renderer`
  interface already carries `resize`, and the web path has canvas resize
  (`webgl_resize`), click picking and keyboard/pointer/wheel input
  (`forge_app::input` + `forge_app::web`). Gamepad, touch gestures and
  pointer lock are not done.
- **Fiber-executed batches / per-reader event cursors**: still metadata
  (`stage_batches`) and a single queue; both need a consumer first.
- **`DefaultPlugins`**: nothing to register yet.
- **Editor (P13)**: depends on UI — deferred.
- **GPU/MLIR backends**: interface is Phase 8; they land when monad's
  MLIR/GPU support exists, as further executors of a `FramePlan`.

## Gaps in monad and its motes

Recorded in full, with repros and the workarounds above, in
`plans-monad/implementations/2026-11-17-forge-webgl-consumer-gaps.md`
(the earlier log is `2026-09-26-external-mote-gaps-for-forge.md`).

| # | Gap | Forge workaround |
|---|---|---|
| G1 | `Monad.pure` through `StateT S (ResultT E M)` is miscompiled | `FallibleWorld` is a hand-written monad |
| G2 | member-scoped commands miss a workspace git dep's lock | ✅ FIXED upstream in monad `856591f7` (already in pin `1694892b`): `Mote.read_lock_for`/`Build.read_lock_for` read the workspace root's lock first. Forge dropped the lock-copy workaround at `7a9bd5e2`; there is one `mote.lock` at the root |
| G3 | a typed `let x : T <- ...` is still affine as a type variable | reuse moved into helpers with typed parameters |
| G4 | an unresolved `use` is only a warning (`check` says 0 errors) | the stale `use lib::schedule` is fixed |
| G5 | `web_wasm`'s GL enums have no `Copy` (the `Node` half is fixed: web_wasm declares `Copy Node` since monad `b0fe09df`) | enums rebuilt per use |
| G6 | the web loader contract is oak-named and single-app (`Keep`) | forge exports `oak_mount`/`oak_dispatch_event`/a no-op `oak_tick` |
| G7 | web host JS and stubs are not shipped to consumers; the loader generator and the wasm build need undocumented env | `monad script web-smoke` reads them from a monad checkout at the pin; `devenv.nix` sets `MONAD_WEB_CC` |
| G8 | no `I64` -> `F64` in `init` | ✅ FIXED: `init::math` (monad `92f56d8e`, pin `0da9c1f6`) has `I64.to_f64`, `F64.sqrt`/`sin`/`cos`/`abs`/`round`/`floor`/…; forge-math's `f64_of_i64` and friends delegate |
| G9 | `web_event`'s `WebEvent` cannot be named through `web_wasm`; trying breaks field access | one `WebEvent.current` getter per field in `forge_app::web` |
| G10 | no prefix `!` on `Bool` (misleading "expected '('") | `Bool.not` |
| G11 | no field access on a call result: `(f x).yaw` is "unknown variable 'yaw'" | bind with `let`, or a getter |
| G13 | ✅ FIXED in monad `20b23090` (pinned at `b0fe09df`): the web target had no GC (a bump allocator; the demo grew 0.83 MB/frame, Mo Venture 11 MB/frame, ~6 s to 4 GB). `runtime/src/gc_wasm.c` now collects at export boundaries. Smoke peaks: demo 43.2 MiB over 6000 frames, Mo Venture 50.6 MiB over ~1140 | the smokes assert a heap ceiling. Needs `nightly-2026-11-19-b0fe09df` or later: an older binary links its own old runtime and fails with "undefined symbol: monad_export_enter" |
| G12 | a `pub use` re-export of another mote's item is not visible to consumers: `use forge_app {Vec3}` is "`Vec3` is not imported, declared in `forge_math::vec`" | a game also depends on the engine motes it names |
| G14 | ✅ FIXED in monad `0ddf5d9c` (pinned at `4916d8fa`, `nightly-2026-11-21-4916d8fa`): `web_wasm` had no render targets (no framebuffers, depth textures, `colorMask` or `polygonOffset`), so no shadow maps | (none needed) forge-webgl renders the shadow map. An older nightly fails to link with "undefined symbol: web_gl_tex_image_depth" |
| G15 | a user type named `Prop` is shadowed by a built-in: `Prop.pa` is an "unknown variable", and its `Copy` instance is ignored ("`p` : Prop is used 2 times but is affine"), while the same type named `Prup` works | forge-animate's type is `Property` |
| G16 | a PRIVATE `def` in one mote clashes with a `pub def` of the same name imported from another: with `a::controller` holding a private `clip` and `b::animator` a public one, a third mote's `use b {clip}` then `clip x` fails with "`clip` is referenced from c::look but declared in b::animator, a::controller -- add an explicit `use <module> {clip}`", even though the `use` is explicit. Verified on `nightly-2026-11-21-4916d8fa`; renaming the private def fixes it. The same family as the private-struct clash (`Run`) met in Phase 11 | forge-collide's helper is `clip_along`; forge-animate's internal struct is `AnimRun` |
| G17 | a user type named like a prelude type loses its constructor qualifier: with `pub type Signal (A : Type) { mk (x : A) }`, `match s { Signal.mk x => x }` fails with "ambiguous constructor `mk`: could resolve to either `std.derive::CopyNames` or `sys.sys::Stat`" (`sys::Signal` exists). Regressed between `b0fe09df` and `4916d8fa`; verified on `nightly-2026-11-21-4916d8fa`; renaming the type to `Sig` fixes the repro | forge-reactive's constructor is `Signal.signal_mk` |
| G18 | `#[derive Copy]` on a large struct (~16+ fields) explodes test-driver IR codegen: `test: elaborate`/`check` are fast, then `test: ir` never appears (27 fields: >120 s). `#[derive Clone]` alone is fine; an explicit identity `Copy` is 3 s. Verified on `nightly-2026-11-22-aaf39e36` | explicit identity `Copy` instances (`Pair.pair x x`) for Mo Venture's large structs; `game_tests` 41/41 and the playthroughs 9/9 |
| G19 | two loaded modules declare the same bare type name (`forge_core::commands::Command` and `oak::app::Command`), so the wasm build's whole-program scope resolves neither: `monad check` passes, but the build reports `forge_app.web::on_frame`/`update` "cannot resolve `{ .. }`" and `oak_wasm` "ambiguous constructor `none`". Reproduced with `monad script web-build mo-venture` on `nightly-2026-11-22-aaf39e36` | forge-core's type is `WorldCommand`; the build and all four `web-smoke` modes pass |
| G20 | a `do` block whose result type is a non-`Unit` `IO` cannot contain a `let x : T := v in` statement: `def f (n : String) : IO Role := do { let x : String := n in IO.pure (Role.idle x) }` fails to parse with "expected '('" at the `do {`. It parses with `let x <- IO.pure n;` instead, and a `let ... in` outside a `do` block is fine. Verified on `nightly-2026-11-22-aaf39e36`. The error names the `do` brace, not the offending `let`, so the message points at the wrong line | forge-online's `relay.mo` binds every `let` in a `do` with `<-` (or hoists it into its own helper) |
| G21 | `#[derive]` with no argument list is not rejected as a bad attribute: it silently produces no instance, and the first *use* of the type in a `do` block then reports "expected '('" at that use. Verified on `nightly-2026-11-22-aaf39e36` | always spell the list (`#[derive Copy Clone]` plus the `use std::derive` macros), or write the identity instance by hand |
| G22 | `#[derive Copy]` fails on any struct with a *generic* field: `cannot derive Copy for a generic type`. `#[derive Copy Clone]` on a struct holding a `String` is fine, so the failure is about the derive's own codegen, not the field | forge-online's `relay.mo` writes `pub instance Copy Id` by hand |
| G23 | a `struct` whose name shadows a prelude/`init` type (`pub struct Id { raw : String }`) type-checks, then fails to ELABORATE at the first field access on a `<-`-bound value: `let id <- ConnId.next r; relay_register r (id.raw) conn` reports "cannot resolve `{ .. }`: the matched value's type isn't known here". `monad check` passes; only `monad test` (or a build) reaches elaboration. Same family as G17, one layer down: there the *constructor* became ambiguous, here the *field* loses its type. Verified on `nightly-2026-11-22-aaf39e36` | renamed to `ConnId` and read it through a getter (`ConnId.raw_of`), with the value passed as a typed parameter |
| G24 | the `json` mote's reader silently truncates decimals: `Json.parse "[1.5, 2.25]"` then `Json.to_string` gives `[1,2]`, with no error (its `number_from_parts` builds an `int`; the `float` variant is never produced). Verified on the `aaf39e36` pin with a throwaway test in `motes/forge-online` | `forge-gltf` reads JSON itself (`lib::jv`): number lexemes go through std's `Parse.f64`; forge-online keeps its integer-only wire |
| G25 | a name clash between a NEW type and an existing one in another mote (`forge_gltf.jv::Step` vs `forge_schedule.system::Step`) passes `monad check` and native tests, then breaks the wasm build's whole-program elaboration in an UNRELATED module: `forge_schedule.schedule::time_advance: cannot resolve { .. }`. Same family as G19; the error names neither clashing declaration. Verified with `monad script web-build mo-venture` on the `aaf39e36` pin | renamed to `JvStep` (and `forge-render`'s `Span` to `LightSpan`, which clashes with `fmt`'s) |
| G26 | the wasm build accepts affine misuse the native check rejects: `web.mo` with a match-bound `r` used twice, a `msg : WebMsg` captured by two handlers, etc. built to a working `app.wasm`, while `monad test motes/forge-app` (which type-checks `web.mo`) reported "used 2 times but is affine". Verified on the `aaf39e36` pin | run the forge-app native tests after editing `web.mo`, not only the web build |
| G27 | `web_wasm` had no audio API (no Web Audio, no `<audio>` control) | **closed at `282912f5`**: `web_event` (`SoundFx`, `MediaCmd`, `Wave`), `web_wasm` (`Audio`, `MediaElement`), oak (`Command.sound`/`media`) and the `oak_wasm` runtime. Mo Venture still plays rendered asset files through `web/audio.js` (preload, overlapping effects, looping tracks and the goal duck are page-side); the engine vocabulary is available to other apps |
| G28 | a `pub type` whose constructor shares its name (`pub type RtcPeer { rtc_peer }`) resolves when its own mote is checked alone, but in a whole-WORKSPACE run (`monad test -w`) `web_wasm`'s `rtc.mo` reports "cannot find `RtcPeer` in `web_wasm::types`" for a type that IS declared there (line 59). `monad check scripts`/`monad test motes/forge-app` pass; only the workspace-wide build trips it. Pre-existing at the `757167d` pin: reproduced with the whole migration stashed. Same whole-program family as G19/G25 | still present at `60f2c6c3`: `monad test motes/forge-app` and `monad script web-smoke demo` pass, `monad test -w` still trips it. Not caused by this repo; a compiler fix (or a pin that carries one) is the remedy. Note it here so a future `test -w` failure is not mistaken for a regression, and prefer `monad test <mote>` (plus `monad test scripts`) while the pin has it |
| G29 | mixing Forge and Canopy in one native binary exposes whole-program bare-name collisions that per-mote `check` does not: `Color` (`forge_render::command` vs `canopy_paint::color`), `Transform` (`forge_scene::scene` vs `canopy_text::glyf`), `close` (`forge_render::light` vs `sdl3::window`), and bare `dispatch`/`run`/`Outcome` resolving to `canopy_desktop`'s same-named defs. `monad check motes/forge-studio-native` passes; `monad build` fails at `compile_loaded_modules_to_ir` with "`Color` is referenced from canopy… but declared in forge_render::command, canopy_paint::color". An explicit `use canopy_paint {Color}` in the referencing module does not disambiguate. Verified on `nightly-2026-11-29-60f2c6c3` with the desktop Studio | Forge types are namespaced: `Color` → `RenderColor`, `Transform` → `NodeTransform`, the private `light.close` → `close_enough`, and the private `Walk` (vs `canopy::render`'s, new at `1694892b`) → `SceneWalk`; the shell calls `dispatch_metrics` (the bare `dispatch` is private at `1694892b`) and names its entry `run_studio`/`StudioOutcome`. Same family as G19/G25 |
| G30 | a script module named `native` (`scripts/src/native.mo`) is not loadable: `forge_scripts::native` reports "no file provides it", and the real load error is "Failed to loadnative", even though the file exists and has no parse error. Renaming the file/module to `native_app.mo` fixes it. Verified on `60f2c6c3` | the native-smoke implementation is `scripts/src/native_app.mo` |
| G31 | `Clone.clone (Shared.of xs)` has no instance for `Shared (List Drawn)`: "no instance found for `init.clone::Clone.clone`" — the documented repeated-read pattern does not cover this list. `monad check` accepts it; the native build fails at elaboration. Verified on `60f2c6c3` | the smoke probe finds all three keys in one walk (`find_three`) instead of cloning the display list |
| G32 | the `.glb` reader's first implementation used `parsec::binary`; depending on `parsec` from the native Studio passes `monad check` but fails `monad build` at `compile_loaded_modules_to_ir`: `parsec.input::Bytes.of_buf` reports "unknown type 'Bytes'", `parsec.input::bytes_remaining`/`Bytes.text` "cannot resolve `{ .. }`: the matched value's type isn't known here", and `canopy_text.bytes::Bytes.of_array`/`Bytes.at` fail the same way. Two loaded motes declare a bare `Bytes` struct, so the whole-program scope resolves neither. Same family as G29 (Forge + Canopy bare-name collisions); verified on `nightly-2026-11-29-60f2c6c3` | `glb.mo` scans the caller's `Buf` by offset (a GLB is length-prefixed, so no parser combinator is needed); the parsec workspace dependency is gone and the native Studio builds and passes its smoke gate |
| G33 | `Clone.clone (Shared.get s)` never returns on an ordinary list: cloning a 912-byte `List U8` that way was still spinning at ~94% CPU after hours (a 240 s timeout in a test driver), while `Clone.clone s` — the documented `Shared A` argument — finishes in microseconds. `Shared.get` yields a view and `Clone.clone` takes `Shared A`, so the checker accepts the call, but the coercion clones a view of the shared cell. Verified on `60f2c6c3` | pass the `Shared` value itself: `Clone.clone sb`, never `Clone.clone (Shared.get sb)` (see AGENTS.md) |
| G34 | `canopy_raster::raster.mask_row` returned its consed coverage row without reversing it, so every glyph mask was drawn horizontally mirrored inside its box. The symmetric fixture glyphs ('H','i','l') could not see it; `monad check` and the old pixel gate passed because they asserted only "some ink" | **fixed upstream in `9f5ab137` (pin `1694892b`)**: `mask_row` now returns `List.reverse acc`, and the native Studio paints through `paint_font_images`; the Forge-side `studio_text` module is deleted and `text_tests` pins the upright mask |
| G35 | the native shell allocated its canvas at `logical × pixel_density` (`canopy_desktop::pixels_of`) while `sdl3::Window.create` makes a logical-size texture, so on a density>1 display only the canvas's top-left logical region reaches the texture and the density pixels are wasted. A crisp HiDPI frame needs `SDL_WINDOW_HIGH_PIXEL_DENSITY` plus a texture at pixel size, neither exposed by the `sdl3` mote | the shell renders at the logical size (1:1 with the texture); the screen is soft but correctly sized on HiDPI |
| G36 | `sdl3::Window.create` hardcodes `window_resizable` and creates the texture at the creation size; there is no `Window.set_size`/texture-resize extern and `Window.width/height` return the stored creation values, so a shell cannot resize in place | Forge matches `Event.resized` and, once the event queue goes quiet, closes and recreates the window + canvas at the new logical size |
| G37 | a `#[kernel]` cannot express the viewport's pixel path: a `Buf`'s shape comes only from call-site integer literals (`plan.mo`'s `first_site_dims`), so a runtime-sized canvas cannot be a memref; and `scalar.mo` emits no `U8`↔`I64` casts, so byte pixels cannot enter arithmetic. `74d9b3cf`'s vertex-transform kernel (`motes/forge-soft/src/kernel.mo`) works around the first limit with fixed 64-vertex blocks and a runtime `base` scalar before the buffers; the pixel path stays ordinary Monad | the viewport's triangle fill is CPU by design; a kernel rasterizer waits on `U8` casts and dynamic shapes |
| G38 | `canopy`'s `Element.text_input` renderer hardcoded its text to 14 px and pure black (`canopy/src/render.mo`), ignoring the `text_input_sized` `px` argument and the theme, so the Path field's text was nearly invisible on the dark theme | **fixed upstream in `9f5ab137` (pin `1694892b`)**: `Element.text_input` now carries `px` and `ink`, and the `canopy_widgets` builders pass `Theme.text t` |
| G41 | a native Mo Venture host that links the game with Canopy cannot elaborate: at pin `2343fd34` the `json` mote's single-pass parser is parsec-free (`aac644e1`), so this collision no longer applies; the `F64.bits_of_string` branch that breaks *web* builds is still present (`25af2c63`, G40), which affects wasm only; `forge_online` -> `json` puts `parsec::Bytes` in the game's closure, and `canopy_text::bytes::Bytes` is loaded both by `canopy_desktop` and by `canopy_raster::raster` (whose manifest lists `canopy_text` only under `[dev-dependencies]`). The whole-program build then elaborates neither `Bytes` ("unknown type 'Bytes'"). `motes/forge-studio-native` also pulls `clap` -> `parsec`, and mote dependencies are shared by every bin, so a second bin there inherits it. The Forge/Canopy bare-name collisions found on the way are fixed at their declarations: `Frame`→`AppFrame`, `Clip`→`AnimClip`, `button_middle`→`input_button_middle`, `clip`/`channel`→`anim_clip`/`anim_channel`, `Time`→`GameTime`, and `forge_soft`'s `ClipPoly`→`SoftClipPoly` (it collided with `forge_physics`' private type); `time_advance`'s unannotated `let s := clock_advance ...` also failed the whole-program elaboration, because a field read on the binder desugars to a `{ .. }` pattern that needs its type (annotated `: Step`). | **fixed in this change**: the browser host is `motes/forge-app-web`, the browser bin `games/mo-venture-web`, and the native host `games/mo-venture-native` (its own mote, no `clap`; App -> FramePlan -> `forge_soft` -> `sdl3.upload`/`present`, so no Canopy module is linked). Verified with `monad build games/mo-venture-native --bin mo-venture-native` and an offscreen `MO_VENTURE_FRAMES=120` run. When the pin moves past `json`'s parsec parser, the host can use `canopy_raster`/`canopy_desktop` again |
| G42 | a class operator (`+`, `-`, `*`, `/`, `<`) on `F64`/`I64` allocates two objects on **every evaluation**: the emitted IR calls `__Dict_Add_F64 ()`, which does `alloc_closure` + `alloc_constructor` + `monad_set_field`, then dispatches the operand through `apply_closure2` (`prelude::HMul_A_A_A_mul` -> `monad_get_tag`/`monad_get_field`/`apply_closure2`). Nothing hoists or specializes it, so a hot loop pays it per iteration: `forge-soft`'s per-pixel triangle fill was 448 ms/frame at 960x540 with 17 dictionary constructions and 17 class dispatches in the inner function. Only `F64.sub`, `F64.beq` and `F64.gt` are `pub` in `init::number` (`add`/`mul`/`div`/`lt`/`lte` are private), so a downstream mote cannot reach the primitives without re-declaring the native. Verified on `74d9b3cf` by diffing the IR of both spellings of one edge function: operators = 14 calls, primitives = 7. | **worked around in `raster.mo`**: the hot loop now calls `F64.sub` plus locally declared `#[native f64_mul]`/`f64_add`/`f64_div`/`f64_lt` (each is a `passthrough` native in `codegen/src/natives.mo`, and `motes/wasmonad/src/memory.mo` already re-declares `buf_set_u8_own`), which took the raster from 448 to ~118 ms/frame (3.8x, mean of 20 frames) and left zero `__Dict_*` in it. The four `rgba_*` accessor calls per pixel are now hoisted to per-triangle too, but that change measured inside run-to-run noise (127-129 ms vs 118), so treat only the dictionary removal as the measured win. Upstream fix: monomorphize/specialize class methods at saturated call sites, or at least mark the numeric primitives `pub`. |

| G43 | a `Buf` returned from an `IO` def inside a STRUCT field reads as an empty buffer from the caller. `glyph_mask` (`IO MaskEntry`, `canopy_raster`) gains `mask : Buf U8` and `Buf.length (Shared.of m.mask)` is `0` in the caller, while `m.w`/`m.h` in the same struct are correct; every subsequent `Buf.get_u8` answers 0. A local `Buf.new_u8` and a struct built inline both work -- it is the return from an `IO` def that loses it. Repro at `2343fd34` and identically at `74d9b3cf`: `pub struct H { n : I64, buf : Buf U8 }`, `def mk : IO H := do { let b <- Buf.new_u8 7; IO.pure ({ n := 7, buf := b } : H) }`, then `Buf.length (Shared.of (mk ...).buf)` is 0 (expected 7), while the same struct built inline in the test body answers 7. It is a false negative, not a crash: `monad check` is clean. | **worked around in tests only**: `forge-studio-native`'s `text_tests.mo` asserts on `Canvas.pixel` instead of reading `MaskEntry.mask`. Upstream fix: keep a `Buf` field's payload across an `IO` return. || G40 | **STILL OPEN at the pinned `2343fd34`.** The `json` mote's fractional-literal branch (`motes/json/src/json/parser.mo`, upstream `25af2c63` "parse a fractional literal to its VALUE") is `Json.Number.float (F64.of_bits (F64.bits_of_string ...))`, and `F64.bits_of_string`'s `f64_of_string` native is in `web_only_natives` (`codegen/src/natives.mo`). Because `forge_app_web` -> `forge_online` -> `json` and `jsonwebtoken` reach `Json.parse`, every wasm build in this workspace fails at `compile_loaded_modules_to_ir`: "native `f64_of_string` (needed by def `init.number::F64.bits_of_string`) is not available on target `wasm32-unknown-unknown` (web)". Reproduced at `2343fd34` with **both** `monad script web-build demo` and `monad script web-build mo-venture`. It was NOT broken at `74d9b3cf` because `25af2c63` (2026-12-08) had not landed there, so the float truncated at parse time instead. Native builds, `monad check -w`, `monad test -w` and `native-smoke` are all unaffected. | **not worked around** (deliberate: no vendored/parked `json` copy). The pin moved to `2343fd34` on 2026-12-14 for the other fixes it carries; web builds are accepted-broken until upstream fixes this. Either route the branch through `std::parse`'s portable `Parse.f64` (which is portable by construction and avoids the native) or give the web target a portable `strtod`. Verify with `monad script web-build demo`. Do not revert the pin to dodge it -- `74d9b3cf` predates `25af2c63`. |
| G39 | an F64 does not always survive `forge-gltf`'s JSON text: writing the y of a level position computed by `v3_normalize` (`surf_of` for `dir = (0, 0.5, 0.866)`, `R = 4.5`) yields `2.2500495016335598`; parsing that text and writing again yields `2.25004950163356` (1 ulp), so an export -> import -> export trip is not text-equal. Reported by `gltf_level_tests::test_every_level_round_trips` on the `282912f5` pin; the same happens to an Orbit prop at `1.6667516985111475` -> `...477` | `level_gltf` rounds every vector it writes to 1e-6 (`num6`: node transforms in `put`, extras in `v3j`, the route) so the shipped `.gltf` files are byte-stable across a trip and the round-trip test passes |

The `4916d8fa` pin also carries monad's fixes for G2, G3, G4, G8, G9 and G12 (commits `856591f7`, `95b4e846`, `f1a257b6`, `6a571381`, `3592122b`, `3295e316`). Forge dropped the G2 lock-copy workaround at `7a9bd5e2`; the other adaptations remain. G4 now makes an unresolved `use` an error.

The `0da9c1f6` pin (2026-11-25) carries `init::math`: `F64.sqrt`, `F64.sin`/`cos`/`atan2`, `F64.abs`/`min`/`max`/`clamp`, the rounding family, `F64.exp`/`ln`/`pow`, and `I64.to_f64`. It is pure Monad over the arithmetic natives, so it works natively and on wasm. Forge's `motes/forge-math/src/num.mo` is now a set of one-line aliases onto it (two keep a guard: `f64_sqrt` of a negative is 0, `f64_round` is ties-to-even).

The `282912f5` pin (2026-11-27) carries Web Audio and media control (G27): the pure `SoundFx`/`MediaCmd` vocabulary in `web_event`, the imperative `Audio`/`MediaElement` surface in `web_wasm`, `Command.sound`/`Command.media` in oak, and the `oak_wasm` runtime that plays them. Mo Venture plays rendered asset files through `web/audio.js` (`AUDIO.md`); the vocabulary is available to other apps. The pin also adds the `log` mote (used by the broker). `nightly-2026-11-27-282912f5` matches it, so the `MONAD_HOME` workaround above is no longer needed for this pin. The stricter whole-program qualifier in this nightly required explicit `forge_app::input` imports and unique recursive helper names in mo-venture; see the pin commit.

The `74d9b3cf` pin (2026-12-04) adds GPU kernel execution (`--gpu-chip` /
`MONAD_GPU_CHIP`, `runtime/src/cuda_shim.c`, the launch wrapper), the Phase 6
linalg front door (a `Tensor.matmul_kernel` body lowers to a tiled
`linalg.matmul`, with the provisional `motes/tensor` surface), and ungates the
pure `_own` `Buf`/`ByteBuf` surface. It keeps the `7a9bd5e2` `init` move, the
generated web JS, and `iota_buf_pair`. `nightly-2026-12-04-74d9b3cf` matches
public `main`. Forge's first `#[kernel]` (`soft_transform_block`, the native
Studio's per-draw vertex transform) lands with this pin; `scalar.mo` is
unchanged, so G37's pixel-path limits stand. The devshell adds
`pkgs.llvmPackages_21.mlir`, so `monad kernels` and kernel lowering run in a
normal `monad build`.

Adaptation note: per-mote tests pass at `74d9b3cf` (forge-app 118/118,
forge-soft 13/13, studio-core 16/16, studio-native 33/33, gltf 30/30,
scripts 122/122, online green), but a local `monad test -w` reached 82/172 in
30 minutes and stopped (the known multi-file emit/elaboration stall). One unit
in that run reported `web_wasm::types` missing `RtcPeer`; it does not reproduce
per-mote or in a direct import probe, so it belongs to the same whole-program
elaboration issue family. CI keeps the requested `monad test -w` with its
timeout; per-mote runs are the local gate.

The `7a9bd5e2` pin (2026-12-02) moves `Buf`/`ByteBuf` into `init/` (reads
return `Pair value handle` at the C layer; the `Shared`/`IO` wrappers are
unchanged) and gates `init/buf` + `std/buf` together, so `devenv.nix` now
sets `MONAD_FEATURES=init/buf,std/buf`. The web profile's three JS files
(`web.js`, `web_runtime.js`, `float_format.js`) are no longer checked in;
the build renders them from the checkout's `scripts/gen-web-js.sh <outdir>`.
The range also carries the GPU/MLIR work (NVVM pipeline, GPU container and
module, 1-D grid mapping, `--gpu-dir`, PTX goldens) and, for kernels,
`iota_buf_pair` so a `Buf.get_*` (a surface `Pair`) lowers. `#[fits]` is
retired for `Lt`/proof search; `std::list`/`sys::text` sort with merge sort.
`nightly-2026-12-02-7a9bd5e2` matches public `main`; the atproto motes stay
held at `fa2ce58a` by `rev`. `monad update` must run with
`GIT_LFS_SKIP_SMUDGE=1` (see the `1694892b` paragraph). Forge now uses one
root `mote.lock` (G2 fixed) and the glyph blit remains deferred (G37).

The `1694892b` pin (2026-12-01) is the canopy render overhaul: `DisplayList`
chrome/caret/clip, absolute primitives with scroll extents, logical layout with
device-pixel scaling in both shells, theme-aware widget builders, SDL text
input, the corrected raster mask/arc/kern, and deterministic PPM snapshots. It
also lands the MLIR kernel verification tooling (per-kernel probe modules,
`monad kernels --probe-dir`, `mlir-runner -e`, the kill-gate and
`MONAD_KERNEL=off`) without extending the kernel subset (G37), plus the
ByteBuf/Buf U8 unification, the F32/F64 buffer boundary fix, and
statically-bounded `Slice`. `nightly-2026-12-01-1694892b` matches the public
GitHub `main`. The native Studio now paints text through canopy's own path and
G34/G38 are closed; the atproto motes stay held at `fa2ce58a` by `rev`. Note:
monad's repo-root `fixtures/canopy/*.ppm` are Git LFS files and the git-mote
mirror has no LFS remote, so `monad update` must run with
`GIT_LFS_SKIP_SMUDGE=1` (those files are outside every mote's checksum).

The `85b011a7` pin (2026-11-30) lands the MLIR kernel write path: `scalar.mo` lowers `memref.load/store` and the counted `scf.for` walk, `loop.mo` recognises the one permitted loop, an artifact cache keys a kernel on its MLIR text/pipeline/triple/tool versions, and `motes/kernel_example` runs saxpy and matmul through `mlir-opt` with the `__ref` bodies as the differential oracle. `nightly-2026-11-30-85b011a7` matches the public GitHub `main`. Canopy and `sdl3` are byte-identical to the previous pin. Forge's first kernel is deferred: the subset's every-`I64`-is-a-dimension rule and its missing `U8` casts block a glyph blit (G37). The atproto motes are held at `fa2ce58a` by `rev` so `monad update` moves only the monad pins. The native Studio's font and resize fixes are described in `motes/forge-studio-native/PLAN.md`.

The `60f2c6c3` pin (2026-11-29) carries Canopy, the `sdl3` binding and the MLIR `#[kernel]` work. Canopy and `sdl3` are workspace git motes (`mote.toml`), not part of the unpacked nightly (which ships `init`/`std`/`llvm`/`runtime`). `nightly-2026-11-29-60f2c6c3` matches the pin. The desktop Studio's native build exposed G29–G31; the MLIR memref write path was still the Phase 2 item at this pin, so the viewport cut used no kernel yet (`motes/forge-studio-native/PLAN.md`).

## TDD approach

Each phase: write failing `#[test]` defs first, implement until `monad test`
passes. Run from the forge root:

```bash
monad test -w                            # all motes
monad check -w                           # typecheck the whole workspace
monad test motes/forge-core/src/tests/   # a single directory
monad check motes/forge-math/            # a single mote
```

The web side has no native tests (a native binary cannot link WebGL
externs); it is gated by a wasm build plus the stub-GL smoke:

```bash
devenv shell -- monad script web-smoke      # needs a monad checkout (MONAD_SRC, default ../monad)
devenv shell -- monad script web-serve      # same build, served at http://localhost:8080
```

**Keep the monad pin current.** `mote.toml` tracks `branch = "main"` of
`https://github.com/monad-lang/monad.git` for `web_wasm`; `mote.lock`
holds the exact commit. `monad update` moves it to upstream's head; then
check that commit out in `../monad` and re-run the gates above. Checked
2026-11-17: upstream main is `77ed9468` (the newer commits in the private
fork are typechecker/proofs only).

The dev shell sets `MONAD_WEB_CC` to `clang-unwrapped`: nix's wrapped clang
injects hardening and glibc linker flags the wasm target rejects. A
member-scoped build reads the workspace-root `mote.lock` (G2 is fixed
upstream), so the scripts build a member directly and there is only one lock.

Because instance resolution is a run-time step, **`monad test` is the real
gate** — a missing `Monad`/`MonadState` instance type-checks and only fails
when executed. Keep every transformer-stack path exercised by a test.

## Tasks

- [x] Phase 0: toolchain re-baseline (gaps fixed, affine rule recorded, old bug confirmed gone)
- [x] Phase 1: forge-core affine-safe ECS (`Entity`/`ComponentId`/`Column`/`Archetype`/`World`, `spawn`/`despawn`/`insert`/`remove`/`set`, change ticks; 13 in-`ecs` tests + 5 test files, all green)
- [x] Phase 2: forge-core `WorldM` transformer stack (`StateT World M`, `Monad`/`MonadState`, `PureWorld` alias; exercised by `world_m_tests.mo`)
- [x] Phase 3: forge-math (`num` F64 layer, `Vec2/3/4`, `Quat`, `Mat3/4`, `Ray`/`Plane`/`AABB`/`Sphere`; 52 unit + 11 integration tests)
- [x] Phase 4: forge-schedule (`ScheduleState`/`System`/`Schedule`, conflict batching as metadata, fixed timestep + `Time`); systems are the PURE `WorldM Id` (37 tests)
- [x] Phase 5: forge-scene (`NodeTransform`/`Parent`/`GlobalTransform`, typed `Any` accessors, top-down propagation; 13 tests). Fixed a forge-core swap-remove bug this phase surfaced.
- [x] Phase 6: forge-reactive (`Signal`/`Derived` over `Ref`, `EventStream` with a per-frame budget; 31 tests). All IO; both types travel as `Shared`.
- [x] Phase 7: forge-app (`App` builder, `Plugin`, `app_step`/`app_run` IO loop, demo; 15 tests).
- [x] Phase 8: forge-render (`RenderCommand` enum, `extract`, `Renderer` enum + soft/headless backends; 29 tests). The core knows no backend.
- [x] Phase 9a: WebGL backend (`app_frame`/`app_frame_dt`, `MeshData`/`Assets`/`frame_plan`, wasm-only `forge-webgl`, `forge_app::web` driver, picking, parity + stub-GL smoke); browser check outstanding
- [x] Deviations closed: `AppWorld`/`FallibleWorld`, fixed timestep in the loop, linear transform propagation, memoized `Memo`
- [x] Orbit camera: `forge_app::orbit` (`Orbit`, `app_add_orbit_camera`, `CameraRig` resource), `app_frame_viewed`; camera-relative demo movement
- [x] Phase 10: forge-collide (shapes, SAT + GJK/EPA narrow phase, sort-and-sweep broad phase, raycast/overlap/shape-cast, contact events, `move_and_slide`; 46 tests). 200-collider budget not met yet.
- [x] Mo Venture v1 (`games/mo-venture`): Skyway level, Mo's controller, rules + HUD, autopilot, follow camera; lit meshes, `mesh_sphere`, HUD channel, collider picking; bot playthrough tests + wasm smoke
- [x] Phase 11: forge-animate (easing, `Vec4` tracks, clips with `Name`-bound channels, `Animator` with loop modes, crossfade and markers, tweens; 19 tests)
- [x] Light: forge-render `Light` resource (`set_light` command, `plan_light`, per-fragment lighting in forge-webgl, `material_unlit`), shadow box (`light_view_projection`, texel-snapped) and `plan_casters`; forge-webgl shadow map (lazy depth texture + framebuffer + depth program, depth pass with polygon offset, 3x3 PCF on unit 1, falls back to lit-only)
- [x] Mo Venture v2: mid-air jump, reliable taps, gem fix, movers, juice, sun and shadows, campaign of four levels, on-screen touch controls
- [x] Mo Venture v3: Xiaozhu and Xiaomao as companions (swap control), climb, spin and slam abilities, crates/switches/gates, Vine Wall and Brick Yard, the page as an Oak program
- [x] Mo Venture v4: two players over a WebSocket — the wire, the broker relay, the game seam and the page; `monad script web-smoke coop` drives host and guest through a scripted broker
- [x] Phase 12: forge-physics (rigid bodies, sequential-impulse solver over a generic `Constraint` class, joints, sleeping, render interpolation, deterministic step, character controller); V8 adds a per-body gravity provider and early-out
- [x] Mo Venture v8: `forge-gravity` and `move_and_slide_up`; Mo walks planetoids and rides a cannon; Lunar and Orbit levels; patrol/chase enemies; dynamic physics props; generated tiled surface textures; eight-level glTF campaign
- [x] Mo Venture v9: ten levels as Binary glTF (`.glb`) loaded by the page and by `src/content.mo`; bigger planetoids with surface/bridge platforms, Twin Moons and Ring Run; anchored follow camera with no snap; robot enemies removed as a tree; checkpoint replay; textured glTF materials
- [x] Forge Studio M0/M1 (`motes/forge-studio-core`, `motes/forge-studio`): a generic glTF scene importer, a hierarchy/inspector/viewport web viewer with orbit/pan/zoom and picking, and a host-owned Loom-style plugin registry with a Scene info plugin. The native M0/M1 chrome (Canopy/SDL3: tree, inspector, plugins, status bar) is `motes/forge-studio-native`; editing/save, native texturing and shadows are later milestones (`motes/forge-studio/PLAN.md`); the native 3D viewport (forge-soft CPU executor, orbit/pan/zoom, click-pick) is now live in `motes/forge-studio-native`.
- [x] Web input: `forge_app::input` (`Input` resource, `app_frame_input`) + keyboard/pointer/wheel listeners in `forge_app::web`; demo WASD movement; browser run setup (`monad script web-serve`, `web/`, README.md)
