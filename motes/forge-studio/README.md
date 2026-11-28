# Forge Studio

A web-first glTF viewer/editor for Forge. See `PLAN.md` for the architecture
and milestones.

## Run

```sh
devenv shell -- monad script web-serve studio   # http://localhost:8080
devenv shell -- monad script web-smoke studio   # Node stub-DOM/GL smoke
```

Build alone: `monad script web-build studio` → `target/web/studio/`.

## Controls

- **Drag right button** (or touch-look): orbit.
- **Drag middle button**: pan.
- **Wheel**: zoom. **Q/E** yaw, **R/F** pitch.
- **Left click**: select the node under the cursor.
- **Tree row**: select; the inspector shows the node's glTF index, entity,
  parent, TRS, mesh/material and extras.
- **URL + Load**: fetch and open a glTF from the same origin.
- **Sample**: reopen the built-in two-cube scene.
- **Plugins**: enable/disable the linked plugins (M1 ships `studio.scene-info`).

## Limitations

The reader supports embedded-buffer glTF only (no textures, skins,
animations, morph targets or external `.bin`); unsupported parts are listed
in the Scene info panel. Local file opening needs a `web_wasm` read-file
extern and is not wired yet. The native heavy version (`PLAN.md`, M3) is not
implemented; Canopy is still a plan.
