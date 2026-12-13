// forge-app's browser-side atproto sign-in (web-only; `web.mo` drives it).
//
// Two machines, both stepped once per frame and never looped (a WebCrypto
// op or a fetch resolves between frames):
//
//   1. `atproto_web`'s login (`Atp.begin_sign_in`, `Atp.step`,
//      `Atp.finish_auth`): resolve the handle, PAR, redirect to the player's
//      server; back on the page with `?code&state`, exchange the code for a
//      DPoP-bound token whose key stays in IndexedDB.
//   2. The broker exchange (`Xchg`, below): load that key, sign a DPoP proof
//      for `POST /api/atproto/session` bound to the access token
//      (`lib::signin::exchange_claims`), and send it. The broker answers with
//      a forge session cookie and the `Whoami`.

use web_wasm::window {Window.origin, Window.search_param, Window.replace}
use web_wasm::crypto {Crypto.random_bytes, Crypto.poll, Crypto.result_hex, Crypto.op_key, WebCrypto.sign_begin}
use web_wasm::keystore {KeyStore.get_begin}
use web_wasm::fetch {Fetch.begin_with}
use web_wasm::clock {Clock.now_ms}
use web_wasm::types {CryptoOp, WebKey, RequestId}
use std::bytebuf {ByteBuf, ByteBuf.of_string}
use std::hex {Hex.decode}
use std::base64 {B64Url.encode}
use init::copy {Copy}
use atproto_common::jws {Atp.assemble}
use atproto_oauth::client_metadata {Atp.ClientConfig}
use atproto_oauth::oauth {Atp.Session}
use atproto_oauth::dpop {Atp.DpopClaims, Atp.dpop_signing_input}
use atproto_web::machine {Atp.State, Atp.Outcome, Atp.Done, Atp.busy, Atp.blank, Atp.fresh}
use atproto_web::web {Atp.begin_sign_in, Atp.step, Atp.finish_auth, Atp.client_for}
use lib::signin {exchange_url, exchange_claims, is_callback}

/// The page's atproto client: scope and name from the broker's
/// `/api/providers`, storage under `forge`.
pub def online_config (name : String) (scope : String) : Atp.ClientConfig :=
    { name := (if String.is_empty name then "Forge" else name),
      scope := (if String.is_empty scope then "atproto" else scope),
      storage_prefix := "forge" : Atp.ClientConfig }

/// One login step's result, for the model to fold in.
pub struct AtpTurn {
    state : Atp.State,
    outcome : Atp.Outcome
}

pub instance Copy AtpTurn {
    def copy (t : AtpTurn) : Pair AtpTurn AtpTurn := Pair.pair t t
}

def turn_of (p : Pair Atp.State Atp.Outcome) : AtpTurn :=
    match p { Pair.pair s o => { state := s, outcome := o : AtpTurn } }

pub def online_begin (cfg : Atp.ClientConfig) (handle : String) : IO AtpTurn := do {
    let p <- Atp.begin_sign_in cfg handle;
    IO.pure (turn_of p)
}

pub def online_step (st : Atp.State) : IO AtpTurn := do {
    let p <- Atp.step st;
    IO.pure (turn_of p)
}

/// At mount: is this the OAuth callback? Then finish the login.
pub def online_finish_if_callback (cfg : Atp.ClientConfig) : IO (Option AtpTurn) := do {
    let code <- Window.search_param "code";
    let state <- Window.search_param "state";
    if Bool.not (is_callback code state) then IO.pure Option.none
    else do {
        let p <- Atp.finish_auth cfg;
        IO.pure (Option.some (turn_of p))
    }
}

pub def online_busy (st : Atp.State) : Bool := Atp.busy st

pub def online_idle : Atp.State := Atp.blank

/// Drop `?code&state` from the address bar (back to `/`).
pub def online_clean_url : IO Unit := do {
    let origin <- Window.origin;
    Window.replace (String.concat origin "/")
}

// ── The broker exchange ─────────────────────────────────────────────

/// Where the exchange is. `stage`: 0 idle, 1 loading the key, 2 signing,
/// 3 sent (`request` is the fetch to hand to the page's fetch poller),
/// 9 failed (`note` says why).
pub struct Xchg {
    stage : I64,
    op : Option CryptoOp,
    input : String,
    session : Option Atp.Session,
    request : Option RequestId,
    note : String
}

pub instance Copy Xchg {
    def copy (x : Xchg) : Pair Xchg Xchg := Pair.pair x x
}

pub def xchg_idle : Xchg :=
    { stage := 0, op := Option.none, input := "", session := Option.none, request := Option.none, note := "" : Xchg }

pub def xchg_stage (x : Xchg) : I64 := x.stage

pub def xchg_request (x : Xchg) : Option RequestId := x.request

