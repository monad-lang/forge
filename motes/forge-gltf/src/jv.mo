// forge-gltf: a small JSON value, reader and writer that keep numbers exact.
//
// glTF is JSON full of decimals (transforms, colours, accessor bounds).
// The `json` mote's reader turns `1.5` into the integer 1 without an error,
// so this mote reads numbers itself: a number's lexeme goes through std's
// correctly rounded `Parse.f64`. Objects keep their members in order (a
// list of pairs), which is also the order the writer emits.
//
// The reader is strict about structure and lenient about nothing else: any
// malformed input is `Result.err` with the byte offset, never a guess.

use std::derive {}
use std::list {List.all}
use std::parse {Parse.f64}
use init::copy {Copy}

/// A JSON value.
pub type Jv {
    jnull,
    jbool (b : Bool),
    jnum (n : F64),
    jstr (s : String),
    jarr (xs : List Jv),
    jobj (kv : List (Pair String Jv))
}

pub instance Copy Jv {
    def copy (j : Jv) : Pair Jv Jv := Pair.pair j j
}

// ── Building ────────────────────────────────────────────────────────

pub def jv_num (x : F64) : Jv := Jv.jnum x

pub def jv_int (n : I64) : Jv := Jv.jnum (I64.to_f64 n)

pub def jv_str (s : String) : Jv := Jv.jstr s

pub def jv_bool (b : Bool) : Jv := Jv.jbool b

pub def jv_arr (xs : List Jv) : Jv := Jv.jarr xs

pub def jv_obj (kv : List (Pair String Jv)) : Jv := Jv.jobj kv

pub def jv_nums (xs : List F64) : Jv := Jv.jarr (List.map (fn (x : F64) => Jv.jnum x) xs)

pub def jv_ints (xs : List I64) : Jv := Jv.jarr (List.map (fn (n : I64) => Jv.jnum (I64.to_f64 n)) xs)

pub def kv (k : String) (v : Jv) : Pair String Jv := Pair.pair k v

// ── Rewriting members ────────────────────────────────────────────────

#[terminating]
def put_go (kvs : List (Pair String Jv)) (k : String) (v : Jv) (found : Bool)
    (acc : List (Pair String Jv)) : List (Pair String Jv) :=
    match kvs {
        List.empty =>
            if found
            then List.reverse acc
            else List.reverse (List.cons (Pair.pair k v) acc),
        List.cons p rest =>
            match p {
                Pair.pair key old =>
                    let key2 : String := key in
                    if key2 == k
                    then put_go rest k v true (List.cons (Pair.pair k v) acc)
                    else put_go rest k v found (List.cons (Pair.pair key2 old) acc)
            }
    }

/// `j` with member `k` replaced, or appended when absent. Other values pass
/// through unchanged; member order is preserved.
pub def jv_put (j : Jv) (k : String) (v : Jv) : Jv :=
    match (j) {
        Jv.jobj kvs => Jv.jobj (put_go kvs k v false List.empty),
        _ => j
    }

#[terminating]
def drop_go (kvs : List (Pair String Jv)) (k : String) (acc : List (Pair String Jv))
    : List (Pair String Jv) :=
    match kvs {
        List.empty => List.reverse acc,
        List.cons p rest =>
            match p {
                Pair.pair key old =>
                    let key2 : String := key in
                    if key2 == k
                    then drop_go rest k acc
                    else drop_go rest k (List.cons (Pair.pair key2 old) acc)
            }
    }

/// `j` without member `k`; other values pass through unchanged.
pub def jv_drop (j : Jv) (k : String) : Jv :=
    match (j) {
        Jv.jobj kvs => Jv.jobj (drop_go kvs k List.empty),
        _ => j
    }

// ── Reading members ─────────────────────────────────────────────────

#[terminating]
def get_go (kvs : List (Pair String Jv)) (k : String) : Option Jv :=
    match kvs {
        List.empty => Option.none,
        List.cons p rest =>
            match p {
                Pair.pair key v => if key == k then Option.some v else get_go rest k
            }
    }

