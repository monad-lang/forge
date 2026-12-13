// forge-app: what the start screen does for each sign-in provider. Native
// and tested; `web.mo` and `online.mo` carry it out.
//
// The broker (`services/forge-online`) has exactly two ways in:
//
//   - `dev`: `GET /auth/dev?name=...` signs in and redirects back to `/`
//     (only when the broker runs with `FORGE_ONLINE_DEV=1`);
//   - `atproto`: the BROWSER runs the OAuth flow against the player's own
//     server (`atproto_web`'s step machine: PAR, the redirect, the token
//     exchange with a DPoP key held in IndexedDB), then proves the token to
//     the broker: `POST /api/atproto/session` with `Authorization: DPoP` and
//     a `DPoP` proof for that URL (`exchange_claims`).
//
// There is no `/auth/<provider>/start` route. Sending atproto there was the
// v5 regression this module fixes. Discord and Steam are advertised by the
// contract but not implemented by the broker, so they are not offered.

use forge_online::api {path_dev_auth, path_atproto_session}
use atproto_oauth::dpop {Atp.DpopClaims, Atp.htu, Atp.dpop_ath}

/// What pressing a provider's button does.
pub type SignIn {
    /// Ask for a handle, then run the browser OAuth flow.
    sign_in_atproto,
    /// Navigate to this same-origin path.
    sign_in_go (path : String),
    /// Not offered.
    sign_in_none
}

/// The action for provider `p`. `dev_name` is the name the dev provider
/// signs in as.
pub def sign_in_action (p : String) (dev_name : String) : SignIn :=
    if p == "atproto" then SignIn.sign_in_atproto
    else if p == "dev" then
        SignIn.sign_in_go (String.concat path_dev_auth
            (if String.is_empty dev_name then "" else String.concat "?name=" (url_safe dev_name)))
    else SignIn.sign_in_none

pub def sign_in_is_offered (p : String) : Bool := p == "atproto" || p == "dev"

/// The providers worth a button, in the broker's order.
#[terminating]
pub def offered_providers (ps : List String) : List String :=
    match ps {
        List.empty => List.empty,
        List.cons p rest => if sign_in_is_offered p then List.cons p (offered_providers rest) else offered_providers rest
    }

/// Keep letters, digits, `-`, `_` and `.` (a dev name goes into a query).
#[terminating]
def url_safe_go (bs : List U8) (acc : List U8) : List U8 :=
    match bs {
        List.empty => List.reverse acc,
        List.cons b rest =>
            let c : I64 := U8.to_i64 b in
            let ok : Bool := (c >= 48 && c <= 57) || (c >= 65 && c <= 90) || (c >= 97 && c <= 122)
                || c == 45 || c == 95 || c == 46 in
            url_safe_go rest (if ok then List.cons b acc else acc)
    }

pub def url_safe (s : String) : String := String.from_list (url_safe_go (String.to_list s) List.empty)

/// The broker's session-exchange URL on `origin`.
pub def exchange_url (origin : String) : String := String.concat origin path_atproto_session

/// The DPoP claims proving `token` to the broker at `url`: this exact
/// request (`POST` + `htu`), fresh (`iat`, seconds), single-use (`jti`) and
/// bound to the token (`ath`). The broker checks exactly these
/// (`atproto_verify.mo`).
pub def exchange_claims (url : String) (token : String) (client_id : String) (iat : I64) (jti : String) : Atp.DpopClaims :=
    { htm := "POST", htu := Atp.htu url, iat := iat, jti := jti, iss := client_id,
      nonce := Option.none, ath := Option.some (Atp.dpop_ath token) : Atp.DpopClaims }

/// Does this page load carry an OAuth callback (`?code=...&state=...`)?
pub def is_callback (code : Option String) (state : Option String) : Bool :=
    match code {
        Option.none => false,
        Option.some c =>
            match state {
                Option.none => false,
                Option.some s => Bool.not (String.is_empty c) && Bool.not (String.is_empty s)
            }
    }

// ── Tests ───────────────────────────────────────────────────────────

#[test]
def test_atproto_runs_in_the_browser : Bool :=
    match sign_in_action "atproto" "" {
        SignIn.sign_in_atproto => true,
        SignIn.sign_in_go _ => false,
        SignIn.sign_in_none => false
    }

/// The dev route is `/auth/dev` (v5 sent it to `/auth/dev/start`, a 404).
#[test]
def test_dev_goes_to_the_dev_route : Bool :=
    match sign_in_action "dev" "Mo Tester!" {
        SignIn.sign_in_go p => p == "/auth/dev?name=MoTester",
        SignIn.sign_in_atproto => false,
        SignIn.sign_in_none => false
    }

#[test]
def test_unimplemented_providers_are_not_offered : Bool :=
    offered_providers ["discord", "atproto", "steam", "dev"] == ["atproto", "dev"]

#[test]
def test_exchange_claims_bind_the_request_and_token : Bool :=
    let c : Atp.DpopClaims := exchange_claims (exchange_url "http://127.0.0.1:8080") "tok" "cid" 100 "j1" in
    c.htm == "POST" && c.htu == Atp.htu "http://127.0.0.1:8080/api/atproto/session"
        && c.ath == Option.some (Atp.dpop_ath "tok") && c.iss == "cid" && c.iat == 100

#[test]
def test_callback_needs_code_and_state : Bool :=
    is_callback (Option.some "c") (Option.some "s")
        && Bool.not (is_callback (Option.some "c") Option.none)
        && Bool.not (is_callback Option.none (Option.some "s"))
        && Bool.not (is_callback (Option.some "") (Option.some "s"))

// ── Developer tools ─────────────────────────────────────────────────

/// The autopilot (AUTO, `P`) is a developer tool: offered only on a page
/// served from this machine.
pub def autopilot_allowed (origin : String) : Bool :=
    String.starts_with "http://localhost" origin || String.starts_with "http://127.0.0.1" origin
        || String.starts_with "http://[::1]" origin

#[test]
def test_autopilot_only_on_this_machine : Bool :=
    autopilot_allowed "http://127.0.0.1:8080" && autopilot_allowed "http://localhost:8080"
        && Bool.not (autopilot_allowed "https://mo-venture.example") && Bool.not (autopilot_allowed "http://192.168.1.4:8080")
