// Mo Venture's audio bridge: Web Audio, no asset files.
//
// The game (wasm) has no audio API (monad's web_wasm has none; PLAN.md G27),
// so it describes what to play on a hidden element the Oak view renders:
//
//   <span id="forge-audio" data-seq data-sfx data-music data-paused
//         data-sound data-music-on>
//
// `data-seq` changes whenever a step produced sound events, listed in
// `data-sfx` (space-separated: jump, land, spark, ...). `data-music` names
// the track for the screen. This module watches the element and plays:
// every sound effect is synthesized (oscillators, noise, envelopes) and the
// music is a small step sequencer per level. See ../AUDIO.md for the design
// and for the recorded assets that could replace these placeholders.
//
// Browsers only start audio after a gesture, so the context is created on
// the first pointer or key press (the start screen's Play is one).

let ctx = null;
let master, sfxBus, musicBus, noiseBuf;
let lastSeq = null;
let current = null;           // the playing track's name
let timer = null;             // the sequencer's tick
let step = 0, nextTime = 0;

function ensure() {
  if (!ctx) {
    const AC = window.AudioContext || window.webkitAudioContext;
    if (!AC) return false;
    ctx = new AC();
    master = ctx.createGain(); master.gain.value = 0.8; master.connect(ctx.destination);
    sfxBus = ctx.createGain(); sfxBus.gain.value = 0.7; sfxBus.connect(master);
    musicBus = ctx.createGain(); musicBus.gain.value = 0.32; musicBus.connect(master);
    noiseBuf = ctx.createBuffer(1, ctx.sampleRate, ctx.sampleRate);
    const d = noiseBuf.getChannelData(0);
    for (let i = 0; i < d.length; i++) d[i] = Math.random() * 2 - 1;
  }
  if (ctx.state === 'suspended') ctx.resume();
  return true;
}

// ── Building blocks ──
function env(g, t, a, peak, dur) {
  g.gain.setValueAtTime(0.0001, t);
  g.gain.exponentialRampToValueAtTime(peak, t + a);
  g.gain.exponentialRampToValueAtTime(0.0001, t + dur);
}
function tone(type, f0, f1, dur, peak = 0.3, at = 0, bus = sfxBus) {
  const t = ctx.currentTime + at;
  const o = ctx.createOscillator(), g = ctx.createGain();
  o.type = type;
  o.frequency.setValueAtTime(f0, t);
  if (f1 !== f0) o.frequency.exponentialRampToValueAtTime(f1, t + dur);
  env(g, t, 0.005, peak, dur);
  o.connect(g).connect(bus);
  o.start(t); o.stop(t + dur + 0.05);
}
function noise(dur, filter, f0, f1, peak = 0.3, at = 0, bus = sfxBus) {
  const t = ctx.currentTime + at;
  const s = ctx.createBufferSource(), f = ctx.createBiquadFilter(), g = ctx.createGain();
  s.buffer = noiseBuf; f.type = filter;
  f.frequency.setValueAtTime(f0, t);
  f.frequency.exponentialRampToValueAtTime(f1, t + dur);
  env(g, t, 0.004, peak, dur);
  s.connect(f).connect(g).connect(bus);
  s.start(t); s.stop(t + dur + 0.05);
}
function arp(type, freqs, gap, dur, peak) {
  freqs.forEach((f, i) => tone(type, f, f, dur, peak, i * gap));
}

// ── Sound effects ──
const SFX = {
  jump:        () => tone('square', 280, 560, 0.12, 0.12),
  double_jump: () => { tone('square', 420, 840, 0.11, 0.11); tone('sine', 1680, 1680, 0.08, 0.06, 0.05); },
  land:        () => { noise(0.07, 'lowpass', 900, 200, 0.18); tone('sine', 120, 60, 0.08, 0.2); },
  dash:        () => noise(0.25, 'bandpass', 600, 3200, 0.22),
  spark:       () => arp('sine', [1319, 1760], 0.05, 0.12, 0.16),
  checkpoint:  () => arp('triangle', [523, 659, 784, 1047], 0.07, 0.25, 0.2),
  goal:        () => { duck(1.6); arp('triangle', [523, 659, 784, 1047, 1319], 0.1, 0.5, 0.24); arp('sine', [262, 330, 392], 0.1, 0.9, 0.12); },
  slam:        () => { tone('sine', 110, 40, 0.3, 0.35); noise(0.18, 'lowpass', 1200, 150, 0.25); },
  spin:        () => { tone('triangle', 500, 1200, 0.18, 0.14); tone('triangle', 1200, 500, 0.18, 0.12, 0.12); },
  crate_break: () => { noise(0.22, 'bandpass', 1800, 400, 0.3); tone('square', 180, 90, 0.12, 0.1); },
  switch:      () => { tone('square', 880, 880, 0.04, 0.12); tone('square', 1320, 1320, 0.05, 0.1, 0.05); },
  gate_open:   () => tone('sawtooth', 110, 440, 0.6, 0.12),
  fall:        () => tone('sine', 700, 120, 0.5, 0.2),
  zap:         () => { tone('sawtooth', 240, 120, 0.3, 0.16); noise(0.25, 'highpass', 3000, 6000, 0.12); },
  crumble:     () => noise(0.45, 'lowpass', 700, 120, 0.3),
  swap:        () => arp('square', [660, 990], 0.06, 0.07, 0.1),
};

function duck(seconds) {
  const t = ctx.currentTime;
  musicBus.gain.cancelScheduledValues(t);
  musicBus.gain.setTargetAtTime(0.08, t, 0.05);
  musicBus.gain.setTargetAtTime(0.32, t + seconds, 0.3);
}

