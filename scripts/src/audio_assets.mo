// Render Mo Venture's sound effects and music loops to WAV assets.
//
// This is the source of `games/mo-venture/web/audio/`. The game only names
// events (`jump`, `spark`, ...) and tracks (`skyway`, ...); the page player
// (`web/audio.js`) fetches these files.
//
// Rendering offline, instead of synthesizing in the browser, is what lets the
// effects keep the shapes the old `audio.js` had -- frequency sweeps, filtered
// noise bursts, arpeggios -- and lets the music live as a real loop.
//
//     monad script render-audio           re-render the assets
//     monad script render-audio --check   fail if they are out of date
//
// Music is 22050 Hz mono and effects 44100 Hz mono, both 16-bit PCM: chiptune
// tops out well below the 11 kHz Nyquist, and the seven four-bar loops then fit
// in about 3 MB.
//
// The split of work: `tracks.mo` turns a track into a list of `Step`s (pure
// musical decisions), and this module turns steps into samples. A `Track` holds
// `List`s and is affine, so it never crosses an IO bind: the steps are computed
// in pure code and only the scalar `Step` list is threaded through the
// oscillators.

use std::path {Path}
use forge_scripts::audio::render {
    Renderer, renderer_new, tone, hat, sample_of, render_trimmed, samples_of,
}
use forge_scripts::audio::wav {wav_bytes, write_bytes, make_parents}
use forge_scripts::audio::tracks {
    Track, Step, Wave, Key, Tuning, track_in, track_names, sfx_names, sfx_seed, track_seed,
    render_sfx_named, no_note, score_of, lead_peak_of, midi_hz, tone_of_wave_at,
}
use forge_scripts::audio::lists {drop_n, head_or, take_n}
use forge_scripts::repo {say, say_err}

/// Effects are rendered at 44.1 kHz.
pub def sfx_rate : I64 := 44100

/// Music is rendered at 22.05 kHz.
pub def music_rate : I64 := 22050

/// Where the assets live, relative to a checkout root.
pub def audio_dir (root : String) : String :=
    String.concat root "/games/mo-venture/web/audio"

/// The effects buffer is two seconds: the longest effect (`goal`) is 1.35 s of
/// notes plus a 0.05 s tail each.
pub def sfx_seconds : F64 := 2.0

/// Render the effect called `name`, trimmed at its end marker.
pub def render_sfx (name : String) : IO (List F64) := do {
    let count : I64 := sample_of (I64.to_f64 sfx_rate) sfx_seconds;
    let r <- renderer_new sfx_rate count (sfx_seed name);
    let done <- render_sfx_named name r;
    render_trimmed done
}

/// A track's steps, and the length of one period in samples.
pub struct TrackScore {
    steps : List Step,
    loop_len : I64,
}

/// The loop's length in samples: 64 sixteenths at the track's tempo.
pub def loop_len_of (bpm : I64) : I64 :=
    let exact : F64 := 64.0 * (60.0 / I64.to_f64 bpm / 4.0) * I64.to_f64 music_rate in
    F64.to_i64 (F64.round exact)

/// A track's steps, computed in pure code so the affine `Track` never crosses
/// an IO bind.
///
/// The loop is rendered at DOUBLE length and the second period kept: every tail
/// that starts in the first period is then present, so the file loops
/// seamlessly against itself.
pub def score_track (name : String) : TrackScore :=
    match (track_in name) {
        Option.none => { steps := List.empty, loop_len := 0 : TrackScore },
        Option.some track =>
            let tr : Track := track in
            match (tr) {
                { bpm, root, scale, chords, lead, lead_wave, pad, swing } =>
                    let loop_len : I64 := loop_len_of bpm in
                    let sixteenth : F64 := I64.to_f64 loop_len / I64.to_f64 music_rate / 64.0 in
                    let key : Key := { root_of := root, scale_of := scale : Key } in
                    let tuning : Tuning := { lead_wave := lead_wave, pad := pad, swing := swing : Tuning } in
                    { steps := score_of chords lead key tuning sixteenth 128,
                      loop_len := loop_len : TrackScore },
            },
    }

