// Where the checkout is, which compiler to use, and the few process helpers
// the rest of the scripts share.
//
// Every script may be started from anywhere -- `monad script` runs it from the
// workspace root, but a developer can also run the built binary directly -- so
// the checkout root is asked of git rather than assumed from the working
// directory.

use std::process {exec_cmd, Proc.capture, Proc.shell_quote}

/// Print a line to stdout.
pub def say (s : String) : IO Unit := IO.println s

/// Print a line to stderr, as the shell's `>&2` did.
pub def say_err (s : String) : IO Unit := IO.write_stderr (String.concat s "\n")

/// Report `message` on stderr as `label: message`, answering `code`.
///
/// Every script's `main` answers an exit code, and nearly every failure path is
/// "say why, then exit 1". Doing it once is what keeps the `label:` prefix (the
/// shell's `web-build:` / `web-serve:` convention) uniform across the six.
pub def fail_as (label : String) (message : String) (code : I64) : IO I64 := do {
    let _ <- say_err (String.concat label (String.concat ": " message));
    IO.pure code
}

/// The checkout's root, from git: every script may start from any directory.
pub def repo_root : IO (Result String String) := do {
    let r <- Proc.capture "git" ["rev-parse", "--show-toplevel"];
    match r {
        Pair.pair code text =>
            let dir : String := String.trim text in
            if I64.beq code 0 && Bool.not (String.is_empty dir)
            then IO.pure (Result.ok dir)
            else IO.pure (Result.err "not inside a git checkout (git rev-parse --show-toplevel failed)"),
    }
}

/// `repo_root` with the failure already reported as `label: ...`.
///
/// Every script's `main` opens with the same three-arm nest around this call;
/// answered as an `Option`, that nest collapses into one `match` in the script.
pub def repo_root_or (label : String) : IO (Option String) := do {
    let found <- repo_root;
    match found {
        Result.err e => do {
            let _ <- say_err (String.concat label (String.concat ": " e));
            IO.pure Option.none
        },
        Result.ok root => do {
            let r : String := root;
            IO.pure (Option.some r)
        },
    }
}

/// `v`'s value, or `fallback` when the variable is unset or empty.
///
/// The rebind to a typed `let` is load-bearing: a value bound by a `match` arm
/// stays affine even when its type is `Copy` (PLAN.md gap G3), so reading `v`
/// twice below is an error without it.
def or_default (fallback : String) (v : Option String) : String :=
    match v {
        Option.none => fallback,
        Option.some s =>
            let s2 : String := s in
            if String.is_empty s2 then fallback else s2,
    }

/// The compiler the build steps use: `$MONAD`, else `monad` on PATH.
pub def monad_bin : IO String := do {
    let m <- IO.get_env "MONAD";
    IO.pure (or_default "monad" m)
}

/// The monad checkout the web host JS is read from: `$MONAD_SRC`, else
/// `<root>/../monad`.
pub def monad_src (root : String) : IO String := do {
    let m <- IO.get_env "MONAD_SRC";
    IO.pure (or_default (String.concat root "/../monad") m)
}

/// A path as written on the command line: a relative one is resolved against
/// the checkout root, an absolute one is left alone.
pub def at (root : String) (p : String) : String :=
    if String.starts_with "/" p then p else String.concat_list [root, "/", p]

/// An environment variable's value, or `fallback` when unset or empty.
pub def env_or (name : String) (fallback : String) : IO String := do {
    let v <- IO.get_env name;
    IO.pure (or_default fallback v)
}

/// A boolean-ish environment variable: set and non-empty means true, which is
/// how `NO_BUILD=1` was read by the shell (the VALUE was never inspected).
pub def env_flag (name : String) : IO Bool := do {
    let v <- IO.get_env name;
    match v {
        Option.none => IO.pure false,
        Option.some s => do {
            let s2 : String := s;
            IO.pure (Bool.not (String.is_empty s2))
        },
    }
}

/// `args`, each quoted for a POSIX shell and joined by spaces.
#[terminating]
def quoted_argv (args : List String) : String :=
    match args {
        List.empty => "",
        List.cons a rest =>
            match rest {
                List.empty => Proc.shell_quote a,
                List.cons _ _ => String.concat (Proc.shell_quote a) (String.concat " " (quoted_argv rest)),
            },
    }

/// Run `cmd args` in `dir`, inheriting this process's stdio. Returns the exit
/// status; `-1` means the command could not be started.
pub def run_in (dir : String) (cmd : String) (args : List String) : IO I64 := do {
    let line : String := String.concat_list
        ["cd ", Proc.shell_quote dir, " && exec ", Proc.shell_quote cmd, " ", quoted_argv args];
    exec_cmd "sh" ["-c", line]
}

/// Whether a child's exit status is success.
///
/// Named `status_ok`, not `ok`: a bare `ok` is the `Result.ok` CONSTRUCTOR in
/// the whole-program scope every script is built in, and the clash miscompiled
/// `std.path::Path.of` rather than this def (PLAN.md's G19/G25 family: a name
/// collision surfaces in an unrelated module).
pub def status_ok (code : I64) : Bool := I64.beq code 0

/// The running status of a multi-step script: the FIRST failure wins.
///
/// A step that succeeds keeps what is already recorded; a step that fails
/// replaces a success. `web-smoke` runs every step even after one fails -- a
/// later step's output often explains the earlier one -- and the shell version
/// reported the first non-zero code, not the last.
pub def keep_first (acc : I64) (code : I64) : I64 :=
    if status_ok acc then code else acc

// ─── Tests ──────────────────────────────────────────────────────────────

#[test]
def test_success_keeps_a_prior_failure : Bool :=
    // The first failure is the one reported, not the last step's status.
    (keep_first 3 0) == 3

#[test]
def test_a_later_failure_does_not_replace_the_first : Bool :=
    (keep_first 3 5) == 3

#[test]
def test_the_first_failure_is_recorded : Bool :=
    (keep_first 0 5) == 5

#[test]
def test_an_empty_flag_value_is_unset : Bool :=
    // `or_default` is what makes `NO_BUILD=` behave like `NO_BUILD` unset, as
    // the shell's `[ -z "$NO_BUILD" ]` did.
    (or_default "d" (Option.some "")) == "d"

#[test]
def test_a_set_flag_value_wins : Bool :=
    (or_default "d" (Option.some "x")) == "x"

#[test]
def test_a_missing_variable_takes_the_default : Bool :=
    (or_default "d" (Option.none : Option String)) == "d"

#[test]
def test_a_relative_path_is_joined_onto_the_root : Bool :=
    (at "/r" "web") == "/r/web"

#[test]
def test_an_absolute_path_is_left_alone : Bool :=
    (at "/r" "/elsewhere") == "/elsewhere"
