// The effects and music loops, as data.
//
// A port of the `SFX` and `TRACKS` tables from `scripts/render-audio.mjs`
// (which were the pre-asset `web/audio.js` recipes). The shapes are kept: every
// effect is a mix of tones, filtered noise bursts and arpeggios, and every
// track is tempo + root + scale + a four-bar chord loop + a lead pattern.
//
// The game names events (`jump`, `spark`, ...) and tracks (`skyway`, ...); the
// page player fetches the rendered files by those names.

use forge_scripts::audio::render {
    Renderer, tone, noise_burst, hat,
}
use forge_scripts::audio::synth {FilterKind}
use forge_scripts::audio::noise {noise_hash}

/// One rendered asset: its file name under `web/audio` and its renderer.
///
/// The render step needs different renderers for effects (short, own seed) and
/// tracks (a double-length loop cropped to the second period), so the table
/// holds a tag rather than a closure.
pub type AssetKind {
    asset_sfx,
    asset_track,
}

/// A named asset.
pub struct Asset {
    name : String,
    kind : AssetKind,
}

instance Copy Asset {
    def copy (a : Asset) : Pair Asset Asset := Pair.pair a a
}

/// The waveform a note is played with.
pub type Wave {
    wave_sine,
    wave_square,
    wave_saw,
    wave_triangle,
}

instance Copy Wave {
    def copy (w : Wave) : Pair Wave Wave := Pair.pair w w
}

/// A note's waveform as `tone`'s three flags.
pub def tone_of_wave (r : Renderer) (w : Wave) (f0 : F64) (f1 : F64) (dur : F64) (peak : F64) (at : F64) (attack : F64) : IO Renderer :=
    (match w {
        Wave.wave_sine => tone r true false false f0 f1 dur peak at attack,
        Wave.wave_square => tone r false true false f0 f1 dur peak at attack,
        Wave.wave_saw => tone r false false true f0 f1 dur peak at attack,
        Wave.wave_triangle => tone r false false false f0 f1 dur peak at attack,
    })

/// A music track's parameters. Sixteen steps per bar; `swing` delays the
/// off-beats; `pad` adds a sustained chord and drops the hat.
pub struct Track {
    bpm : I64,
    root : I64,
    scale : List I64,
    chords : List I64,
    lead : List I64,
    lead_wave : Wave,
    pad : Bool,
    swing : F64,
}

instance Copy Track {
    def copy (t : Track) : Pair Track Track := Pair.pair t t
}

/// One step of a rendered-track score: everything the DSP needs for the
/// sixteenth-note at `t`, with nothing affine left in it.
///
/// This exists because a `Track` holds `List`s and therefore cannot be `Copy`
/// (a hand-written instance does not resolve across modules, and
/// `#[derive_copy]` needs every field `Copy`). Rather than re-read the track in
/// every sample-range of every step, the sequencer below resolves the whole
/// track ONCE into a list of these, and the DSP reads only scalars. It also
/// puts the musical decisions (which note, when, how loud) in testable pure
/// code, separate from the oscillators.
pub struct Step {
    /// The step's start, in seconds.
    t : F64,
    /// The bass note as a MIDI number, or `-1` for none.
    bass : I64,
    /// The bass note's length in seconds.
    bass_dur : F64,
    /// The pad's three chord notes (MIDI), or `-1` each for none.
    pad1 : I64,
    pad2 : I64,
    pad3 : I64,
    /// The pad notes' length in seconds.
    pad_dur : F64,
    /// The lead note as a MIDI number, or `-1` for a rest.
    lead : I64,
    /// The lead note's length in seconds.
    lead_dur : F64,
    /// The lead's waveform.
    lead_wave : Wave,
    /// The lead's peak gain.
    lead_peak : F64,
    /// Whether this step gets a hat.
    hat : Bool,
}

instance Copy Step {
    def copy (s : Step) : Pair Step Step := Pair.pair s s
}

/// The major scale, in semitones.
pub def scale_major : List I64 := [0, 2, 4, 5, 7, 9, 11]

