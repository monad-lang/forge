// forge_scripts: the build and tooling scripts, as native modules.
//
//   scripts/web-build.mo      wasm build into target/web/<app>/
//   scripts/web-serve.mo      build, then serve the page on localhost
//   scripts/web-smoke.mo      build, then drive the page in Node over stub GL
//   scripts/serve-online.mo   build, then serve page + auth API from the broker
//   scripts/render-audio.mo   render Mo Venture's WAV assets
//   scripts/render-textures.mo render Mo Venture's tiled PNG textures
//   scripts/lock-rev.mo       print a mote's pinned commit from mote.lock
//
// Each is a `[[script]]` in the workspace root's mote.toml, run by name:
//
//     devenv shell -- monad script web-smoke mo-venture
//
// The entry points are thin. The logic and its tests live here, in a real
// mote, because a single-file script is never covered by `monad check -w`.
//
// The modules are split by what they know, and the split is what keeps the
// eight entry points from repeating each other:
//
//   args         the one selection rule `web-smoke` shares (clap parses argv)
//   repo         where the checkout is, which compiler, env, child processes
//   apps         the app table (mote, bin, page) every web script names
//   lock         a pinned commit out of mote.lock
//   web          the wasm build, the generated JS, the build-unless-NO_BUILD step
//   smoke        the stub-GL harnesses, the mode loop, the levels check
//   audio::      the WAV writer, the oscillators, the noise, the track tables
//   audio_assets the asset table over `audio::`, which render-audio renders
//   png          a minimal RGBA8 PNG encoder
//   texture_assets the periodic texture recipes over `png`, for render-textures
//
// The re-exports name the mote (`forge_scripts::lock`), not a bare `lock`: a
// one-segment `use` is read relative to the importing file, so it would mean
// this module's own sibling only by accident of position.
//
// Nothing imports this file: each entry point `use`s the module it needs
// (`forge_scripts::web`, `forge_scripts::smoke`, ...), so a script's
// dependency is a one-line fact. This list is the mote's index, and
// `monad check` verifies every name in it.

pub use forge_scripts::args {selects}

pub use forge_scripts::lock {
    LockEntry, lock_rev_for, lock_monad_rev, lock_atproto_rev, lock_monad_rev_at,
}

pub use forge_scripts::apps {
    App, app_demo, app_mo_venture, app_studio, all_apps, app_of, app_names,
}

pub use forge_scripts::repo {
    say, say_err, fail_as, repo_root, repo_root_or, monad_bin, monad_src, at,
    env_or, env_flag, run_in, status_ok, keep_first,
}

pub use forge_scripts::web {
    BuildRequest, build_request, out_dir, web_build, pinned_rev,
    build_unless_no_build, stage_smoke_stubs,
}

pub use forge_scripts::smoke {
    modes_for, smoke_app, smoke_coop, smoke_no_autopilot, levels_check,
}

pub use forge_scripts::audio_assets {audio_dir, render_all, tracked_files}

pub use forge_scripts::gltf_convert {gltf_default_output, gltf_convert_file}

pub use forge_scripts::native_app {
    native_mote, native_bin, native_out, native_build_args, sdl_libdir, smoke_line,
    native_smoke,
}

pub use forge_scripts::png {crc32, adler32, zlib_stored, png_rgba}

pub use forge_scripts::texture_assets {
    texture_size, texture_names, textures_dir, pixel, pixels, texture_bytes,
    render_textures, texture_count,
}
