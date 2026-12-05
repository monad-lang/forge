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
use clap::spec {
    Cli.CommandSpec, Cli.command, Cli.with_args, Cli.positional, Cli.positional_optional,
    Cli.flag, Cli.flag_set, Cli.Parsed, Cli.positional_value, Cli.command_name
}
use clap::parse {Cli.run}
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

def lock_rev_run (want : String) : IO I64 := do {
    let root <- repo_root_or "lock-rev";
    match (root) {
        Option.none => IO.pure 1,
        Option.some r => lock_rev_read want r,
    }
}

def lock_rev_spec : Cli.CommandSpec :=
    Cli.with_args
        [Cli.positional_optional "mote" "web_wasm (default) or an atproto mote"]
        (Cli.command "lock-rev" "Print a mote's pinned commit from mote.lock")

def lock_rev_decode (p : Cli.Parsed) : Result String String :=
    match Cli.positional_value 0i64 p {
        Option.some a => Result.ok a,
        Option.none => Result.ok "web_wasm"
    }

def main (args : List String) : IO I64 :=
    Cli.run lock_rev_spec args lock_rev_decode lock_rev_run
