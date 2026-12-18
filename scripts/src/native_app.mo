// `native-smoke`: build the Canopy Studio binary and run its offscreen pixel
// probe.
//
// The app lives in `motes/forge-studio-native`; this module owns the build
// line, the SDL3 runtime environment, and the first-failure status. The gate
// itself is the binary's `--smoke` mode (`canopy_desktop::probe.draw_once`):
// layout, theme, glyphs, upload and present all have to work for it to pass.

use std::process {exec_cmd, Proc.capture, Proc.shell_quote}
use forge_scripts::repo {say, fail_as, monad_bin, run_in, env_flag, status_ok}

/// The mote and bin every native command names, once.
pub def native_mote : String := "motes/forge-studio-native"

pub def native_bin : String := "forge-studio"

/// The binary's absolute output path. `monad build -o` resolves a relative
/// `-o` under `target/<profile>/`, so the script passes this absolute path and
/// then runs exactly what it built.
pub def native_out (root : String) : String :=
    String.concat root "/target/native/forge-studio"

pub def native_build_args (out : String) : List String :=
    ["build", native_mote, "--bin", native_bin, "-o", out]

/// SDL3's library directory, for the dynamic loader. `pkg-config` is what the
/// mote's `[link] pkg-config = ["sdl3"]` reads at link time, so it is the right
/// source at run time too. The devshell's `enterShell` already puts this first
/// on `LD_LIBRARY_PATH` (with the `libjack2` SDL3 was linked against, see the
/// root `devenv.nix`); this stays as the fallback for a shell that is not one.
pub def sdl_libdir : IO (Result String String) := do {
    let r <- Proc.capture "pkg-config" ["--variable=libdir", "sdl3"];
    match r {
        Pair.pair code text =>
            let dir : String := String.trim text in
            if status_ok code && Bool.not (String.is_empty dir)
            then IO.pure (Result.ok dir)
            else IO.pure (Result.err
                "pkg-config could not find sdl3; run inside `devenv shell`")
    }
}

/// The shell line that runs the probe: offscreen driver, SDL3's libdir, and
/// the binary built above.
pub def smoke_line (root : String) (libdir : String) : String :=
    String.concat_list [
        "cd ", Proc.shell_quote root,
        " && SDL_VIDEO_DRIVER=offscreen LD_LIBRARY_PATH=", Proc.shell_quote libdir,
        "\"${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}\"",
        " exec ", Proc.shell_quote (native_out root), " --smoke"
    ]

def report_build (code : I64) : I64 :=
    if I64.lt code 0i64 then 1i64 else code

/// Build (unless `--no-build`/`NO_BUILD`), then run the offscreen probe.
pub def native_smoke (root : String) (no_build : Bool) : IO I64 := do {
    let env_skip <- env_flag "NO_BUILD";
    let skip : Bool := no_build || env_skip;
    let build <- if skip
        then IO.pure 0i64
        else do {
            let monad <- monad_bin;
            run_in root monad (native_build_args (native_out root))
        };
    if Bool.not (status_ok build)
    then fail_as "native-smoke" "the native build failed" (report_build build)
    else do {
        let lib <- sdl_libdir;
        match lib {
            Result.err e => fail_as "native-smoke" e 1i64,
            Result.ok dir0 =>
                let dir : String := dir0 in
                do {
                    let _ <- say "== native-smoke: SDL3 offscreen pixel probe ==";
                    let code <- exec_cmd "sh" ["-c", smoke_line root dir];
                    if status_ok code
                    then IO.pure 0i64
                    else fail_as "native-smoke"
                        "the offscreen pixel probe failed" code
                }
        }
    }
}

// ─── Tests ──────────────────────────────────────────────────────────────

#[test]
def test_native_out_is_under_target_native : Bool :=
    native_out "/r" == "/r/target/native/forge-studio"

#[test]
def test_native_build_args_have_six_fields : Bool :=
    let args : List String := native_build_args "/r/out" in
    List.length args == 6

#[test]
def test_native_build_args_name_the_mote : Bool :=
    let args : List String := native_build_args "/r/out" in
    match (List.get 1 args) {
        Option.none => false,
        Option.some x => x == "motes/forge-studio-native"
    }

#[test]
def test_native_build_args_name_the_bin : Bool :=
    let args : List String := native_build_args "/r/out" in
    match (List.get 3 args) {
        Option.none => false,
        Option.some x => x == "forge-studio"
    }

#[test]
def test_smoke_line_is_a_cd_and_exec : Bool :=
    let line : String := smoke_line "/r" "/lib" in
    String.starts_with "cd " line
        && String.ends_with line " --smoke"

#[test]
def test_smoke_line_sets_the_offscreen_driver : Bool :=
    String.contains (smoke_line "/r" "/lib") "SDL_VIDEO_DRIVER=offscreen"

#[test]
def test_smoke_line_keeps_the_ambient_library_path : Bool :=
    String.contains (smoke_line "/r" "/lib") "${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"

#[test]
def test_smoke_line_quotes_the_root : Bool :=
    String.starts_with "cd '/space root' " (smoke_line "/space root" "/lib")
