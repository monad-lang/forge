// The broker's observability: one structured logger for requests and
// rejections.
//
// Lines are JSON (`log::logger`'s `json_lines`), so a deployment can ship
// them to a collector without a parser. The level comes from
// `FORGE_LOG_LEVEL` (trace/debug/info/warn/error, default info).
//
// What is NEVER logged: cookies, `Authorization`/`DPoP` headers, access
// tokens, WS tickets or CSRF values. A rejection logs the route, the stable
// error code and a short reason (which check failed), not the credential.

use std::io {IO.get_env}
use init::copy {Copy}
use log::level {LogLevel}
use log::logger {
    LogFormat, Logger, Logger.stderr, Logger.with_sink, Logger.with_format, Logger.with_field,
    Logger.info, Logger.warn, Logger.error
}
use http::types {Method}

/// `web.log` does not declare `Copy`; every field is immutable/shared, and an
/// identity copy is what lets `AppState` keep its identity `Copy`.
pub instance Copy Logger {
    def copy (l : Logger) : Pair Logger Logger := Pair.pair l l
}

/// A logger that discards everything below `error`, for tests.
pub def obs_quiet : Logger :=
    Logger.with_sink LogLevel.error (fn (_line : String) => IO.pure unit)

/// Parse a level name; unknown names fall back to `info`.
pub def obs_level (s : String) : LogLevel :=
    if s == "trace" then LogLevel.trace
    else if s == "debug" then LogLevel.debug
    else if s == "warn" then LogLevel.warn
    else if s == "error" then LogLevel.error
    else LogLevel.info

/// The process logger: stderr, JSON lines, level from `FORGE_LOG_LEVEL`.
pub def obs_logger : IO Logger := do {
    let v <- IO.get_env "FORGE_LOG_LEVEL";
    let level : LogLevel :=
        match v {
            Option.some s => obs_level s,
            Option.none => LogLevel.info
        };
    IO.pure (Logger.with_format (Logger.stderr level) LogFormat.json_lines)
}

pub def obs_method_name (m : Method) : String :=
    match m {
        Method.GET => "GET",
        Method.HEAD => "HEAD",
        Method.POST => "POST",
        Method.PUT => "PUT",
        Method.DELETE => "DELETE",
        Method.CONNECT => "CONNECT",
        Method.OPTIONS => "OPTIONS",
        Method.TRACE => "TRACE",
        Method.PATCH => "PATCH"
    }

/// One request line: method, path, status and elapsed milliseconds. 5xx is
/// `error`, 4xx `warn`, everything else `info`.
pub def obs_request (l : Logger) (m : Method) (path : String) (status : U16) (ms : I64) : IO Unit := do {
    let l1 : Logger := Logger.with_field l "method" (obs_method_name m);
    let l2 : Logger := Logger.with_field l1 "path" path;
    let l3 : Logger := Logger.with_field l2 "status" (U16.to_string status);
    let line : Logger := Logger.with_field l3 "ms" (I64.to_string ms);
    if U16.gt status 499u16 then Logger.error line "request"
    else if U16.gt status 399u16 then Logger.warn line "request"
    else Logger.info line "request"
}

/// Why a request was refused: route, stable code, and a short reason. The
/// reason names the failed check, never a credential.
pub def obs_reject (l : Logger) (route : String) (code : String) (reason : String) : IO Unit := do {
    let l1 : Logger := Logger.with_field l "event" "request.rejected";
    let l2 : Logger := Logger.with_field l1 "route" route;
    let l3 : Logger := Logger.with_field l2 "code" code;
    let line : Logger := Logger.with_field l3 "reason" reason;
    Logger.warn line "request rejected"
}