/// `steps`'s notes rendered into `r`.
#[terminating steps]
def play_steps (r : Renderer) (steps : List Step) : IO Renderer :=
    match (steps) {
        List.empty => IO.pure r,
        List.cons s rest => do {
            let r1 <- play_step r s;
            play_steps r1 rest
        },
    }

/// One step: its bass, its pad's three notes, its lead and its hat.
def play_step (r : Renderer) (s : Step) : IO Renderer := do {
    let r1 <- play_note r s.bass s.bass_dur 0.22 s.t false false false;
    let r2 <- play_pad r1 s;
    let r3 <- play_lead r2 s;
    play_hat r3 s
}

/// One note at `at`, if it is not `no_note`.
///
/// `at` is the step's start in seconds: without it every note of a loop would
/// land on top of the first, and a track whose lead rests would be silent.
def play_note (r : Renderer) (m : I64) (dur : F64) (peak : F64) (at : F64) (is_s : Bool) (is_q : Bool) (is_w : Bool) : IO Renderer :=
    if I64.lt m 0 then IO.pure r
    else tone r is_s is_q is_w (midi_hz m) (midi_hz m) dur peak at 0.01

/// The pad's three notes, one octave down.
def play_pad (r : Renderer) (s : Step) : IO Renderer := do {
    let r1 <- play_note r (pad_of s.pad1) s.pad_dur 0.05 s.t true false false;
    let r2 <- play_note r1 (pad_of s.pad2) s.pad_dur 0.05 s.t true false false;
    play_note r2 (pad_of s.pad3) s.pad_dur 0.05 s.t true false false
}

/// A pad note, transposed down an octave; `no_note` passes through.
pub def pad_of (m : I64) : I64 := if I64.lt m 0 then no_note else m - 12

/// The lead note, one octave up.
def play_lead (r : Renderer) (s : Step) : IO Renderer :=
    if I64.lt s.lead 0 then IO.pure r
    else tone_of_wave_at r s.lead_wave (s.lead + 12) s.lead_dur s.lead_peak s.t 0.01

/// The hat, on the steps that have one.
def play_hat (r : Renderer) (s : Step) : IO Renderer :=
    if s.hat then hat r s.t else IO.pure r

/// A whole track's samples, cropped to its steady-state period.
pub def render_track (name : String) : IO (List F64) := do {
    let score : TrackScore := score_track name;
    let loop_len : I64 := score.loop_len;
    let steps : List Step := score.steps;
    let total : I64 := I64.mul 2 loop_len;
    let r <- renderer_new music_rate total (track_seed name);
    let done <- play_steps r steps;
    let all <- samples_of done total;
    let steady : List F64 := drop_n all loop_len;
    IO.pure (take_n steady loop_len List.empty)
}

instance Copy Step {
    def copy (s : Step) : Pair Step Step := Pair.pair s s
}

instance Copy TrackScore {
    def copy (t : TrackScore) : Pair TrackScore TrackScore := Pair.pair t t
}

instance Copy Rendered {
    def copy (r : Rendered) : Pair Rendered Rendered := Pair.pair r r
}

/// One rendered file.
pub struct Rendered {
    name : String,
    samples : List F64,
    rate : I64,
}

/// What a step did.
pub type Outcome {
    outcome_written,
    outcome_current,
    outcome_missing,
    outcome_stale,
    outcome_error (message : String),
}

/// Write an effect, or check it.
pub def emit_sfx (dir : String) (name : String) (do_check : Bool) : IO Outcome := do {
    let samples <- render_sfx name;
    let asset : Rendered := { name := name, samples := samples, rate := sfx_rate : Rendered };
    emit_at (String.concat dir (String.concat_list ["/sfx/", name, ".wav"])) asset do_check
}

/// Write a track, or check it.
pub def emit_track (dir : String) (name : String) (do_check : Bool) : IO Outcome := do {
    let samples <- render_track name;
    let asset : Rendered := { name := name, samples := samples, rate := music_rate : Rendered };
    emit_at (String.concat dir (String.concat_list ["/music/", name, ".wav"])) asset do_check
}

