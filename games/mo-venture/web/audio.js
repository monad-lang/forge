// Mo Venture's music sequencer: Web Audio, no asset files.
//
// Sound effects are NOT here: the game's step writes names into its HUD
// (`src/sound.mo`), `forge_app` maps them to `SoundFx` values, and oak's
// runtime plays them (`Command.sound`). This module only sequences the
// background music, reading the hidden element the Oak view renders:
//
//   <span id="forge-audio" data-music data-paused data-music-on>
//
// `data-music` names the track for the screen, `data-paused` is "1" off the
// play screen, and `data-music-on` is the player's switch. See ../AUDIO.md.
//
// Browsers only start audio after a gesture, so the context is created on
// the first pointer or key press (the start screen's Play is one).

let ctx = null;
let master, musicBus, noiseBuf;
let current = null;           // the playing track's name
let timer = null;             // the sequencer's tick
let step = 0, nextTime = 0;

function ensure() {
  if (!ctx) {
    const AC = window.AudioContext || window.webkitAudioContext;
    if (!AC) return false;
    ctx = new AC();
    master = ctx.createGain(); master.gain.value = 0.8; master.connect(ctx.destination);
    musicBus = ctx.createGain(); musicBus.gain.value = 0.32; musicBus.connect(master);
    noiseBuf = ctx.createBuffer(1, ctx.sampleRate, ctx.sampleRate);
    const d = noiseBuf.getChannelData(0);
    for (let i = 0; i < d.length; i++) d[i] = Math.random() * 2 - 1;
  }
  if (ctx.state === 'suspended') ctx.resume();
  return true;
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
  const wanted = d.musicOn === '1' ? (d.paused === '1' && d.music !== 'menu' ? null : d.music) : null;
  playMusic(wanted || null);
}

function watch() {
  const el = document.getElementById('forge-audio');
  if (el) read(el);
}
new MutationObserver(watch).observe(document.body, {
  subtree: true, childList: true, attributes: true,
  attributeFilter: ['data-music', 'data-paused', 'data-music-on'],
});
const unlock = () => { if (ensure()) watch(); };
window.addEventListener('pointerdown', unlock, { capture: true });
window.addEventListener('keydown', unlock, { capture: true });