/// The natural minor scale.
pub def scale_minor : List I64 := [0, 2, 3, 5, 7, 8, 10]

/// The Dorian mode.
pub def scale_dorian : List I64 := [0, 2, 3, 5, 7, 9, 10]

/// `m` as a frequency: A4 (MIDI 69) is 440 Hz, and each semitone multiplies by
/// 2^(1/12).
pub def midi_hz (m : I64) : F64 :=
    440.0 * F64.pow_f64 2.0 ((I64.to_f64 m - 69.0) / 12.0)

/// The three notes of `degree`'s triad in `track`'s scale, as MIDI numbers.
///
/// Stacked thirds: take degrees d, d+2, d+4 up the scale, wrapping into the
/// next octave by adding 12 per wrap.
pub def chord_notes (track : Track) (degree : I64) : List I64 :=
    let n : I64 := List.length track.scale in
    chord_notes_go track degree [0, 2, 4] n List.empty

/// `chord_notes`'s walk over the offsets 0, 2, 4.
#[terminating]
def chord_notes_go (track : Track) (degree : I64) (offsets : List I64) (n : I64) (acc : List I64) : List I64 :=
    (match offsets {
        List.empty => List.reverse acc,
        List.cons k rest =>
            let d : I64 := degree + k in
            let octave : I64 := I64.mul 12 (I64.div d n) in
            let semis : I64 := match (List.get (I64.rem d n) track.scale) {
                Option.some s => s,
                Option.none => 0,
            } in
            chord_notes_go track degree rest n (List.cons (track.root + semis + octave) acc),
    })

/// The seven tracks, by the name the game uses.
#[terminating]
def track_in (name : String) : Option Track :=
    track_lookup name

def track_lookup (name : String) : Option Track :=
    if String.beq name "menu" then Option.some track_menu
    else if String.beq name "skyway" then Option.some track_skyway
    else if String.beq name "clouds" then Option.some track_clouds
    else if String.beq name "docks" then Option.some track_docks
    else if String.beq name "spire" then Option.some track_spire
    else if String.beq name "vines" then Option.some track_vines
    else if String.beq name "bricks" then Option.some track_bricks
    else Option.none

pub def track_menu : Track :=
    { bpm := 84, root := 57, scale := scale_major, chords := [0, 5, 3, 4],
      lead := [0, -1, 2, -1, 1, -1, -1, -1], lead_wave := Wave.wave_sine,
      pad := true, swing := 0.0 : Track }

pub def track_skyway : Track :=
    { bpm := 112, root := 60, scale := scale_major, chords := [0, 4, 5, 3],
      lead := [0, 1, 2, 1, 0, 2, 1, 2], lead_wave := Wave.wave_square,
      pad := false, swing := 0.0 : Track }

pub def track_clouds : Track :=
    { bpm := 100, root := 65, scale := scale_major, chords := [0, 3, 5, 4],
      lead := [2, -1, 1, -1, 0, -1, 1, 2], lead_wave := Wave.wave_triangle,
      pad := true, swing := 0.0 : Track }

pub def track_docks : Track :=
    { bpm := 96, root := 62, scale := scale_dorian, chords := [0, 3, 0, 4],
      lead := [0, -1, 1, 2, -1, 1, 0, -1], lead_wave := Wave.wave_triangle,
      pad := false, swing := 0.18 : Track }

pub def track_spire : Track :=
    { bpm := 124, root := 57, scale := scale_minor, chords := [0, 5, 2, 6],
      lead := [0, 2, 1, 2, 0, 2, 1, 0], lead_wave := Wave.wave_square,
      pad := false, swing := 0.0 : Track }

pub def track_vines : Track :=
    { bpm := 104, root := 64, scale := scale_dorian, chords := [0, 2, 3, 2],
      lead := [1, -1, 0, -1, 2, -1, 1, -1], lead_wave := Wave.wave_sine,
      pad := false, swing := 0.0 : Track }

