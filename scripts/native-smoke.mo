// `native-smoke`: build the Canopy Studio binary and run its offscreen pixel
// probe.
//
//   monad script native-smoke            # build, then probe under SDL_VIDEO_DRIVER=offscreen
//   NO_BUILD=1 monad script native-smoke # probe the last build
//
// The work is `forge_scripts::native_app`; this file resolves the checkout.

use forge_scripts::repo {repo_root_or}
use forge_scripts::native_app {native_smoke}

def main (args : List String) : IO I64 := do {
    let root <- repo_root_or "native-smoke";
    match root {
        Option.none => IO.pure 1i64,
        Option.some r =>
            let root_dir : String := r in
            native_smoke root_dir
    }
}