/// Member `k` of an object (none for a missing member or a non-object).
pub def jv_get (j : Jv) (k : String) : Option Jv :=
    match j {
        Jv.jobj kvs => get_go kvs k,
        _ => Option.none
    }

/// The members of an object (empty for anything else).
pub def jv_members (j : Jv) : List (Pair String Jv) :=
    match j {
        Jv.jobj kvs => kvs,
        _ => List.empty
    }

pub def jv_items (j : Jv) : List Jv :=
    match j {
        Jv.jarr xs => xs,
        _ => List.empty
    }

pub def jv_as_num (j : Jv) : Option F64 :=
    match j {
        Jv.jnum n => Option.some n,
        _ => Option.none
    }

pub def jv_as_str (j : Jv) : Option String :=
    match j {
        Jv.jstr s => Option.some s,
        _ => Option.none
    }

pub def jv_as_bool (j : Jv) : Option Bool :=
    match j {
        Jv.jbool b => Option.some b,
        _ => Option.none
    }

/// Member `k` as a number, or `d`.
pub def jv_num_or (j : Jv) (k : String) (d : F64) : F64 :=
    match jv_get j k {
        Option.some v => match jv_as_num v { Option.some n => n, Option.none => d },
        Option.none => d
    }

/// Member `k` as an integer (truncated), or `d`.
pub def jv_int_or (j : Jv) (k : String) (d : I64) : I64 :=
    match jv_get j k {
        Option.some v => match jv_as_num v { Option.some n => F64.to_i64 n, Option.none => d },
        Option.none => d
    }

pub def jv_str_or (j : Jv) (k : String) (d : String) : String :=
    match jv_get j k {
        Option.some v => match jv_as_str v { Option.some s => s, Option.none => d },
        Option.none => d
    }

pub def jv_bool_or (j : Jv) (k : String) (d : Bool) : Bool :=
    match jv_get j k {
        Option.some v => match jv_as_bool v { Option.some b => b, Option.none => d },
        Option.none => d
    }

/// Member `k` as a list of numbers (non-numbers skipped; none: empty).
pub def jv_nums_of (j : Jv) (k : String) : List F64 :=
    match jv_get j k {
        Option.some v => nums_go (jv_items v),
        Option.none => List.empty
    }

#[terminating]
def nums_go (xs : List Jv) : List F64 :=
    match xs {
        List.empty => List.empty,
        List.cons x rest =>
            match jv_as_num x {
                Option.some n => List.cons n (nums_go rest),
                Option.none => nums_go rest
            }
    }

/// Member `k`'s array (empty when absent).
pub def jv_list_of (j : Jv) (k : String) : List Jv :=
    match jv_get j k {
        Option.some v => jv_items v,
        Option.none => List.empty
    }

// ── Writing ─────────────────────────────────────────────────────────

/// A number as JSON text: integers without a fraction, everything else by
/// `F64.to_string`; NaN and infinities (which JSON cannot carry) as 0.
pub def jv_number_text (x : F64) : String :=
    // `x - x` is NaN for NaN and both infinities.
    if Bool.not (x - x == 0.0) then "0"
    else
        let t : I64 := F64.to_i64 x in
        if I64.to_f64 t == x && t < 1000000000000000 && t > 0 - 1000000000000000
        then I64.to_string t
        else F64.to_string x

def hex_digit (n : I64) : String :=
    String.slice "0123456789abcdef" n 1

/// `s` as a JSON string literal.
pub def jv_quote (s : String) : String :=
    String.concat "\"" (String.concat (String.concat_list (List.reverse (escape_go (String.to_list s) List.empty))) "\"")