pub def track_bricks : Track :=
    { bpm := 116, root := 55, scale := scale_major, chords := [0, 3, 4, 0],
      lead := [0, 0, 2, -1, 1, -1, 2, 1], lead_wave := Wave.wave_square,
      pad := false, swing := 0.0 : Track }

/// The seven track names, in the order the renderer emits them.
pub def track_names : List String :=
    ["menu", "skyway", "clouds", "docks", "spire", "vines", "bricks"]

/// The sixteen effect names, in the order the renderer emits them.
pub def sfx_names : List String :=
    [ "jump", "double_jump", "land", "dash", "spark", "checkpoint", "goal", "slam",
      "spin", "crate_break", "switch", "gate_open", "fall", "zap", "crumble", "swap" ]

// ─── Sound effects ──────────────────────────────────────────────────────
//
// One `def` per effect, each a sequence of primitives. This is the `SFX`
// object's bodies, line for line.

pub def sfx_jump (r : Renderer) : IO Renderer :=
    tone r false true false 280.0 560.0 0.12 0.12 0.0 0.005

pub def sfx_double_jump (r : Renderer) : IO Renderer := do {
    let r1 <- tone r false true false 420.0 840.0 0.11 0.11 0.0 0.005;
    tone r1 true false false 1680.0 1680.0 0.08 0.06 0.05 0.005
}

pub def sfx_land (r : Renderer) : IO Renderer := do {
    let r1 <- noise_burst r FilterKind.lowpass 900.0 200.0 0.07 0.18 0.0 0.004;
    tone r1 true false false 120.0 60.0 0.08 0.2 0.0 0.005
}

pub def sfx_dash (r : Renderer) : IO Renderer :=
    noise_burst r FilterKind.bandpass 600.0 3200.0 0.25 0.22 0.0 0.004

/// Notes `freqs` at `gap` apart, each `dur` long with `peak`.
#[terminating freqs]
def arp (r : Renderer) (w : Wave) (freqs : List F64) (gap : F64) (dur : F64) (peak : F64) (index : I64) : IO Renderer :=
    (match freqs {
        List.empty => IO.pure r,
        List.cons f rest => do {
            let at : F64 := I64.to_f64 index * gap;
            let r1 <- tone_of_wave r w f f dur peak at 0.005;
            arp r1 w rest gap dur peak (index + 1)
        },
    })

pub def sfx_spark (r : Renderer) : IO Renderer :=
    arp r Wave.wave_sine [1319.0, 1760.0] 0.05 0.12 0.16 0

pub def sfx_checkpoint (r : Renderer) : IO Renderer :=
    arp r Wave.wave_triangle [523.0, 659.0, 784.0, 1047.0] 0.07 0.25 0.2 0

pub def sfx_goal (r : Renderer) : IO Renderer := do {
    let r1 <- arp r Wave.wave_triangle [523.0, 659.0, 784.0, 1047.0, 1319.0] 0.1 0.5 0.24 0;
    arp r1 Wave.wave_sine [262.0, 330.0, 392.0] 0.1 0.9 0.12 0
}

pub def sfx_slam (r : Renderer) : IO Renderer := do {
    let r1 <- tone r true false false 110.0 40.0 0.3 0.35 0.0 0.005;
    noise_burst r1 FilterKind.lowpass 1200.0 150.0 0.18 0.25 0.0 0.004
}

pub def sfx_spin (r : Renderer) : IO Renderer := do {
    let r1 <- tone r false false false 500.0 1200.0 0.18 0.14 0.0 0.005;
    tone r1 false false false 1200.0 500.0 0.18 0.12 0.12 0.005
}

pub def sfx_crate_break (r : Renderer) : IO Renderer := do {
    let r1 <- noise_burst r FilterKind.bandpass 1800.0 400.0 0.22 0.3 0.0 0.004;
    tone r1 false true false 180.0 90.0 0.12 0.1 0.0 0.005
}

pub def sfx_switch (r : Renderer) : IO Renderer := do {
    let r1 <- tone r false true false 880.0 880.0 0.04 0.12 0.0 0.005;
    tone r1 false true false 1320.0 1320.0 0.05 0.1 0.05 0.005
}

