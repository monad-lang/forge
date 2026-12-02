// Build a forge web app into `target/web/<app>/`: `app.wasm`, the generated
// loader (`web.js`), the host runtime (`web_runtime.js`, `float_format.js`)
// and the app's page.
//
// Used by every script that needs a build: `web-serve` (browser), `web-smoke`
// (Node, stub GL) and `serve-online` (the broker). This is
// `scripts/web-build.sh` ported; the comments explain the parts that look odd,
// because each one is load-bearing.
//
// The three web host JS files (`web.js`, `web_runtime.js`, `float_format.js`)
// are build artifacts, not shipped with the toolchain or with the `web_wasm`
// git dependency. They come from a monad checkout (`MONAD_SRC`, default
// `../monad`), rendered by that checkout's `scripts/gen-web-js.sh` from its
// working tree at the SAME commit `mote.lock` pins for `web_wasm` -- the JS
// must match the externs the wasm was built against, so the build refuses to
// run when the checkout's generator inputs have drifted from the pin.
//
// The wasm link needs an unwrapped clang (`MONAD_WEB_CC`, set by devenv.nix)
// and wasm-ld (`lld`), so run it inside `devenv shell`.

use std::path {Path}
use std::process {Proc.capture, Proc.shell_quote}
use forge_scripts::apps {App, app_names, app_of}
use forge_scripts::lock {lock_monad_rev_at}
use forge_scripts::repo {
    say, say_err, monad_bin, monad_src, run_in, status_ok, env_flag,
}

/// Everything a build needs, resolved once.
///
/// The app is flattened into its four strings rather than kept as an `App`:
/// a struct field of a `Copy` type that is ALSO read as `app.name` counts as
/// two uses of the parameter under the affine rule, and flattening sidesteps
/// that entirely (PLAN.md gap G3).
pub struct BuildRequest {
    /// The checkout root (absolute).
    root : String,
    /// The app's name (`demo`, `mo-venture`, `studio`).
    name : String,
    /// The mote directory, relative to `root`.
    mote : String,
    /// The `[[bin]]` to build.
    bin : String,
    /// The page directory, relative to `root`.
    page : String,
    /// The monad checkout the host JS is read from.
    monad_src : String,
    /// The compiler to use.
    monad : String,
    /// `target/web/<name>`.
    out : String,
}

instance Copy BuildRequest {
    def copy (r : BuildRequest) : Pair BuildRequest BuildRequest := Pair.pair r r
}

/// `target/web/<app_name>`, the directory every web script reads and writes.
pub def out_dir (root : String) (app_name : String) : String :=
    String.concat_list [root, "/target/web/", app_name]

/// Resolve a request for `app` at `root`, with `src`/`monad` already chosen.
pub def build_request (root : String) (app : App) (src : String) (monad : String) : BuildRequest :=
    match app {
        { name, mote, bin, page } =>
            { root := root, name := name, mote := mote, bin := bin, page := page,
              monad_src := src, monad := monad, out := out_dir root name : BuildRequest },
    }

/// Does `checkout` have commit `rev`? A checkout behind the pin cannot provide
/// the host JS.
def git_has (checkout : String) (rev : String) : IO Bool := do {
    let r <- Proc.capture "git" ["-C", checkout, "cat-file", "-e", String.concat rev "^{commit}"];
    match r {
        Pair.pair code _ => IO.pure (status_ok code),
    }
}

/// Have the checkout's web generator inputs drifted from `rev`? All three JS
/// files are generated from the WORKING TREE, so a drifted checkout produces
/// JS that does not match the externs the pinned wasm expects.
def web_files_clean (checkout : String) (rev : String) : IO Bool := do {
    let r <- Proc.capture "git"
        ["-C", checkout, "diff", "--quiet", rev, "--", "motes/web_wasm",
            "motes/jsgen", "motes/web_event", "examples/gen_web_js.mo",
            "examples/gen_web_runtime_js.mo", "examples/gen_float_format_js.mo",
            "scripts/gen-web-js.sh"];
    match r {
        Pair.pair code _ => IO.pure (status_ok code),
    }
}