/// Pieces in REVERSE; one tail call, so a 50 KB string loops instead of
/// recursing (the wasm stack is small).
#[terminating]
def escape_go (bs : List U8) (acc : List String) : List String :=
    match bs {
        List.empty => acc,
        List.cons b rest =>
            let c : I64 := U8.to_i64 b in
            let piece : String :=
                if c == 34 then "\\\""
                else if c == 92 then "\\\\"
                else if c == 10 then "\\n"
                else if c == 13 then "\\r"
                else if c == 9 then "\\t"
                else if c < 32 then String.concat "\\u00" (String.concat (hex_digit (I64.div c 16)) (hex_digit (I64.rem c 16)))
                else String.from_list [b] in
            escape_go rest (List.cons piece acc)
    }

/// Append `j`'s text to `acc` (pieces in REVERSE order, flipped once).
#[terminating]
def write_go (j : Jv) (acc : List String) : List String :=
    match j {
        Jv.jnull => List.cons "null" acc,
        Jv.jbool b => List.cons (if b then "true" else "false") acc,
        Jv.jnum n => List.cons (jv_number_text n) acc,
        Jv.jstr s => List.cons (jv_quote s) acc,
        Jv.jarr xs => List.cons "]" (write_items xs (List.cons "[" acc) true),
        Jv.jobj kvs => List.cons "}" (write_members kvs (List.cons "{" acc) true)
    }

#[terminating]
def write_items (xs : List Jv) (acc : List String) (first : Bool) : List String :=
    match xs {
        List.empty => acc,
        List.cons x rest =>
            let a1 : List String := if first then acc else List.cons "," acc in
            write_items rest (write_go x a1) false
    }

#[terminating]
def write_members (kvs : List (Pair String Jv)) (acc : List String) (first : Bool) : List String :=
    match kvs {
        List.empty => acc,
        List.cons p rest =>
            match p {
                Pair.pair k v =>
                    let a1 : List String := if first then acc else List.cons "," acc in
                    let a2 : List String := List.cons ":" (List.cons (jv_quote k) a1) in
                    write_members rest (write_go v a2) false
            }
    }

/// `j` as compact JSON text.
pub def jv_write (j : Jv) : String := String.concat_list (List.reverse (write_go j List.empty))

// ── Reading ─────────────────────────────────────────────────────────

/// A parse step: the value and the offset just past it, or an error.
instance Copy StrStep {
    def copy (s : StrStep) : Pair StrStep StrStep := Pair.pair s s
}

pub struct JvStep {
    v : Jv,
    at : I64,
    err : String
}

instance Copy JvStep {
    def copy (s : JvStep) : Pair JvStep JvStep := Pair.pair s s
}

def ok_at (v : Jv) (at : I64) : JvStep := { v := v, at := at, err := "" : JvStep }

def fail_at (msg : String) (at : I64) : JvStep :=
    { v := Jv.jnull, at := at, err := String.concat msg (String.concat " at byte " (I64.to_string at)) : JvStep }

def byte_at (s : String) (i : I64) : I64 :=
    match String.get s i {
        Option.some b => U8.to_i64 b,
        Option.none => 0 - 1
    }

def is_ws (c : I64) : Bool := c == 32 || c == 10 || c == 13 || c == 9

#[terminating]
def skip_ws (s : String) (i : I64) : I64 := if is_ws (byte_at s i) then skip_ws s (i + 1) else i

def is_num_char (c : I64) : Bool :=
    (c >= 48 && c <= 57) || c == 45 || c == 43 || c == 46 || c == 101 || c == 69

#[terminating]
def num_end (s : String) (i : I64) : I64 := if is_num_char (byte_at s i) then num_end s (i + 1) else i

def parse_number (s : String) (i : I64) : JvStep :=
    let e : I64 := num_end s i in
    match Parse.f64 (String.slice s i (e - i)) {
        Option.some x => ok_at (Jv.jnum x) e,
        Option.none => fail_at "bad number" i
    }

def hex_val (c : I64) : I64 :=
    if c >= 48 && c <= 57 then c - 48
    else if c >= 97 && c <= 102 then c - 87
    else if c >= 65 && c <= 70 then c - 55
    else 0 - 1

