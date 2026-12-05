// The one argv helper the clap specs still share.
//
// Every entry point parses its own command line with `clap` now (`scripts/
// *.mo`); `web-smoke` alone needs the "does this selection name that step"
// rule, kept here so its per-step gating and its "did this select anything?"
// check cannot drift apart.

/// Does the selection `only` pick `name`? The sentinel `all` picks everything.
pub def selects (only : String) (name : String) : Bool :=
    String.beq only "all" || String.beq only name

// ─── Tests ──────────────────────────────────────────────────────────────

#[test]
def test_all_selects_every_name : Bool :=
    selects "all" "demo" && selects "all" "coop"

#[test]
def test_a_named_selection_is_exact : Bool :=
    selects "demo" "demo" && Bool.not (selects "demo" "studio")