// ── Music ──
// Each track: tempo, root (MIDI), a scale, a chord loop (scale degrees), a
// lead pattern (indices into the chord, -1 rests) and a voice. 16 steps per
// bar; `swing` delays the off-beats (Drift Docks' sway).
const MAJOR = [0, 2, 4, 5, 7, 9, 11], MINOR = [0, 2, 3, 5, 7, 8, 10], DORIAN = [0, 2, 3, 5, 7, 9, 10];
const TRACKS = {
  menu:   { bpm: 84,  root: 57, scale: MAJOR,  chords: [0, 5, 3, 4], lead: [0, -1, 2, -1, 1, -1, -1, -1], lead_type: 'sine',     pad: true },
  skyway: { bpm: 112, root: 60, scale: MAJOR,  chords: [0, 4, 5, 3], lead: [0, 1, 2, 1, 0, 2, 1, 2],     lead_type: 'square'  },
  clouds: { bpm: 100, root: 65, scale: MAJOR,  chords: [0, 3, 5, 4], lead: [2, -1, 1, -1, 0, -1, 1, 2],   lead_type: 'triangle', pad: true },
  docks:  { bpm: 96,  root: 62, scale: DORIAN, chords: [0, 3, 0, 4], lead: [0, -1, 1, 2, -1, 1, 0, -1],   lead_type: 'triangle', swing: 0.18 },
  spire:  { bpm: 124, root: 57, scale: MINOR,  chords: [0, 5, 2, 6], lead: [0, 2, 1, 2, 0, 2, 1, 0],     lead_type: 'square'  },
  vines:  { bpm: 104, root: 64, scale: DORIAN, chords: [0, 2, 3, 2], lead: [1, -1, 0, -1, 2, -1, 1, -1],  lead_type: 'sine'     },
  bricks: { bpm: 116, root: 55, scale: MAJOR,  chords: [0, 3, 4, 0], lead: [0, 0, 2, -1, 1, -1, 2, 1],    lead_type: 'square'  },
};
const midi = (m) => 440 * Math.pow(2, (m - 69) / 12);
function chordNotes(tr, degree) {
  const s = tr.scale, n = s.length;
  return [0, 2, 4].map((k) => {
    const d = degree + k;
    return tr.root + s[d % n] + 12 * Math.floor(d / n);
  });
}
function note(type, m, t, dur, peak) {
  const o = ctx.createOscillator(), g = ctx.createGain();
  o.type = type; o.frequency.value = midi(m);
  g.gain.setValueAtTime(0.0001, t);
  g.gain.exponentialRampToValueAtTime(peak, t + 0.01);
  g.gain.exponentialRampToValueAtTime(0.0001, t + dur);
  o.connect(g).connect(musicBus); o.start(t); o.stop(t + dur + 0.05);
}
function hat(t) {
  const s = ctx.createBufferSource(), f = ctx.createBiquadFilter(), g = ctx.createGain();
  s.buffer = noiseBuf; f.type = 'highpass'; f.frequency.value = 7000;
  g.gain.setValueAtTime(0.05, t); g.gain.exponentialRampToValueAtTime(0.0001, t + 0.04);
  s.connect(f).connect(g).connect(musicBus); s.start(t); s.stop(t + 0.06);
}
function scheduleStep(tr, i, t) {
  const bar = Math.floor(i / 16) % tr.chords.length, s16 = i % 16;
  const chord = chordNotes(tr, tr.chords[bar]);
  const sixteenth = 60 / tr.bpm / 4;
  if (s16 % 8 === 0) note('triangle', chord[0] - 24, t, sixteenth * 7, 0.22);          // bass
  if (tr.pad && s16 === 0) chord.forEach((m) => note('sine', m - 12, t, sixteenth * 15, 0.05));
  if (s16 % 2 === 0) {
    const k = tr.lead[(s16 / 2) % tr.lead.length];
    if (k >= 0) note(tr.lead_type, chord[k] + 12, t, sixteenth * 1.6, tr.lead_type === 'square' ? 0.05 : 0.08);
  }
  if (!tr.pad && s16 % 4 === 2) hat(t);
}
function tick() {
  const tr = TRACKS[current];
  if (!tr) return;
  const sixteenth = 60 / tr.bpm / 4;
  while (nextTime < ctx.currentTime + 0.12) {
    const swing = tr.swing && step % 2 === 1 ? tr.swing * sixteenth : 0;
    scheduleStep(tr, step, nextTime + swing);
    step += 1; nextTime += sixteenth;
  }
}
function playMusic(name) {
  if (name === current) return;
  if (timer) { clearInterval(timer); timer = null; }
  current = name;
  if (!name || !TRACKS[name] || !ctx) return;
  step = 0; nextTime = ctx.currentTime + 0.05;
  timer = setInterval(tick, 25);
}

// ── The bridge ──
function read(el) {
  const d = el.dataset;
  if (!ctx) return;
  if (d.seq !== lastSeq) {
    const fresh = lastSeq !== null;
    lastSeq = d.seq;
    if (fresh && d.sound === '1') for (const name of (d.sfx || '').split(' ')) if (SFX[name]) SFX[name]();
  }
  const wanted = d.musicOn === '1' ? (d.paused === '1' && d.music !== 'menu' ? null : d.music) : null;
  playMusic(wanted || null);
}

function watch() {
  const el = document.getElementById('forge-audio');
  if (el) read(el);
}
new MutationObserver(watch).observe(document.body, {
  subtree: true, childList: true, attributes: true,
  attributeFilter: ['data-seq', 'data-music', 'data-paused', 'data-sound', 'data-music-on'],
});
const unlock = () => { if (ensure()) watch(); };
window.addEventListener('pointerdown', unlock, { capture: true });
window.addEventListener('keydown', unlock, { capture: true });
