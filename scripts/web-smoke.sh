#!/usr/bin/env bash
# Build the forge web demo for the browser target and drive it over monad's
# recording stub DOM + stub WebGL in Node (CI has no browser).
#
#   devenv shell -- scripts/web-smoke.sh            # both apps: webgl2, webgl1, none
#                                                   # (+ webgl1-nodepth for mo-venture: no shadow maps)
#   devenv shell -- scripts/web-smoke.sh mo-venture # one app (or `demo`, `studio`)
#   devenv shell -- scripts/web-smoke.sh coop      # mo-venture 2-player, with a
#                                                  # scripted broker socket
#   devenv shell -- scripts/web-smoke.sh levels    # only: shipped .gltf levels == code
#   NO_BUILD=1 scripts/web-smoke.sh                 # rerun on the last builds
#   MONAD_SRC=/path/to/monad scripts/web-smoke.sh
#
# The build is scripts/web-build.sh. The stubs (`stub_dom.mjs`,
# `stub_gl.mjs`) are not shipped either, so they come from the same monad
# checkout (`MONAD_SRC`, default `../monad`) at the pinned rev.
set -euo pipefail

root="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
source "$root/scripts/lock-rev.sh"
monad_src="${MONAD_SRC:-$root/../monad}"
rev="$(lock_monad_rev "$root/mote.lock")"

# smoke APP SCRIPT: build APP, stage the stubs and SCRIPT, run all modes.
smoke() {
    local app="$1" script="$2" extra="${3:-}" out="$root/target/web/$1"
    [ -n "${NO_BUILD:-}" ] || "$root/scripts/web-build.sh" "$app"
    mkdir -p "$out/smoke"
    for f in stub_dom.mjs stub_gl.mjs stub_audio.mjs; do
        git -C "$monad_src" show "${rev}:wasm/web/smoke/$f" > "$out/smoke/$f"
    done
    cp "$root/tests/web/$script" "$out/smoke/"
    for mode in webgl2 webgl1 none $extra; do
        node "$out/smoke/$script" "$out/app.wasm" "$mode"
    done
}

# The shipped glTF levels (`games/mo-venture/web/levels`) must be exactly
# what the code levels export: the native playthroughs test the code, the page
# plays the files. `mo-venture-assets check` compares them. It is a member
# build that reaches `web_wasm`, so the root lock is copied in for the build
# and removed again (PLAN.md G2).
levels_check() {
    local tool="$root/target/mo-venture-assets"
    if [ -z "${NO_BUILD:-}" ] || [ ! -x "$tool" ]; then
        local copied=()
        for d in games/mo-venture-assets games/mo-venture motes/forge-app motes/forge-webgl; do
            if [ ! -e "$root/$d/mote.lock" ]; then cp "$root/mote.lock" "$root/$d/mote.lock"; copied+=("$root/$d/mote.lock"); fi
        done
        local status=0
        (cd "$root" && monad build games/mo-venture-assets -o "$tool") || status=$?
        for f in ${copied[@]+"${copied[@]}"}; do rm -f "$f"; done
        [ "$status" -eq 0 ] || exit "$status"
    fi
    "$tool" check "$root/games/mo-venture/web/levels"
}

only="${1:-all}"
if [ "$only" = all ] || [ "$only" = mo-venture ] || [ "$only" = levels ]; then levels_check; fi
if [ "$only" = all ] || [ "$only" = demo ]; then smoke demo forge_webgl_smoke.mjs; fi
if [ "$only" = all ] || [ "$only" = studio ]; then
    smoke studio studio_smoke.mjs
fi
if [ "$only" = all ] || [ "$only" = mo-venture ]; then
    smoke mo-venture mo_venture_smoke.mjs webgl1-nodepth
    # On a real host the developer's autopilot (AUTO, P) is not offered.
    ORIGIN=https://mo-venture.example node "$root/target/web/mo-venture/smoke/mo_venture_smoke.mjs" \
        "$root/target/web/mo-venture/app.wasm" webgl2
fi
# The co-op smoke drives a scripted broker (`fake WebSocket` + a ticket fetch),
# so it runs once per app, not once per GL mode: the socket does not care which
# context the canvas got. It is `all`'s last step so the GL modes are reported
# first if it fails.
if [ "$only" = all ] || [ "$only" = coop ]; then
    [ -n "${NO_BUILD:-}" ] || "$root/scripts/web-build.sh" mo-venture
    out="$root/target/web/mo-venture"
    mkdir -p "$out/smoke"
    for f in stub_dom.mjs stub_gl.mjs stub_audio.mjs; do
        git -C "$monad_src" show "${rev}:wasm/web/smoke/$f" > "$out/smoke/$f"
    done
    cp "$root/tests/web/coop_smoke.mjs" "$out/smoke/"
    node "$out/smoke/coop_smoke.mjs" "$out/app.wasm" webgl2
fi