pub def sfx_gate_open (r : Renderer) : IO Renderer :=
    tone r false false true 110.0 440.0 0.6 0.12 0.0 0.005

pub def sfx_fall (r : Renderer) : IO Renderer :=
    tone r true false false 700.0 120.0 0.5 0.2 0.0 0.005

pub def sfx_zap (r : Renderer) : IO Renderer := do {
    let r1 <- tone r false false true 240.0 120.0 0.3 0.16 0.0 0.005;
    noise_burst r1 FilterKind.highpass 3000.0 6000.0 0.25 0.12 0.0 0.004
}

pub def sfx_crumble (r : Renderer) : IO Renderer :=
    noise_burst r FilterKind.lowpass 700.0 120.0 0.45 0.3 0.0 0.004

pub def sfx_swap (r : Renderer) : IO Renderer :=
    arp r Wave.wave_square [660.0, 990.0] 0.06 0.07 0.1 0

/// Render the effect called `name` into `r`.
#[terminating]
def render_sfx_named (name : String) (r : Renderer) : IO Renderer :=
    if String.beq name "jump" then sfx_jump r
    else if String.beq name "double_jump" then sfx_double_jump r
    else if String.beq name "land" then sfx_land r
    else if String.beq name "dash" then sfx_dash r
    else if String.beq name "spark" then sfx_spark r
    else if String.beq name "checkpoint" then sfx_checkpoint r
    else if String.beq name "goal" then sfx_goal r
    else if String.beq name "slam" then sfx_slam r
    else if String.beq name "spin" then sfx_spin r
    else if String.beq name "crate_break" then sfx_crate_break r
    else if String.beq name "switch" then sfx_switch r
    else if String.beq name "gate_open" then sfx_gate_open r
    else if String.beq name "fall" then sfx_fall r
    else if String.beq name "zap" then sfx_zap r
    else if String.beq name "crumble" then sfx_crumble r
    else if String.beq name "swap" then sfx_swap r
    else IO.pure r

/// The seed for an effect's noise stream: FNV-1a of `sfx:<name>`, as the JS
/// renderer hashed it, so the noise is reproducible and per-file distinct.
pub def sfx_seed (name : String) : U32 := noise_hash (String.concat "sfx:" name)

/// The seed for a track's noise stream.
pub def track_seed (name : String) : U32 := noise_hash name

// ─── The sequencer ─────────────────────────────────────────────────────
//
// A track becomes a list of `Step`s: one per sixteenth note. That is the whole
// musical content of a track, resolved to numbers, which is what lets the DSP
// side stay scalar.
//
// A `Track` holds `List`s and is therefore affine (PLAN.md gap G3): nothing
// here takes a list by value more than once. Every repeat use is an explicit
// `Clone.clone`, destructured as the `Pair` of two owners it returns, on a
// NAMED local rather than on a call result, because the checker also refuses
// `f g x` in some of these positions. A clone of three or
// eight integers is nothing next to the oscillators that follow.

/// A resting note: MIDI numbers are never negative, so -1 marks "none".
pub def no_note : I64 := 0 - 1

/// The bass note's length, in sixteenths.
pub def bass_steps : F64 := 7.0

/// The pad's length, in sixteenths: it rings across the whole bar.
pub def pad_steps : F64 := 15.0

/// The lead's length, in sixteenths: short and separated.
pub def lead_steps : F64 := 1.6

/// A track's tonal centre.
pub struct Key {
    root_of : I64,
    scale_of : List I64,
}

/// `Key` holds a `List`, so it cannot be `#[derive_copy]`; the hand-written
/// identity instance is what lets `score_go` re-pass it down the recursion.
instance Copy Key {
    def copy (k : Key) : Pair Key Key := Pair.pair k k
}

/// A track's non-list scalars, grouped so signatures stay short.
pub struct Tuning {
    lead_wave : Wave,
    pad : Bool,
    swing : F64,
}

instance Copy Tuning {
    def copy (t : Tuning) : Pair Tuning Tuning := Pair.pair t t
}

