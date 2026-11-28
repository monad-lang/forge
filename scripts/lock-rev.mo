// `lock-rev`: print a mote's pinned commit out of mote.lock.
//
//   monad script lock-rev                  # web_wasm's commit (the monad pin)
//   monad script lock-rev atproto_web      # the atproto-monad pin
//   monad script lock-rev -- web_wasm      # same, with an explicit `--`
//
// The lock holds entries from more than one repository, so the mote is named
// rather than "the first git_commit line" being read. Exit 1 with a message on
// stderr when the lock has no such mote -- the shell version's own convention
// (empty output), made explicit.

use std::path {Path}
use forge_scripts::args {first_arg_or}
use forge_scripts::lock {lock_rev_for}
use forge_scripts::repo {repo_root_or, say_err}

/// `rev`'s answer for `want`, with the empty case reported as a miss.
pub def lock_rev_report (want : String) (rev : String) : IO I64 :=
    if String.is_empty rev then do {
        let _ <- say_err (String.concat_list ["lock-rev: no '", want, "' entry in mote.lock"]);
        IO.pure 1
    }
    else do {
        IO.println rev;
        IO.pure 0
    }

pub def lock_rev_read (want : String) (root : String) : IO I64 := do {
    let path : String := String.concat root "/mote.lock";
    let r <- IO.read_file (Path.unsafe path);
    match (r) {
        Result.err _ => do {
            let _ <- say_err (String.concat "lock-rev: cannot read " path);
            IO.pure 1
        },
        Result.ok text => lock_rev_report want (lock_rev_for want text),
    }
}

def lock_rev_main (args : List String) : IO I64 := do {
    let want : String := first_arg_or "web_wasm" args;
    let root <- repo_root_or "lock-rev";
    match (root) {
        Option.none => IO.pure 1,
        Option.some r => lock_rev_read want r,
    }
}

def main (args : List String) : IO I64 := lock_rev_main args
