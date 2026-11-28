// Read a mote's pinned commit out of `mote.lock`.
//
// The lock holds entries from more than one repository (monad and
// atproto-monad), so "the first `git_commit` line" is not the monad rev. Match
// the entry by mote name instead.
//
// This is `scripts/lock-rev.sh`'s awk, rewritten as a fold: the shell version
// walked the file keeping the most recently seen `name = "..."` and printing
// the `git_commit` of the first entry whose name matched. Same walk, same
// first-match-wins tie-break, so the two agree on every lock either accepts.

use std::path {Path}

/// One `[[mote]]` entry's name and pinned commit.
pub struct LockEntry {
    name : String,
    commit : String,
}

instance Copy LockEntry {
    def copy (e : LockEntry) : Pair LockEntry LockEntry := Pair.pair e e
}

/// The walk's state: the name the current `[[mote]]` section opened, whether
/// its `git_commit` has already been taken, and the entries so far, reversed
/// so appending is a cons.
struct LockFold {
    name : Option String,
    closed : Bool,
    acc : List LockEntry,
}

instance Copy LockFold {
    def copy (f : LockFold) : Pair LockFold LockFold := Pair.pair f f
}

def lock_fold_empty : LockFold :=
    { name := Option.none, closed := false, acc := (List.empty : List LockEntry) : LockFold }

/// `f` with the section reopened under `n`.
def LockFold.with_name (f : LockFold) (n : String) : LockFold :=
    { name := Option.some n, closed := false, acc := f.acc : LockFold }

/// `f` with `e` appended and the section closed.
def LockFold.with_entry (f : LockFold) (e : LockEntry) : LockFold :=
    { name := f.name, closed := true, acc := List.cons e f.acc : LockFold }

/// The value inside a `key = "value"` line, or `none` when the line is not
/// that key -- including a line whose quote is unterminated, which is a
/// malformed lock rather than a value with a trailing character to strip.
///
/// Deliberately textual rather than a TOML parse: `mote.lock` is written by
/// `monad fetch`/`monad update` in one canonical shape, and the two scripts
/// that read it want one field. A full parse would be `mote`'s job, and this
/// tool is not allowed to depend on the compiler's own crates.
def line_value (key : String) (line : String) : Option String :=
    let prefix : String := String.concat key " = \"" in
    let t : String := String.trim line in
    if Bool.not (String.starts_with prefix t) then Option.none
    else
        let start : I64 := String.length prefix in
        let n : I64 := String.length t in
        // The body is everything between the quotes. Both ends are checked
        // rather than assumed: `String.slice` clamps, so an unterminated line
        // would otherwise answer a value with its last real character eaten.
        if I64.lt n (start + 2) then Option.none
        else if Bool.not (String.ends_with t "\"") then Option.none
        else Option.some (String.slice t start (n - start - 1))

/// One line folded into the state.
///
/// A `name = "..."` line opens a section: it REPLACES the previous name and
/// reopens the commit slot whether or not that one was closed. That is the
/// awk's rule (`/^name = "/` overwrote unconditionally), and it is why one
/// section's commit can never be attributed to the next.
def lock_fold_line (f : LockFold) (line : String) : LockFold :=
    match line_value "name" line {
        Option.some n => LockFold.with_name f n,
        Option.none => lock_fold_commit f line,
    }

/// A non-`name` line: with a section open and unclosed, a `git_commit` line
/// appends the entry.
def lock_fold_commit (f : LockFold) (line : String) : LockFold :=
    match f.name {
        Option.none => f,
        Option.some n =>
            if f.closed then f
            else
                match line_value "git_commit" line {
                    Option.none => f,
                    Option.some commit => LockFold.with_entry f { name := n, commit := commit : LockEntry },
                },
    }

/// `lock_fold_line` over every line, in file order.
#[terminating]
def lock_fold (lines : List String) (f : LockFold) : LockFold :=
    match lines {
        List.empty => f,
        List.cons line rest => lock_fold rest (lock_fold_line f line),
    }

/// `mote.lock`'s text as entries, in file order.
def lock_entries (text : String) : List LockEntry :=
    // Bound first: `(lock_fold ...).acc` is a field access on a call result,
    // which the checker rejects as an unknown variable (PLAN.md gap G11).
    let done : LockFold := lock_fold (String.split text "\n") lock_fold_empty in
    List.reverse done.acc

/// The pinned commit for mote `name`, or `""` when the lock has no such entry
/// -- `lock-rev.sh`'s own convention, and what both callers test for.
#[terminating]
def rev_in (entries : List LockEntry) (name : String) : String :=
    match entries {
        List.empty => "",
        List.cons e rest => if String.beq e.name name then e.commit else rev_in rest name,
    }