/// Write `asset` to `path`, or compare it with what is there.
///
/// In `--check` mode the BYTES are compared, not the timestamps: the assets are
/// generated, so "in date" means "byte-identical to what the renderer produces
/// now". That is also why the noise is a fixed stream.
pub def emit_at (path : String) (asset : Rendered) (do_check : Bool) : IO Outcome := do {
    let samples : List F64 := asset.samples;
    let rate : I64 := asset.rate;
    let bytes : List U8 := wav_bytes samples rate;
    if do_check then do {
        let there <- IO.file_exists (Path.unsafe path);
        if Bool.not there then IO.pure Outcome.outcome_missing
        else do {
            let existing <- IO.read_file_bytes (Path.unsafe path);
            match (existing) {
                Result.err _ => IO.pure Outcome.outcome_missing,
                Result.ok old =>
                    if same_bytes old bytes then IO.pure Outcome.outcome_current
                    else IO.pure Outcome.outcome_stale,
            }
        }
    }
    else do {
        let dir_ok <- make_parents (dirname_of path);
        if Bool.not dir_ok then
            IO.pure (Outcome.outcome_error (String.concat "cannot create the directory for path"))
        else do {
            let written <- write_bytes path bytes;
            match (written) {
                Result.err e => IO.pure (Outcome.outcome_error e),
                Result.ok _ => IO.pure Outcome.outcome_written,
            }
        }
    }
}

/// `path` without its last `/segment`.
pub def dirname_of (path : String) : String :=
    String.slice path 0 (last_slash path (String.length path - 1))

/// The index of the last `/` at or before `from`, or 0 when there is none.
///
/// `String.slice s start LEN` takes a LENGTH, not an end index, so the
/// one-character probe is `slice s from 1`.
#[partial]
def last_slash (s : String) (from : I64) : I64 :=
    if I64.lt from 0 then 0
    else if String.beq (String.slice s from 1) "/" then from
    else last_slash s (from - 1)

/// Are two byte lists equal? `List U8` has no `BEq` instance in `std`.
#[terminating]
def same_bytes (a : List U8) (b : List U8) : Bool :=
    match (a) {
        List.empty => match (b) { List.empty => true, List.cons _ _ => false },
        List.cons x rest =>
            match (b) {
                List.empty => false,
                List.cons y more => U8.beq x y && same_bytes rest more,
            },
    }

/// Report one outcome, folding it into the running failure count.
pub def fold_outcome (bad : I64) (o : Outcome) (label : String) : IO I64 :=
    match (o) {
        Outcome.outcome_written => do {
            let _ <- say (String.concat "wrote " (String.concat label ".wav"));
            IO.pure bad
        },
        Outcome.outcome_current => do {
            let _ <- say (String.concat "ok " (String.concat label ".wav"));
            IO.pure bad
        },
        Outcome.outcome_missing => do {
            let _ <- say_err (String.concat "missing " (String.concat label ".wav"));
            IO.pure (bad + 1)
        },
        Outcome.outcome_stale => do {
            let _ <- say_err (String.concat "stale " (String.concat label ".wav"));
            IO.pure (bad + 1)
        },
        Outcome.outcome_error message => do {
            let _ <- say_err (String.concat label (String.concat ": " message));
            IO.pure (bad + 1)
        },
    }

/// Every effect in `names`.
#[terminating]
def emit_sfx_all (dir : String) (names : List String) (do_check : Bool) (bad : I64) : IO I64 :=
    match (names) {
        List.empty => IO.pure bad,
        List.cons n rest => do {
            let o <- emit_sfx dir n do_check;
            let bad1 <- fold_outcome bad o (String.concat "sfx/" n);
            emit_sfx_all dir rest do_check bad1
        },
    }

/// Every track in `names`.
#[terminating]
def emit_track_all (dir : String) (names : List String) (do_check : Bool) (bad : I64) : IO I64 :=
    match (names) {
        List.empty => IO.pure bad,
        List.cons n rest => do {
            let o <- emit_track dir n do_check;
            let bad1 <- fold_outcome bad o (String.concat "music/" n);
            emit_track_all dir rest do_check bad1
        },
    }

