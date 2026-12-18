// Small list operations the audio code needs in more than one place.
//
// `init::list` supplies `List.map`/`List.get`/`List.length`, but not a prefix or
// suffix by count, and the audio code needs both: a WAV header probe walks a
// byte list from an offset, and a rendered track is cropped to its
// steady-state period.
//
// Every function here is one linear pass and CONSUMES its list, because a
// `List` is affine. That is also why a test that wants both a length and an
// element splits its list with `match (Clone.clone xs) { Pair.pair a b => ... }`:
// the affine checker counts syntactic uses of the binder, so the two owners
// have to come from one explicit clone.

/// `xs` from `n` on, in one pass. `xs` unchanged for `n <= 0`.
#[terminating]
pub def drop_n (xs : List A) (n : I64) : List A :=
    if I64.lt n 1 then xs
    else match xs {
        List.empty => List.empty,
        List.cons _ rest => drop_n rest (n - 1),
    }

/// The first `n` elements of `xs`, in one pass.
///
/// Accumulated in reverse and reversed at the end: appending to the tail of an
/// accumulator per element is quadratic, and a music track is hundreds of
/// thousands of samples.
#[terminating]
pub def take_n (xs : List A) (n : I64) (acc : List A) : List A :=
    if I64.lt n 1 then reverse_acc acc List.empty
    else match xs {
        List.empty => reverse_acc acc List.empty,
        List.cons x rest => take_n rest (n - 1) (List.cons x acc),
    }

/// `acc` reversed, in linear time.
#[terminating]
def reverse_acc (xs : List A) (acc : List A) : List A :=
    match xs {
        List.empty => acc,
        List.cons x rest => reverse_acc rest (List.cons x acc),
    }

/// `xs`'s first element, or `fallback`.
pub def head_or (fallback : A) (xs : List A) : A :=
    match xs {
        List.cons x _ => x,
        List.empty => fallback,
    }

// ─── Tests ──────────────────────────────────────────────────────────────

#[test]
def test_dropping_none_returns_the_list : Bool :=
    let xs : List I64 := drop_n [1, 2, 3] 0 in
    match (Clone.clone xs) {
        Pair.pair twin rest =>
            (List.length twin) == 3 && (head_or 0 rest) == 1,
    }

#[test]
def test_dropping_a_prefix : Bool :=
    let xs : List I64 := drop_n [1, 2, 3, 4] 2 in
    match (Clone.clone xs) {
        Pair.pair twin rest =>
            (List.length twin) == 2 && (head_or 0 rest) == 3,
    }

#[test]
def test_dropping_everything_is_empty : Bool :=
    let xs : List I64 := drop_n [1, 2] 5 in
    List.length xs == 0

#[test]
def test_taking_a_prefix : Bool :=
    let xs : List I64 := take_n [1, 2, 3, 4] 2 List.empty in
    match (Clone.clone xs) {
        Pair.pair twin rest =>
            (List.length twin) == 2 && (head_or 0 rest) == 1,
    }

#[test]
def test_taking_more_than_there_is_takes_everything : Bool :=
    let xs : List I64 := take_n [1, 2] 5 List.empty in
    List.length xs == 2

#[test]
def test_taking_none_is_empty : Bool :=
    let xs : List I64 := take_n [1, 2] 0 List.empty in
    List.length xs == 0

#[test]
def test_the_head_of_an_empty_list_is_the_fallback : Bool :=
    (head_or 7 (List.empty : List I64)) == 7
