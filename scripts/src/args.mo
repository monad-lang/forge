// Reading the command line, shared by every script.
//
// `monad script` hands a script everything after `--`, so this is plain argv
// and not a `clap` spec. Each script takes at most one positional selection and
// a few flags, and those three shapes are the same in all of them, so they live
// here rather than once per entry point.

/// The first positional word, or `fallback` when argv is empty.
///
/// This is the shell's `"${1:-demo}"`: scripts take at most one positional, so
/// a second one is ignored (the shell ignored it too -- the `case` matched
/// `$1`).
pub def first_arg_or (fallback : String) (args : List String) : String :=
    match (args) {
        List.empty => fallback,
        List.cons a _ => a,
    }

/// Does argv contain `flag` anywhere?
///
/// Anywhere, not just first, because `monad script render-audio -- --check`
/// passes the flag through and the position is the caller's business. Spelled
/// as a `--name` long flag at every call site so it can never be confused with
/// the positional selection.
#[terminating]
pub def has_flag (flag : String) (args : List String) : Bool :=
    match (args) {
        List.empty => false,
        List.cons a rest => if String.beq a flag then true else has_flag flag rest,
    }

/// Does the selection `only` pick `name`? The sentinel `all` picks everything.
///
/// One rule, so `web-smoke`'s per-step gating and its "did this select
/// anything?" check cannot drift apart.
pub def selects (only : String) (name : String) : Bool :=
    String.beq only "all" || String.beq only name

// ─── Tests ──────────────────────────────────────────────────────────────

#[test]
def test_no_argument_takes_the_default : Bool :=
    (first_arg_or "demo" List.empty) == "demo"

#[test]
def test_the_first_argument_wins : Bool :=
    (first_arg_or "demo" ["mo-venture"]) == "mo-venture"

#[test]
def test_a_second_positional_is_ignored : Bool :=
    // The shell's `case "$1"` read one word; a stray second one never changed
    // the selection.
    (first_arg_or "demo" ["studio", "extra"]) == "studio"

#[test]
def test_a_flag_is_found_anywhere : Bool :=
    has_flag "--check" ["a", "--check", "b"]

#[test]
def test_a_missing_flag_is_not_found : Bool :=
    Bool.not (has_flag "--check" ["a", "b"])

#[test]
def test_no_argv_has_no_flags : Bool :=
    Bool.not (has_flag "--check" List.empty)

#[test]
def test_all_selects_every_name : Bool :=
    selects "all" "demo" && selects "all" "coop"

#[test]
def test_a_named_selection_is_exact : Bool :=
    selects "demo" "demo" && Bool.not (selects "demo" "studio")