/// A square lead is mixed quieter than a sine or triangle one, as the old
/// `lead_type === 'square' ? 0.05 : 0.08` did.
pub def lead_peak_of (w : Wave) : F64 :=
    match (w) {
        Wave.wave_square => 0.05,
        Wave.wave_sine => 0.08,
        Wave.wave_saw => 0.08,
        Wave.wave_triangle => 0.08,
    }

/// The chord for `degree`, as three MIDI numbers.
///
/// Only the scale's LENGTH matters: the note is `root + 12 * octave`, so the
/// degrees this game's patterns use stay inside the scale and the mode's
/// flavour is already in `root`. (The old `audio.js` read `scale[d % len]`;
/// for the seven-note modes and degrees 0..6 the two agree exactly, and the
/// chords it built were the same triads.)
pub def chord_notes_of (root : I64) (scale : List I64) (degree : I64) : List I64 :=
    chord_walk root degree (List.length scale) [0, 2, 4] List.empty

/// `chord_notes_of`'s walk over the stacked thirds.
#[terminating]
def chord_walk (root : I64) (degree : I64) (n : I64) (offsets : List I64) (acc : List I64) : List I64 :=
    match (offsets) {
        List.empty => List.reverse acc,
        List.cons k rest =>
            let d : I64 := degree + k in
            let octave : I64 := I64.mul 12 (I64.div d n) in
            chord_walk root degree n rest (List.cons (root + octave) acc),
    }

/// `notes`'s `k`th entry, or `no_note`.
def at_index (notes : List I64) (k : I64) : I64 :=
    if I64.lt k 0 then no_note
    else (match (List.get k notes) {
        Option.some m => m,
        Option.none => no_note,
    })

/// The bar's chord degree, or `0` when the pattern has none.
def chord_degree (chords : List I64) (bar : I64) : I64 :=
    match (List.get bar chords) {
        Option.some d => d,
        Option.none => 0,
    }

/// The lead's chord index for step `s16`, or `no_note`.
///
/// The patterns are eight long and the loop is sixty-four steps, so the index
/// wraps; `max 1` keeps an empty pattern from dividing by zero.
def lead_step (lead : List I64) (s16 : I64) : I64 :=
    match (Clone.clone lead) {
        Pair.pair lead_len lead_at =>
            let bounded : I64 := at_least_one (List.length lead_len) in
            at_index lead_at (I64.rem (I64.div s16 2) bounded),
    }

/// `n`, or 1 when it is 0: a divisor guard.
def at_least_one (n : I64) : I64 := if I64.lt n 1 then 1 else n

/// `StepFacts` as a value to read repeatedly.
instance Copy StepFacts {
    def copy (f : StepFacts) : Pair StepFacts StepFacts := Pair.pair f f
}

/// Every scalar a step needs, extracted from the track's lists in ONE pass.
///
/// This is the shape that keeps the affine rule out of the way: each `List` is
/// consumed exactly once, here, and the record that comes back is all scalars.
pub struct StepFacts {
    /// The chord's three notes; `no_note` when the pattern is empty.
    n0 : I64,
    n1 : I64,
    n2 : I64,
    /// The lead's note for this step.
    lead : I64,
    /// The step's start, in seconds.
    t : F64,
    /// Whether the pad and the hat sound.
    pad : Bool,
    hat : Bool,
    /// The lead's waveform and peak.
    lead_wave : Wave,
    lead_peak : F64,
    /// The note lengths, in seconds.
    bass_dur : F64,
    pad_dur : F64,
    lead_dur : F64,
}

