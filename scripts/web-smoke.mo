// `web-smoke`: build the forge web apps and drive them over monad's recording
// stub DOM + stub WebGL in Node (CI has no browser).
//
//   monad script web-smoke            # every app: webgl2, webgl1, none
//                                     # (+ webgl1-nodepth for mo-venture)
//   monad script web-smoke demo       # one app (or `mo-venture`, `studio`)
//   monad script web-smoke coop       # mo-venture 2-player, scripted broker
//   monad script web-smoke levels     # shipped .gltf levels == the code
//   NO_BUILD=1 monad script web-smoke # rerun on the last builds
//   MONAD_SRC=/path/to/monad monad script web-smoke
//
// The work is `forge_scripts::smoke`; this file picks the selection and
// reports. Every selected step runs even after one fails (a later step's
// output often explains the first), and the exit code is the first failure's.

use clap::spec {
    Cli.CommandSpec, Cli.command, Cli.with_args, Cli.positional, Cli.positional_optional,
    Cli.flag, Cli.flag_set, Cli.Parsed, Cli.positional_value, Cli.command_name
}
use clap::parse {Cli.run}
use forge_scripts::args {selects}
use forge_scripts::repo {repo_root_or, keep_first}
use forge_scripts::smoke {levels_check, smoke_app, smoke_coop, smoke_no_autopilot}

/// The selections this script accepts, in the order they run.
pub def smoke_selections : List String :=
    ["levels", "demo", "studio", "mo-venture", "coop"]

/// Did `only` select anything at all? Checked before anything runs, so a typo
/// is an error rather than a pass for having done nothing.
#[terminating]
def smoke_known (only : String) (known : List String) : Bool :=
    match (known) {
        List.empty => false,
        List.cons k rest => if selects only k then true else smoke_known only rest,
    }

/// Run `step` when `only` selects `name`, otherwise succeed without running.
def step_if (only : String) (name : String) (banner : String) (step : Unit -> IO I64) : IO I64 :=
    if Bool.not (selects only name) then IO.pure 0
    else do {
        let _ <- IO.println banner;
        step Unit.unit
    }

/// Every step, in the order the shell version ran them: co-op last, so the GL
/// modes are reported first when it fails.
def smoke_at (only : String) (root : String) : IO I64 := do {
    let levels <- step_if only "levels" "== levels: shipped .gltf == the code levels =="
        (fn (_ : Unit) => levels_check root);
    let demo <- step_if only "demo" "== demo: webgl2, webgl1, none =="
        (fn (_ : Unit) => smoke_app root "demo" "forge_webgl_smoke.mjs" "");
    let studio <- step_if only "studio" "== studio: webgl2, webgl1, none =="
        (fn (_ : Unit) => smoke_app root "studio" "studio_smoke.mjs" "");
    let game <- step_if only "mo-venture" "== mo-venture: webgl2, webgl1, none, webgl1-nodepth =="
        (fn (_ : Unit) => smoke_mo_venture root);
    let coop <- step_if only "coop" "== coop: host + guest over a scripted broker =="
        (fn (_ : Unit) => smoke_coop root);
    let acc1 : I64 := keep_first 0 levels;
    let acc2 : I64 := keep_first acc1 demo;
    let acc3 : I64 := keep_first acc2 studio;
    let acc4 : I64 := keep_first acc3 game;
    IO.pure (keep_first acc4 coop)
}

/// The `mo-venture` step: three GL modes plus `webgl1-nodepth` (the
/// no-shadow-map path), then the autopilot-off check on a non-loopback origin.
pub def smoke_mo_venture (root : String) : IO I64 := do {
    let modes <- smoke_app root "mo-venture" "mo_venture_smoke.mjs" "webgl1-nodepth";
    let origin <- smoke_no_autopilot root;
    IO.pure (keep_first modes origin)
}

def web_smoke_run (only : String) : IO I64 := do {
    let root <- repo_root_or "web-smoke";
    match (root) {
        Option.none => IO.pure 1,
        Option.some r => smoke_at only r,
    }
}

def web_smoke_spec : Cli.CommandSpec :=
    Cli.with_args
        [Cli.positional_optional "selection" "levels, demo, studio, mo-venture, coop or all (default)"]
        (Cli.command "web-smoke" "Build and drive the web apps under Node's stub DOM + WebGL")

def web_smoke_decode (p : Cli.Parsed) : Result String String :=
    let only : String :=
        match Cli.positional_value 0i64 p {
            Option.some a => a,
            Option.none => "all"
        } in
    if Bool.not (smoke_known only smoke_selections)
    then Result.err (String.concat_list
        ["unknown selection '", only, "' (demo, mo-venture, studio, coop, levels, all)"])
    else Result.ok only

def main (args : List String) : IO I64 :=
    Cli.run web_smoke_spec args web_smoke_decode web_smoke_run
