// Build the forge web apps and drive them over monad's recording stub DOM +
// stub WebGL in Node (CI has no browser).
//
// The build is `forge_scripts::web`'s, the lock dance is its
// `with_lock_copies`, and the selection is `forge_scripts::args`'s. What is
// left here is what a smoke actually is: which harness, which GL modes, and
// the first-failure-wins status.
//
// The stubs (`stub_dom.mjs`, `stub_gl.mjs`) are not shipped with the toolchain
// either, so they come from the same monad checkout at the pinned rev.

use std::path {Path}
use std::process {exec_cmd, Proc.shell_quote}
use forge_scripts::repo {say_err, monad_bin, run_in, status_ok, keep_first, env_flag}
use forge_scripts::web {
    out_dir, stage_smoke_stubs, build_unless_no_build, with_lock_copies,
}

/// One app's smoke: build (unless `NO_BUILD`), stage its harness, then run it
/// once per GL mode.
///
/// Every mode runs even after one fails: a later mode's output often explains
/// the first one, and the shell version reported every mode. The reported
/// status is the FIRST failure's.
#[terminating]
def run_modes (script : String) (wasm : String) (modes : List String) (failed : I64) : IO I64 := do {
    match modes {
        List.empty => IO.pure failed,
        List.cons mode rest => do {
            let code <- exec_cmd "node" [script, wasm, mode];
            run_modes script wasm rest (keep_first failed code)
        },
    }
}

/// The three universal modes plus `extra` when it is non-empty.
pub def modes_for (extra : String) : List String :=
    if String.is_empty extra
    then ["webgl2", "webgl1", "none"]
    else ["webgl2", "webgl1", "none", extra]

/// The mode loop for one app, after its build and staging succeeded.
def smoke_modes_at (root : String) (app_name : String) (script : String) (extra : String)
    : IO I64 := do {
    let dir : String := String.concat (out_dir root app_name) "/smoke";
    let wasm : String := String.concat (out_dir root app_name) "/app.wasm";
    run_modes (String.concat dir (String.concat "/" script)) wasm (modes_for extra) 0
}

/// Build `app_name` and stage `script`, answering the status to use: 0 means
/// "staged, go on".
///
/// The build and the staging are the same two steps for every harness, so the
/// call sites (`smoke_app`, `smoke_coop`) share them rather than each repeating
/// the message-and-return.
def smoke_prepare (label : String) (root : String) (app_name : String) (script : String)
    : IO I64 := do {
    let built <- build_unless_no_build label root app_name;
    match built {
        Result.err code =>
            let c : I64 := code in
            IO.pure c,
        Result.ok _ => do {
            let staged <- stage_smoke_stubs root app_name script;
            if Bool.not staged then do {
                let _ <- say_err (String.concat_list
                    [label, ": could not stage the ", script, " harness for ", app_name]);
                IO.pure 1
            }
            else IO.pure 0
        },
    }
}

/// `smoke APP SCRIPT [EXTRA]`: build APP, stage the stubs and SCRIPT, run every
/// mode. Answers the first failing mode's status.
pub def smoke_app (root : String) (app_name : String) (script : String) (extra : String) : IO I64 := do {
    let ready <- smoke_prepare "web-smoke" root app_name script;
    let c : I64 := ready;
    if Bool.not (status_ok c) then IO.pure c
    else smoke_modes_at root app_name script extra
}

/// The co-op smoke: a scripted broker, so it runs ONCE per app rather than per
/// GL mode -- the socket does not care which context the canvas got.
pub def smoke_coop (root : String) : IO I64 := do {
    let ready <- smoke_prepare "web-smoke" root "mo-venture" "coop_smoke.mjs";
    let c : I64 := ready;
    if Bool.not (status_ok c) then IO.pure c
    else do {
        let dir : String := String.concat (out_dir root "mo-venture") "/smoke";
        exec_cmd "node"
            [String.concat dir "/coop_smoke.mjs",
                String.concat (out_dir root "mo-venture") "/app.wasm", "webgl2"]
    }
}

/// The developer autopilot (AUTO, `P`) must not be offered on a real host.
/// The smoke script reads `ORIGIN`; one run with a non-loopback origin checks
/// that the control is gone.
pub def smoke_no_autopilot (root : String) : IO I64 := do {
    let dir : String := String.concat (out_dir root "mo-venture") "/smoke";
    let wasm : String := String.concat (out_dir root "mo-venture") "/app.wasm";
    let line : String := String.concat_list
        ["ORIGIN=https://mo-venture.example exec node ",
            Proc.shell_quote (String.concat dir "/mo_venture_smoke.mjs"), " ",
            Proc.shell_quote wasm, " webgl2"];
    exec_cmd "sh" ["-c", line]
}

/// The members that reach `web_wasm` on the way to the assets tool.
pub def levels_lock_targets : List String :=
    ["games/mo-venture-assets", "games/mo-venture", "motes/forge-app", "motes/forge-webgl"]

/// Build the assets tool with the root lock copied into each member that
/// reaches `web_wasm`.
def build_levels_tool (root : String) (tool : String) : IO I64 := do {
    let monad <- monad_bin;
    with_lock_copies root levels_lock_targets
        (fn (_ : Unit) => run_in root monad ["build", "games/mo-venture-assets", "-o", tool])
}

/// The shipped glTF levels must be exactly what the code levels export: the
/// native playthroughs test the code, the page plays the files.
/// `mo-venture-assets check` compares them.
///
/// It is a member build that reaches `web_wasm`, so the root lock is copied in
/// for the build and removed again (PLAN.md G2) -- the shared dance, since this
/// builds a different mote from the web apps.
///
/// `NO_BUILD` skips the build when the tool is already there, which is what
/// makes `web-smoke` on a warm tree cost only the smokes.
pub def levels_check (root : String) : IO I64 := do {
    let tool : String := String.concat root "/target/mo-venture-assets";
    let no_build <- env_flag "NO_BUILD";
    let have <- IO.file_exists (Path.unsafe tool);
    let built <-
        if Bool.not no_build || Bool.not have then build_levels_tool root tool
        else IO.pure 0;
    let c : I64 := built;
    if Bool.not (status_ok c) then IO.pure c
    else exec_cmd tool ["check", String.concat root "/games/mo-venture/web/levels"]
}

// ─── Tests ──────────────────────────────────────────────────────────────

#[test]
def test_the_three_gl_modes_are_the_default : Bool :=
    // The shell ran exactly these three, in this order, for every app.
    List.length (modes_for "") == 3

/// Do two string lists hold the same words, in order?
///
/// `List` has no `BEq`, and `List.get` answers an `Option`, so the tests below
/// compare element by element.
#[terminating]
def smoke_same (a : List String) (b : List String) : Bool :=
    match (a) {
        List.empty =>
            match (b) { List.empty => true, List.cons _ _ => false },
        List.cons x xs =>
            match (b) {
                List.empty => false,
                List.cons y ys => String.beq x y && smoke_same xs ys,
            },
    }

#[test]
def test_the_default_modes_are_webgl2_webgl1_none : Bool :=
    // The shell ran exactly these three, in this order, for every app.
    smoke_same (modes_for "") ["webgl2", "webgl1", "none"]

#[test]
def test_an_extra_mode_comes_last : Bool :=
    // mo-venture adds `webgl1-nodepth`, the no-shadow-map path; the three
    // universal modes still run first so a later failure cannot mask them.
    smoke_same (modes_for "webgl1-nodepth")
        ["webgl2", "webgl1", "none", "webgl1-nodepth"]
