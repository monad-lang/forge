// The apps a web build can produce.
//
// Three apps, one row each. `web-build.sh` had this as a `case` statement; it
// is a table here so `web-serve`, `web-smoke` and `serve-online` all name the
// same facts and a typo is a compile error rather than a runtime `exit 2`.

/// One web app: where its mote lives, what its wasm bin is called, and which
/// directory holds its page and assets.
pub struct App {
    /// The name on the command line: `demo`, `mo-venture`, `studio`.
    name : String,
    /// The mote directory, relative to the checkout root.
    mote : String,
    /// The `[[bin]]` name to build for `wasm32-unknown-unknown`.
    bin : String,
    /// The page directory, relative to the checkout root, copied into the
    /// output after the wasm and loader are written.
    page : String,
}

instance Copy App {
    def copy (a : App) : Pair App App := Pair.pair a a
}

/// The forge demo: a spinning cube hierarchy over a checkered floor.
pub def app_demo : App :=
    { name := "demo", mote := "motes/forge-app-web", bin := "forge-app-web",
      page := "web" : App }

/// Mo Venture, the example game. The game itself (`games/mo-venture`) is a
/// native mote; its browser bin lives in `games/mo-venture-web`.
pub def app_mo_venture : App :=
    { name := "mo-venture", mote := "games/mo-venture-web", bin := "mo-venture-web",
      page := "games/mo-venture/web" : App }

/// Forge Studio, the glTF viewer/editor.
pub def app_studio : App :=
    { name := "studio", mote := "motes/forge-studio", bin := "forge-studio-web",
      page := "motes/forge-studio/web" : App }

/// Every app, in the order help text lists them.
pub def all_apps : List App :=
    List.cons app_demo (List.cons app_mo_venture (List.cons app_studio List.empty))

/// The app called `name`, or `none`.
#[terminating]
def app_in (apps : List App) (name : String) : Option App :=
    match apps {
        List.empty => Option.none,
        List.cons a rest => if String.beq a.name name then Option.some a else app_in rest name,
    }

/// The app called `name`; `demo` (the shell's `"${1:-demo}"` default) when the
/// name is empty.
pub def app_of (name : String) : Option App :=
    app_in all_apps (if String.is_empty name then "demo" else name)

/// The app names, for a usage line: `demo, mo-venture, studio`.
#[terminating]
def app_names_in (apps : List App) : String :=
    match apps {
        List.empty => "",
        List.cons a rest =>
            match rest {
                List.empty => a.name,
                List.cons _ _ => String.concat a.name (String.concat ", " (app_names_in rest)),
            },
    }

pub def app_names : String := app_names_in all_apps

// ─── Tests ──────────────────────────────────────────────────────────────
//
// Each test rebinds the arm's payload to a typed `let` before reading three
// fields: a `match`-bound value stays affine even when its type is `Copy`
// (PLAN.md gap G3).

#[test]
def test_demo_is_the_default : Bool :=
    match (app_of "") {
        Option.some a =>
            let d : App := a in
            d.name == "demo" && d.bin == "forge-app-web" && d.page == "web",
        Option.none => false,
    }

#[test]
def test_a_game_names_its_own_mote : Bool :=
    match (app_of "mo-venture") {
        Option.some a =>
            let g : App := a in
            g.mote == "games/mo-venture-web" && g.bin == "mo-venture-web"
                && g.page == "games/mo-venture/web",
        Option.none => false,
    }

#[test]
def test_studio_names_its_own_mote : Bool :=
    match (app_of "studio") {
        Option.some a =>
            let s : App := a in
            s.mote == "motes/forge-studio" && s.bin == "forge-studio-web",
        Option.none => false,
    }

#[test]
def test_an_unknown_app_is_none : Bool :=
    match (app_of "nope") { Option.some _ => false, Option.none => true }

#[test]
def test_the_names_are_listed : Bool :=
    app_names == "demo, mo-venture, studio"