/// Write `rev:<path>` out of the checkout to `dest`.
///
/// The spec is ONE argv word, `rev:path`. Split into two words, git reads the
/// first as a revision and prints a TREE LISTING, which then lands in the
/// output file with a zero exit status -- so every later check still passes
/// and the bug is silent.
def git_show_to (checkout : String) (rev : String) (path : String) (dest : String) : IO Bool := do {
    let spec : String := String.concat rev (String.concat ":" path);
    let r <- Proc.capture "git" ["-C", checkout, "show", spec];
    match r {
        Pair.pair code text =>
            if Bool.not (status_ok code) then do {
                let _ <- say_err (String.concat_list
                    ["web-build: cannot read ", path, " from ", checkout]);
                IO.pure false
            }
            else match Path.of dest {
                Result.err _ => do {
                    let _ <- say_err (String.concat "web-build: bad output path " dest);
                    IO.pure false
                },
                Result.ok p => do {
                    let w <- IO.write_file p text;
                    match w {
                        Result.ok _ => IO.pure true,
                        Result.err _ => do {
                            let _ <- say_err (String.concat "web-build: cannot write " dest);
                            IO.pure false
                        },
                    }
                },
            },
    }
}

/// The pinned `web_wasm` rev, checked against the checkout. `Result.err` is
/// the message to print; the caller exits 1.
def resolve_rev (root : String) (src : String) : IO (Result String String) := do {
    let rev <- lock_monad_rev_at (Path.unsafe (String.concat root "/mote.lock"));
    if String.is_empty rev
    then IO.pure (Result.err "web-build: no web_wasm commit in mote.lock")
    else do {
        let has_git <- IO.is_dir (Path.unsafe (String.concat src "/.git"));
        if Bool.not has_git
        then IO.pure (Result.err (String.concat_list
            ["web-build: no monad checkout at ", src, " (set MONAD_SRC)"]))
        else do {
            let there <- git_has src rev;
            if Bool.not there
            then IO.pure (Result.err (String.concat_list
                ["web-build: ", src, " does not have ", rev, " (git fetch there)"]))
            else do {
                let clean <- web_files_clean src rev;
                if Bool.not clean
                then IO.pure (Result.err (String.concat_list
                    ["web-build: ", src, "'s web generator inputs differ from the pinned ", rev,
                        "; check out ", rev, " there (all three JS files are generated from the working tree)"]))
                else IO.pure (Result.ok rev)
            }
        }
    }
}

/// The pinned monad rev, or `""`. Every script that stages or reads monad's
/// own files needs this one line; it lives here so the three of them agree on
/// which mote names the pin.
pub def pinned_rev (root : String) : IO String :=
    lock_monad_rev_at (Path.unsafe (String.concat root "/mote.lock"))

/// Prepare `out`, generate the three JS files, copy the page, and build the
/// wasm. `resolve_rev` has already proved the checkout's generator inputs
/// match the pin.
def do_build (req : BuildRequest) : IO I64 := do {
    let out : String := req.out;
    // `rm -rf` then `mkdir -p`: std::io has no removal, and a stale file from
    // a previous build must not survive into this one.
    let _r1 <- Proc.capture "rm" ["-rf", out];
    let _r2 <- Proc.capture "mkdir" ["-p", out];
    let js <- gen_loader req out;
    if Bool.not js then IO.pure 1
    else do {
        let page <- copy_page req;
        if Bool.not page then IO.pure 1
        else wasm_build req out
    }
}

/// `web.js`, `web_runtime.js` and `float_format.js`, through the checkout's
/// own generator, into `out`.
///
/// The generators are monad-workspace examples (`use web_wasm::...` resolves
/// through that workspace), so the compiler must run FROM the checkout: the
/// workspace is found from the working directory.
def gen_loader (req : BuildRequest) (out : String) : IO Bool := do {
    let line : String := String.concat_list
        ["cd ", Proc.shell_quote req.monad_src,
            " && MONAD=", Proc.shell_quote req.monad,
            " scripts/gen-web-js.sh ", Proc.shell_quote out];
    let r <- Proc.capture "sh" ["-c", line];
    match r {
        Pair.pair code text =>
            if status_ok code then IO.pure true
            else do {
                let _ <- say_err (String.concat "web-build: gen-web-js failed: " (String.trim text));
                IO.pure false
            },
    }
}

/// The app's page and its assets (Mo Venture's `levels/*.gltf`).
def copy_page (req : BuildRequest) : IO Bool := do {
    let page : String := String.concat_list [req.root, "/", req.page, "/."];
    let r <- Proc.capture "cp" ["-R", page, req.out];
    match r {
        Pair.pair code text =>
            if status_ok code then IO.pure true
            else do {
                let _ <- say_err (String.concat "web-build: cannot copy the page: " (String.trim text));
                IO.pure false
            },
    }
}

/// The wasm build itself, from the checkout root.
def wasm_build (req : BuildRequest) (out : String) : IO I64 := do {
    let _ <- say (String.concat_list
        ["== build: ", req.bin, " for wasm32-unknown-unknown =="]);
    let dest : String := String.concat out "/app.wasm";
    run_in req.root req.monad
        ["build", "--target", "wasm32-unknown-unknown", req.mote,
            "--bin", req.bin, "-o", dest]
}