pub def xchg_note (x : Xchg) : String := x.note

def xchg_fail (msg : String) : Xchg :=
    { stage := 9, op := Option.none, input := "", session := Option.none, request := Option.none, note := msg : Xchg }

/// Start: load the session's DPoP key (slot = the DID).
pub def xchg_begin (s : Atp.Session) : IO Xchg := do {
    let op <- KeyStore.get_begin s.did;
    IO.pure { stage := 1, op := Option.some op, input := "", session := Option.some s, request := Option.none, note := "" : Xchg }
}

/// One step of the exchange.
pub def xchg_step (x : Xchg) : IO Xchg :=
    match x.op {
        Option.none => IO.pure (xchg_fail "internal error: nothing to wait on"),
        Option.some op0 => do {
            let op : CryptoOp := op0;
            let state <- Crypto.poll op;
            if state == 0i64 then IO.pure x
            else if x.stage == 1 then key_loaded x op state
            else if x.stage == 2 then signed x op state
            else IO.pure x
        }
    }

def key_loaded (x : Xchg) (op : CryptoOp) (state : I64) : IO Xchg :=
    if state == 3i64 then IO.pure (xchg_fail "This browser no longer has the sign-in key. Sign in again.")
    else if Bool.not (state == 1i64) then IO.pure (xchg_fail "The browser refused to read the sign-in key")
    else
        match x.session {
            Option.none => IO.pure (xchg_fail "internal error: no session"),
            Option.some s0 => do {
                let s : Atp.Session := s0;
                let k <- Crypto.op_key op;
                let origin <- Window.origin;
                let now <- Clock.now_ms;
                let rnd <- Crypto.random_bytes 16i64;
                match rnd {
                    Result.err _ => IO.pure (xchg_fail "This browser refused to generate secure random values"),
                    Result.ok bytes => do {
                        let claims : Atp.DpopClaims :=
                            exchange_claims (exchange_url origin) s.access_token s.client_id (I64.div now 1000i64) (B64Url.encode bytes);
                        let input : String := Atp.dpop_signing_input s.jwk claims;
                        sign_input x k input
                    },
                }
            },
        }

def sign_input (x : Xchg) (k : WebKey) (input : String) : IO Xchg := do {
    // The buffer is handed to the host for the sign op; it is a few hundred
    // bytes once per sign-in, so it is not freed here (freeing would need the
    // affine handle twice).
    let buf <- ByteBuf.of_string input;
    let op <- WebCrypto.sign_begin k buf;
    IO.pure { x with stage := 2, op := Option.some op, input := input }
}

def signed (x : Xchg) (op : CryptoOp) (state : I64) : IO Xchg :=
    if Bool.not (state == 1i64) then IO.pure (xchg_fail "The browser could not sign the request")
    else do {
        let sig_hex <- Crypto.result_hex op;
        match Hex.decode sig_hex {
            Result.err _ => IO.pure (xchg_fail "The browser produced an unreadable signature"),
            Result.ok sig =>
                match Atp.assemble x.input sig {
                    Result.err e => IO.pure (xchg_fail e),
                    Result.ok proof => send x proof,
                },
        }
    }

def send (x : Xchg) (proof : String) : IO Xchg :=
    match x.session {
        Option.none => IO.pure (xchg_fail "internal error: no session"),
        Option.some s => do {
            let origin <- Window.origin;
            let req <- Fetch.begin_with (exchange_url origin) 1i64 ""
                [Pair.pair "Authorization" (String.concat "DPoP " s.access_token), Pair.pair "DPoP" proof];
            IO.pure { x with stage := 3, op := Option.none, request := Option.some req }
        },
    }

// ── What a login step means for the page ────────────────────────────

/// A login step, reduced to what the page acts on.
pub type AtpNext {
    next_wait,
    next_redirect (url : String),
    next_signed_in (session : Atp.Session),
    next_note (message : String)
}

pub def atp_next (o : Atp.Outcome) : AtpNext :=
    match o {
        Atp.Outcome.adk_out_pending => AtpNext.next_wait,
        Atp.Outcome.adk_out_redirect url => AtpNext.next_redirect url,
        Atp.Outcome.adk_out_failed msg => AtpNext.next_note msg,
        Atp.Outcome.adk_out_done d =>
            match d {
                Atp.Done.adk_done_signed_in s => AtpNext.next_signed_in s,
                Atp.Done.adk_done_notice msg => AtpNext.next_note msg,
                Atp.Done.adk_done_expired msg => AtpNext.next_note msg,
                _ => AtpNext.next_wait
            }
    }

pub def turn_state (t : AtpTurn) : Atp.State := t.state

pub def turn_next (t : AtpTurn) : AtpNext := atp_next t.outcome