pub def lock_rev_for (want : String) (text : String) : String :=
    rev_in (lock_entries text) want

/// The monad revision `web_wasm` (and the web host JS) is pinned to.
pub def lock_monad_rev (text : String) : String := lock_rev_for "web_wasm" text

/// The atproto-monad revision (for builds that need its web driver).
pub def lock_atproto_rev (text : String) : String := lock_rev_for "atproto_web" text

/// Read a lock file and answer its monad rev, or `""` when it cannot be read.
pub def lock_monad_rev_at (path : Path) : IO String := do {
    let r <- IO.read_file path;
    match r {
        Result.err _ => IO.pure "",
        Result.ok text => IO.pure (lock_monad_rev text),
    }
}

// ─── Tests ──────────────────────────────────────────────────────────────
//
// These are pure `Bool`-returning defs, as `#[test]` requires; the IO reader
// above is exercised end to end by the `lock-rev` script itself.

def lock_fixture : String :=
    "version = 1\n\n[[mote]]\nname = \"atproto_web\"\ngit_ref = \"branch:main\"\ngit_commit = \"aaa111\"\nchecksum = \"sha256:00\"\n\n[[mote]]\nname = \"web_wasm\"\ngit_ref = \"branch:main\"\ngit_commit = \"bbb222\"\nchecksum = \"sha256:01\"\n\n[[mote]]\nname = \"web_wasm\"\ngit_commit = \"ccc333\"\n"

#[test]
def test_entries_are_found_in_order : Bool :=
    match (lock_entries lock_fixture) {
        List.cons a rest =>
            (a.name == "atproto_web") && (a.commit == "aaa111")
                && match rest {
                    List.cons b rest2 =>
                        (b.name == "web_wasm") && (b.commit == "bbb222")
                            && match rest2 {
                                List.cons c rest3 =>
                                    (c.name == "web_wasm") && (c.commit == "ccc333") && List.is_empty rest3,
                                _ => false,
                            },
                    _ => false,
                },
        _ => false,
    }

#[test]
def test_monad_rev_is_the_first_web_wasm : Bool :=
    // A repeated name answers the FIRST entry, as the shell's `exit` did: it
    // printed and stopped.
    (lock_monad_rev lock_fixture) == "bbb222"

#[test]
def test_atproto_rev : Bool :=
    (lock_atproto_rev lock_fixture) == "aaa111"

#[test]
def test_missing_mote_is_empty : Bool :=
    (lock_rev_for "no_such_mote" lock_fixture) == ""

#[test]
def test_a_lock_with_no_entries : Bool :=
    (lock_monad_rev "version = 1\n") == ""

#[test]
def test_an_entry_with_no_commit_is_skipped : Bool :=
    (lock_monad_rev "[[mote]]\nname = \"web_wasm\"\n") == ""

#[test]
def test_a_commit_does_not_leak_into_the_next_section : Bool :=
    // The awk reset `name` on every `name = "..."` line, so a section that has
    // no commit of its own does not inherit the previous one.
    let text : String := "[[mote]]\nname = \"web_wasm\"\ngit_commit = \"aaa111\"\n\n[[mote]]\nname = \"other\"\n" in
    (lock_rev_for "other" text) == ""

#[test]
def test_the_first_commit_in_a_section_wins : Bool :=
    let text : String := "[[mote]]\nname = \"web_wasm\"\ngit_commit = \"first\"\ngit_commit = \"second\"\n" in
    (lock_monad_rev text) == "first"

#[test]
def test_an_unterminated_quote_is_skipped : Bool :=
    // A line with no closing quote is malformed, not a value missing its last
    // character: `String.slice` clamps, so an unchecked strip would answer
    // "ab" here and this script would build against a truncated commit.
    let text : String := "[[mote]]\nname = \"web_wasm\"\ngit_commit = \"abc\n" in
    (lock_monad_rev text) == ""

#[test]
def test_indented_lines_still_parse : Bool :=
    let text : String := "[[mote]]\n  name = \"web_wasm\"\n  git_commit = \"abc\"\n" in
    (lock_monad_rev text) == "abc"

#[test]
def test_a_whole_line_value : Bool :=
    (line_value "name" "name = \"web_wasm\"") == Option.some "web_wasm"

#[test]
def test_a_bare_key_is_not_a_value : Bool :=
    (line_value "name" "name") == (Option.none : Option String)