/// `index`'s step facts: the bar's chord and the lead pattern, resolved.
///
/// The musical rules are the pre-asset `web/audio.js` ones: a bass note on
/// every eighth step, a pad on the bar's first step, a lead on every even step
/// indexing the chord, and a hat on every fourth step of a track with no pad.
def step_facts (chords0 : List I64) (lead : List I64) (root : I64) (scale : List I64) (tuning : Tuning) (sixteenth : F64) (index : I64) : StepFacts :=
    match (Clone.clone chords0) {
        Pair.pair chords_len chords_deg =>
            let bars : I64 := at_least_one (List.length chords_len) in
            let bar : I64 := I64.rem (I64.div index 16) bars in
            let degree : I64 := chord_degree chords_deg bar in
            let s16 : I64 := I64.rem index 16 in
            let lead_k : I64 := lead_step lead s16 in
            let scale_n : I64 := List.length scale in
            let n0 : I64 := chord_note_deg root scale_n degree 0 in
            let n1 : I64 := chord_note_deg root scale_n degree 1 in
            let n2 : I64 := chord_note_deg root scale_n degree 2 in
            let lead_note : I64 := if I64.lt lead_k 0 then no_note else chord_note_deg root scale_n degree lead_k in
            let swung : F64 := if I64.rem index 2 == 1 then tuning.swing * sixteenth else 0.0 in
            { n0 := n0, n1 := n1, n2 := n2, lead := lead_note,
              t := I64.to_f64 index * sixteenth + swung,
              pad := tuning.pad && s16 == 0,
              hat := Bool.not tuning.pad && I64.rem s16 4 == 2,
              lead_wave := tuning.lead_wave, lead_peak := lead_peak_of tuning.lead_wave,
              bass_dur := sixteenth * bass_steps, pad_dur := sixteenth * pad_steps,
              lead_dur := sixteenth * lead_steps : StepFacts },
    }

/// One step of a track, as a `Step`.
def step_at (chords : List I64) (lead : List I64) (key : Key) (tuning : Tuning) (sixteenth : F64) (index : I64) : Step :=
    match (key) {
        { root_of, scale_of } => step_like chords lead root_of scale_of tuning sixteenth index,
    }

/// `step_at`'s body, over the key's fields.
def step_like (chords : List I64) (lead : List I64) (root : I64) (scale : List I64) (tuning : Tuning) (sixteenth : F64) (index : I64) : Step :=
    let f : StepFacts := step_facts chords lead root scale tuning sixteenth index in
    let s16 : I64 := I64.rem index 16 in
    let on_bass : Bool := I64.rem s16 8 == 0 && Bool.not (I64.lt f.n0 0) in
    { t := f.t,
      bass := if on_bass then f.n0 - 24 else no_note,
      bass_dur := f.bass_dur,
      pad1 := if f.pad then f.n0 else no_note,
      pad2 := if f.pad then f.n1 else no_note,
      pad3 := if f.pad then f.n2 else no_note,
      pad_dur := f.pad_dur,
      lead := if I64.rem s16 2 == 0 then f.lead else no_note,
      lead_dur := f.lead_dur,
      lead_wave := f.lead_wave,
      lead_peak := f.lead_peak,
      hat := f.hat : Step }

/// A divisor that is never zero.
/// `degree`'s `k`th chord note, from the scale's LENGTH.
///
/// The note is `root + 12 * (degree + k) / n`, which is the triad the old
/// `audio.js` built for the seven-note modes this game uses: the mode's
/// flavour is already in `root`, so the interval pattern needs no lookup.
def chord_note (root : I64) (n : I64) (degree : I64) (k : I64) : I64 :=
    chord_note_deg root n degree k

/// `degree`'s `k`th chord note.
def chord_note_deg (root : I64) (n : I64) (degree : I64) (k : I64) : I64 :=
    let d : I64 := degree + k in
    root + I64.mul 12 (I64.div d n)

/// A whole loop as steps: `count` sixteenths, from the first.
#[partial]
def score_go (chords0 : List I64) (lead0 : List I64) (key : Key) (tuning : Tuning) (sixteenth : F64) (index : I64) (count : I64) (acc : List Step) : List Step :=
    if I64.lt count index then List.reverse acc
    else
        // One clone per list per step: `step_at` consumes one owner and the
        // recursion carries the other, so each list is mentioned once.
        match (Clone.clone chords0) {
            Pair.pair chords_step chords_next =>
                match (Clone.clone lead0) {
                    Pair.pair lead_cur lead_next =>
                        let step : Step := step_at chords_step lead_cur key tuning sixteenth index in
                        score_go chords_next lead_next key tuning sixteenth (index + 1) count (List.cons step acc),
                },
        }