def hex4 (s : String) (i : I64) : I64 :=
    let a : I64 := hex_val (byte_at s i) in
    let b : I64 := hex_val (byte_at s (i + 1)) in
    let c : I64 := hex_val (byte_at s (i + 2)) in
    let d : I64 := hex_val (byte_at s (i + 3)) in
    if a < 0 || b < 0 || c < 0 || d < 0 then 0 - 1 else ((a * 16 + b) * 16 + c) * 16 + d

def u8_of (n : I64) : U8 := U32.to_u8 (I64.to_u32 n)

/// A code point as UTF-8 bytes, prepended in REVERSE to `acc`.
def utf8_rev (cp : I64) (acc : List U8) : List U8 :=
    if cp < 128 then List.cons (u8_of cp) acc
    else if cp < 2048 then
        List.cons (u8_of (128 + I64.rem cp 64)) (List.cons (u8_of (192 + I64.div cp 64)) acc)
    else
        List.cons (u8_of (128 + I64.rem cp 64))
            (List.cons (u8_of (128 + I64.rem (I64.div cp 64) 64))
                (List.cons (u8_of (224 + I64.div cp 4096)) acc))

/// One step of a string body: the next offset and bytes (reversed), or
/// the finished value, or an error.
struct StrStep {
    at : I64,
    acc : List U8,
    done : Bool,
    err : String
}

def str_step (s : String) (i : I64) (acc : List U8) : StrStep :=
    let c : I64 := byte_at s i in
    if c < 0 then { at := i, acc := acc, done := true, err := "unterminated string" : StrStep }
    else if c == 34 then { at := i + 1, acc := acc, done := true, err := "" : StrStep }
    else if c == 92 then
        let e : I64 := byte_at s (i + 1) in
        if e == 117 then
            let cp : I64 := hex4 s (i + 2) in
            if cp < 0 then { at := i, acc := acc, done := true, err := "bad \\u escape" : StrStep }
            else { at := i + 6, acc := utf8_rev cp acc, done := false, err := "" : StrStep }
        else
            let out : I64 :=
                if e == 110 then 10 else if e == 116 then 9 else if e == 114 then 13
                else if e == 98 then 8 else if e == 102 then 12
                else if e == 34 || e == 92 || e == 47 then e else 0 - 1 in
            if out < 0 then { at := i, acc := acc, done := true, err := "bad escape" : StrStep }
            else { at := i + 2, acc := List.cons (u8_of out) acc, done := false, err := "" : StrStep }
    else
        match String.get s i {
            Option.some b => { at := i + 1, acc := List.cons b acc, done := false, err := "" : StrStep },
            Option.none => { at := i, acc := acc, done := true, err := "unterminated string" : StrStep }
        }

/// The string body from `i` (just past the opening quote), its bytes
/// collected in reverse. One tail call: a level's 34 KB base64 buffer is a
/// single string.
#[terminating]
def string_go (s : String) (i : I64) (acc : List U8) : JvStep :=
    let st : StrStep := str_step s i acc in
    if st.done then string_done st else string_go s st.at st.acc

def string_done (st : StrStep) : JvStep :=
    if String.is_empty st.err then ok_at (Jv.jstr (String.from_list (List.reverse st.acc))) st.at
    else fail_at st.err st.at

def literal (s : String) (i : I64) (word : String) (v : Jv) : JvStep :=
    if String.slice s i (String.length word) == word then ok_at v (i + String.length word)
    else fail_at "bad literal" i

#[terminating]
def parse_value (s : String) (i0 : I64) : JvStep :=
    let i : I64 := skip_ws s i0 in
    let c : I64 := byte_at s i in
    if c == 123 then parse_object s (skip_ws s (i + 1)) List.empty true
    else if c == 91 then parse_array s (skip_ws s (i + 1)) List.empty true
    else if c == 34 then string_go s (i + 1) List.empty
    else if c == 116 then literal s i "true" (Jv.jbool true)
    else if c == 102 then literal s i "false" (Jv.jbool false)
    else if c == 110 then literal s i "null" Jv.jnull
    else if c == 45 || (c >= 48 && c <= 57) then parse_number s i
    else fail_at "unexpected character" i