/// Render everything, or check everything. Answers the failure count.
pub def render_all (root : String) (do_check : Bool) : IO I64 := do {
    let dir : String := audio_dir root;
    let bad1 <- emit_sfx_all dir sfx_names do_check 0;
    emit_track_all dir track_names do_check bad1
}

/// How many files the renderer manages: every effect plus every track.
///
/// Derived rather than hard-coded, because the message that reports `--check`
/// said "23 files" as a literal and would have gone on saying it after a recipe
/// was added.
pub def tracked_files : I64 :=
    I64.add (List.length sfx_names) (List.length track_names)

// ─── Tests ──────────────────────────────────────────────────────────────

#[test]
def test_the_sfx_directory_is_under_the_game_web_audio : Bool :=
    (audio_dir "/r") == "/r/games/mo-venture/web/audio"

#[test]
def test_the_effect_rate_is_44100 : Bool := sfx_rate == 44100

#[test]
def test_the_music_rate_is_22050 : Bool := music_rate == 22050

#[test]
def test_every_asset_is_tracked : Bool :=
    // Sixteen effects and seven loops.
    tracked_files == 23

#[test]
def test_a_loop_length_follows_the_tempo : Bool :=
    // 64 sixteenths at 100 bpm = 64 * (60/100/4) s = 9.6 s = 211680 samples.
    (loop_len_of 100) == 211680

#[test]
def test_a_faster_track_has_a_shorter_loop : Bool :=
    (loop_len_of 124) < (loop_len_of 100)

#[test]
def test_assets_midi_a4_is_440 : Bool :=
    F64.approx 0.0001 (midi_hz 69) 440.0

#[test]
def test_a_pad_note_drops_an_octave : Bool :=
    (pad_of 60) == 48

#[test]
def test_a_resting_pad_stays_resting : Bool :=
    I64.lt (pad_of no_note) 0

#[test]
def test_dirname_takes_the_last_segment : Bool :=
    (dirname_of "/a/b/c.wav") == "/a/b"

#[test]
def test_dirname_of_a_bare_file_is_empty : Bool :=
    (dirname_of "c.wav") == ""

#[test]
def test_identical_bytes_compare_equal : Bool :=
    same_bytes [1u8, 2u8] [1u8, 2u8]

#[test]
def test_different_bytes_compare_unequal : Bool :=
    Bool.not (same_bytes [1u8, 2u8] [1u8, 3u8])

#[test]
def test_a_shorter_list_is_unequal : Bool :=
    Bool.not (same_bytes [1u8] [1u8, 2u8])

#[test]
def test_dropping_the_first_period : Bool :=
    // `List F64` has no `BEq`, so the check is on the length and first element.
    let rest : List F64 := drop_n [1.0, 2.0, 3.0, 4.0] 2 in
    match (Clone.clone rest) {
        Pair.pair for_len for_head =>
            I64.beq (List.length for_len) 2 && F64.approx 0.000001 (head_or 0.0 for_head) 3.0,
    }

#[test]
def test_taking_a_prefix_of_samples : Bool :=
    let pre : List F64 := take_n [1.0, 2.0, 3.0, 4.0] 2 List.empty in
    match (Clone.clone pre) {
        Pair.pair for_len for_head =>
            I64.beq (List.length for_len) 2 && F64.approx 0.000001 (head_or 0.0 for_head) 1.0,
    }

#[test]
def test_a_square_lead_is_quieter : Bool :=
    lead_peak_of Wave.wave_square < lead_peak_of Wave.wave_sine

#[test]
def test_a_track_scores_one_hundred_and_twenty_eight_steps : Bool :=
    let sc : TrackScore := score_track "skyway" in
    I64.beq (List.length sc.steps) 128

#[test]
def test_a_missing_track_scores_nothing : Bool :=
    let sc : TrackScore := score_track "nope" in
    I64.beq (List.length sc.steps) 0