/// The whole build.
///
/// `Result.err` is a message for the caller to print before exiting 1;
/// `Result.ok code` is the wasm build's own status, which the caller returns.
pub def web_build (root : String) (app : App) : IO (Result String I64) := do {
    let src <- monad_src root;
    let monad <- monad_bin;
    let req : BuildRequest := build_request root app src monad;
    let rev <- resolve_rev root src;
    match rev {
        Result.err message => IO.pure (Result.err message),
        Result.ok _ => do {
            let code <- do_build req;
            let out : String := req.out;
            if status_ok code then do {
                let _ <- say (String.concat "web-build: wrote " out);
                IO.pure (Result.ok code)
            }
            else IO.pure (Result.ok code)
        },
    }
}

/// The build every other script starts with: `app_name`'s build, or nothing
/// when `NO_BUILD` is set.
///
/// This is the `[ -n "${NO_BUILD:-}" ] || web-build.sh "$app"` line that
/// `web-serve`, `web-smoke` and `serve-online` each had their own copy of --
/// including its own spelling of "unknown app", which had already drifted.
///
/// `Result.ok 0` means "carry on". A non-zero code is the EXIT CODE the caller
/// returns, not just its message, because the two kinds of failure answer
/// differently and always did: an unknown app is a usage error (2), while a
/// build that ran and failed answers its own status (1). The shell got this
/// from `set -e` plus `web-build.sh`'s `exit 2`, so a wrapper that returned 1
/// for both would have quietly changed the contract.
pub def build_unless_no_build (label : String) (root : String) (app_name : String)
    : IO (Result I64 I64) := do {
    let no_build <- env_flag "NO_BUILD";
    if no_build then IO.pure (Result.ok 0)
    else match app_of app_name {
        Option.none => do {
            let _ <- say_err (String.concat_list
                [label, ": unknown app '", app_name, "' (", app_names, ")"]);
            IO.pure (Result.err 2)
        },
        Option.some app => do {
            let built <- web_build root app;
            match built {
                Result.err message => do {
                    let _ <- say_err message;
                    IO.pure (Result.err 1)
                },
                Result.ok code => do {
                    let c : I64 := code;
                    if status_ok c then IO.pure (Result.ok 0)
                    else do {
                        let _ <- say_err (String.concat_list
                            [label, ": the build failed with exit code ", I64.to_string c]);
                        IO.pure (Result.err c)
                    }
                },
            }
        },
    }
}

/// Stage the Node smoke harness for `app`: monad's stub DOM/GL at the pinned
/// rev, plus `script` from this checkout's `tests/web/`.
///
/// Lives here rather than in `smoke.mo` because it needs the same pinned-rev
/// resolution the build does.
pub def stage_smoke_stubs (root : String) (app_name : String) (script : String) : IO Bool := do {
    let src <- monad_src root;
    let rev <- pinned_rev root;
    let out : String := String.concat_list [out_dir root app_name, "/smoke"];
    let _r1 <- Proc.capture "mkdir" ["-p", out];
    let stubs <- stage_stubs_go src rev out ["stub_dom.mjs", "stub_gl.mjs"];
    if Bool.not stubs then IO.pure false
    else do {
        let r <- Proc.capture "cp"
            [String.concat_list [root, "/tests/web/", script], String.concat out "/"];
        match r {
            Pair.pair code _ => IO.pure (status_ok code),
        }
    }
}

/// The stubs are at `wasm/web/smoke/<f>` in the monad checkout.
#[terminating]
def stage_stubs_go (src : String) (rev : String) (out : String) (files : List String)
    : IO Bool := do {
    match files {
        List.empty => IO.pure true,
        List.cons f rest => do {
            let dest : String := String.concat out (String.concat "/" f);
            let wrote <- git_show_to src rev (String.concat "wasm/web/smoke/" f) dest;
            if Bool.not wrote then IO.pure false else stage_stubs_go src rev out rest
        },
    }
}

// ─── Tests ──────────────────────────────────────────────────────────────

#[test]
def test_the_out_dir_is_under_target_web : Bool :=
    // Every script reads and writes this one path, so a change here is what a
    // stale `target/` directory would hide.
    (out_dir "/r" "demo") == "/r/target/web/demo"

#[test]
def test_the_out_dir_follows_the_app_name : Bool :=
    (out_dir "/r" "mo-venture") == "/r/target/web/mo-venture"