#[terminating]
def parse_array (s : String) (i : I64) (acc : List Jv) (first : Bool) : JvStep :=
    if byte_at s i == 93 then ok_at (Jv.jarr (List.reverse acc)) (i + 1)
    else
        let i1 : I64 := if first then i else (if byte_at s i == 44 then skip_ws s (i + 1) else 0 - 1) in
        if i1 < 0 then fail_at "expected , or ]" i
        else
            let st : JvStep := parse_value s i1 in
            if String.is_empty st.err then parse_array s (skip_ws s st.at) (List.cons st.v acc) false else st

#[terminating]
def parse_object (s : String) (i : I64) (acc : List (Pair String Jv)) (first : Bool) : JvStep :=
    if byte_at s i == 125 then ok_at (Jv.jobj (List.reverse acc)) (i + 1)
    else
        let i1 : I64 := if first then i else (if byte_at s i == 44 then skip_ws s (i + 1) else 0 - 1) in
        if i1 < 0 then fail_at "expected , or }" i
        else if Bool.not (byte_at s i1 == 34) then fail_at "expected a member name" i1
        else
            let k : JvStep := string_go s (i1 + 1) List.empty in
            if Bool.not (String.is_empty k.err) then k
            else
                let colon : I64 := skip_ws s k.at in
                if Bool.not (byte_at s colon == 58) then fail_at "expected :" colon
                else
                    let v : JvStep := parse_value s (colon + 1) in
                    if Bool.not (String.is_empty v.err) then v
                    else
                        let name : String := match k.v { Jv.jstr n => n, _ => "" } in
                        parse_object s (skip_ws s v.at) (List.cons (Pair.pair name v.v) acc) false

/// Parse a whole JSON document.
pub def jv_parse (s : String) : Result String Jv :=
    let st : JvStep := parse_value s 0 in
    if Bool.not (String.is_empty st.err) then Result.err st.err
    else if skip_ws s st.at < String.length s then Result.err (String.concat "trailing data at byte " (I64.to_string st.at))
    else Result.ok st.v

// ── Tests ───────────────────────────────────────────────────────────

def parses_to (text : String) (want : String) : Bool :=
    match jv_parse text {
        Result.ok j => jv_write j == want,
        Result.err _ => false
    }

/// The point of this module: decimals survive.
#[test]
def test_decimals_are_exact : Bool :=
    match jv_parse "{\"a\": [1.5, -0.25, 3e2, 1.0E-3]}" {
        Result.ok j =>
            let xs : List F64 := jv_nums_of j "a" in
            xs == [1.5, 0.0 - 0.25, 300.0, 0.001],
        Result.err _ => false
    }

#[test]
def test_round_trip_structure : Bool :=
    parses_to " { \"x\" : [ true , false , null , \"s\\\"q\" ] , \"n\" : { } } " "{\"x\":[true,false,null,\"s\\\"q\"],\"n\":{}}"

#[test]
def test_written_numbers_read_back : Bool :=
    match jv_parse (jv_write (jv_obj [kv "v" (jv_nums [0.1, 1.0 / 3.0, 0.0 - 2.5, 123456.789, 0.000012, 7.0])])) {
        Result.ok j => jv_nums_of j "v" == [0.1, 1.0 / 3.0, 0.0 - 2.5, 123456.789, 0.000012, 7.0],
        Result.err _ => false
    }

#[test]
def test_unicode_escape : Bool :=
    match jv_parse "\"\\u00e9\"" {
        Result.ok j => jv_as_str j == Option.some "\u{e9}",
        Result.err _ => false
    }

#[test]
def test_malformed_is_an_error : Bool :=
    let bad : List String := ["{\"a\" 1}", "[1,]", "{", "\"open", "[1] x", "nul"] in
    List.all (fn (t : String) => match jv_parse t { Result.ok _ => false, Result.err _ => true }) bad