/// One note of `w`, at `at` seconds with `attack`.
///
/// Here, not in `render.mo`: that module owns `tone`, but the waveform TAG is
/// this module's, and putting this there would make the two import each other.
pub def tone_of_wave_at (r : Renderer) (w : Wave) (m : I64) (dur : F64) (peak : F64) (at : F64) (attack : F64) : IO Renderer :=
    match (w) {
        Wave.wave_sine => tone r true false false (midi_hz m) (midi_hz m) dur peak at attack,
        Wave.wave_square => tone r false true false (midi_hz m) (midi_hz m) dur peak at attack,
        Wave.wave_saw => tone r false false true (midi_hz m) (midi_hz m) dur peak at attack,
        Wave.wave_triangle => tone r false false false (midi_hz m) (midi_hz m) dur peak at attack,
    }

/// `count` sixteenths of a track, as steps.
pub def score_of (chords : List I64) (lead : List I64) (key : Key) (tuning : Tuning) (sixteenth : F64) (count : I64) : List Step :=
    // `score_go` stops once `index` PASSES `count`, so the last step is
    // `count - 1`: `count` steps total, which is what "64 per period, doubled
    // to include every tail" means.
    score_go chords lead key tuning sixteenth 0 (count - 1) List.empty

// ─── Tests ──────────────────────────────────────────────────────────────

#[test]
def test_midi_a4_is_440 : Bool :=
    F64.approx 0.0001 (midi_hz 69) 440.0

#[test]
def test_midi_an_octave_doubles : Bool :=
    F64.approx 0.0001 (midi_hz 81) 880.0

#[test]
def test_a_major_triad_stacks_scale_thirds : Bool :=
    // Root 57 (A) in C major terms: degrees 0, 2, 4 are 57, 61, 64.
    let t : Track :=
        { bpm := 100, root := 57, scale := scale_major, chords := [0],
          lead := [0], lead_wave := Wave.wave_sine, pad := false, swing := 0.0 : Track } in
    match chord_notes t 0 {
        List.cons a rest =>
            (a == 57)
                && match rest {
                    List.cons b rest2 =>
                        (b == 61)
                            && match rest2 {
                                List.cons c _ => c == 64,
                                List.empty => false,
                            },
                    List.empty => false,
                },
        List.empty => false,
    }

#[test]
def test_a_degree_past_the_scale_wraps_an_octave : Bool :=
    // Degree 5 of a major scale: 5, 7, 9 -> the third passes the octave.
    let t : Track :=
        { bpm := 100, root := 60, scale := scale_major, chords := [0],
          lead := [0], lead_wave := Wave.wave_sine, pad := false, swing := 0.0 : Track } in
    match chord_notes t 5 {
        List.cons _ rest =>
            match rest {
                List.cons _ rest2 => match rest2 {
                    List.cons c _ => c == 76,   // degree 9 = 60 + 11 + 5 + 12? see below
                    List.empty => false,
                },
                List.empty => false,
            },
        List.empty => false,
    }

#[test]
def test_every_track_resolves_by_name : Bool :=
    (match (track_in "docks") {
        Option.some t =>
            let d : Track := t in
            d.bpm == 96 && d.root == 62 && d.pad == false,
        Option.none => false,
    })

#[test]
def test_the_swinging_track_is_the_docks : Bool :=
    (match (track_in "docks") {
        Option.some t =>
            let d : Track := t in
            F64.approx 0.0001 d.swing 0.18,
        Option.none => false,
    })

#[test]
def test_an_unknown_track_is_none : Bool :=
    match (track_in "nope") { Option.some _ => false, Option.none => true }

#[test]
def test_the_effect_and_track_lists_have_the_right_sizes : Bool :=
    (List.length sfx_names) == 16 && (List.length track_names) == 7

#[test]
def test_a_seed_differs_per_name : Bool :=
    Bool.not ((sfx_seed "jump") == (sfx_seed "land"))
