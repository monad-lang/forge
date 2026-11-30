# Forge Studio

A web-first glTF viewer/editor for Forge. See `PLAN.md` for the architecture
and milestones.

## Run

```sh
devenv shell -- monad script web-serve studio   # http://localhost:8080
devenv shell -- monad script web-smoke studio   # Node stub-DOM/GL smoke
```

Build alone: `monad script web-build studio` → `target/web/studio/`.

## Desktop (native)

The same core in a Canopy/SDL3 window. The M0/M1 chrome (tree, inspector,
plugins, status bar) is live; the 3D viewport is the next cut.

```sh
monad script native-smoke                       # build + offscreen pixel gate
LD_LIBRARY_PATH=$(pkg-config --variable=libdir sdl3) \
    ./target/native/forge-studio [scene.gltf|.glb] # real window
```

`--quit-after <ms>` closes the window on its own; `--smoke` is the CI probe.
See `../forge-studio-native/PLAN.md` for the viewport/MLIR seam.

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
  (The desktop view has the tree/inspector/plugins/status bar; its viewport
  controls land with the viewport.)

## Limitations

The reader supports embedded-buffer glTF only (no textures, skins,
animations, morph targets or external `.bin`); unsupported parts are listed
in the Scene info panel. Browser file opening needs a `web_wasm` read-file
extern and is not wired yet; the native display opens a path directly. The
desktop 3D viewport is not implemented yet; the centre pane is a placeholder.
