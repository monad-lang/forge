#!/usr/bin/env node
// Render Mo Venture's sound effects and music loops to WAV assets.
//
// This is the source of `games/mo-venture/web/audio/`. The game only names
// events (`jump`, `spark`, ...) and tracks (`skyway`, ...); the page player
// (`web/audio.js`) fetches these files. Rendering them offline, instead of
// synthesizing in the browser, is what lets the effects keep the shapes the
// old `audio.js` had -- frequency sweeps, filtered noise bursts, arpeggios --
// and lets the music live as a real loop.
//
//   node scripts/render-audio.mjs           # (re)write the assets
//   node scripts/render-audio.mjs --check   # fail if they are out of date
//
// No dependencies. Music is 22050 Hz mono: chiptune tops out well below the
// 11 kHz Nyquist and the seven four-bar loops then fit in ~3 MB. Effects are
// 44100 Hz mono. Both are 16-bit PCM, which every browser decodes.
//
// The synthesis reproduces the recipes from the pre-asset `web/audio.js`:
// oscillator notes with exponential frequency ramps, exponential gain
// envelopes, white noise through an RBJ biquad whose cutoff follows an
// exponential ramp, the four-bar chord/lead/bass/hat sequencer, and the
// Docks' swing. Loudness is baked at the old mixer's peaks (master 0.8,
// effects bus 0.7, music bus 0.32 are applied by the page).

import { readFileSync, writeFileSync, mkdirSync, existsSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

const root = join(dirname(fileURLToPath(import.meta.url)), '..');
const outDir = join(root, 'games/mo-venture/web/audio');
const SFX_SR = 44100;
const MUSIC_SR = 22050;
const check = process.argv.includes('--check');

// ── deterministic noise ──
// The old bridge used `Math.random()`; a fixed stream makes regeneration
// reproducible (and `--check` meaningful).
function seededNoise(seed) {
  let s = seed >>> 0 || 1;
  return () => {
    s ^= s << 13; s >>>= 0;
    s ^= s >>> 17;
    s ^= s << 5; s >>>= 0;
    return (s >>> 0) / 4294967296 * 2 - 1;
  };
}
function hash(text) {
  let h = 2166136261;
  for (let i = 0; i < text.length; i++) { h ^= text.charCodeAt(i); h = Math.imul(h, 16777619); }
  return h >>> 0;
}

// ── the old envelopes and waveforms ──
const EPS = 0.0001;
function envAt(tau, attack, peak, dur) {
  if (tau <= 0) return EPS;
  if (tau < attack) return EPS * Math.pow(peak / EPS, tau / attack);
  if (tau < dur) return peak * Math.pow(EPS / peak, (tau - attack) / (dur - attack));
  return EPS;
}
function polyBlep(t, dt) {
  if (t < dt) { const x = t / dt; return x + x - x * x - 1; }
  if (t > 1 - dt) { const x = (t - 1) / dt; return x * x + x + x + 1; }
  return 0;
}
function wave(type, t, dt) {
  if (type === 'sine') return Math.sin(2 * Math.PI * t);
  if (type === 'square') {
    let v = t < 0.5 ? 1 : -1;
    v += polyBlep(t, dt);
    v -= polyBlep((t + 0.5) % 1, dt);
    return v;
  }
  if (type === 'sawtooth') return 2 * t - 1 - polyBlep(t, dt);
  return 2 * Math.abs(2 * t - 1) - 1; // triangle
}

// RBJ biquad, the cookbook coefficients Web Audio's BiquadFilterNode uses.
// Q is the node's default (1); the bandpass is the 0 dB-peak form.
function biquad(type, f, q, sr) {
  const w0 = 2 * Math.PI * Math.min(f, sr * 0.49) / sr;
  const c = Math.cos(w0), s = Math.sin(w0), alpha = s / (2 * q);
  let b0, b1, b2;
  if (type === 'lowpass') { b0 = (1 - c) / 2; b1 = 1 - c; b2 = b0; }
  else if (type === 'highpass') { b0 = (1 + c) / 2; b1 = -(1 + c); b2 = b0; }
  else { b0 = alpha; b1 = 0; b2 = -alpha; }
  const a0 = 1 + alpha, a1 = -2 * c, a2 = 1 - alpha;
  return [b0 / a0, b1 / a0, b2 / a0, a1 / a0, a2 / a0];
}

class Renderer {
  constructor(sr, seconds, seed) {
    this.sr = sr;
    this.out = new Float32Array(Math.ceil(seconds * sr));
    this.noise = seededNoise(seed);
    this.end = 0;
  }

  // One oscillator note. `dur` covers the frequency ramp and the envelope;
  // the source is cut 50 ms later, as the old `tone()` did.
  tone(type, f0, f1, dur, peak = 0.3, at = 0, attack = 0.005) {
    const sr = this.sr;
    const n0 = Math.round(at * sr);
    const n1 = Math.min(this.out.length, Math.round((at + dur + 0.05) * sr));
    let phase = 0;
    for (let n = n0; n < n1; n++) {
      const tau = (n - n0) / sr;
      const f = f1 === f0 ? f0 : f0 * Math.pow(f1 / f0, Math.min(tau, dur) / dur);
      const dt = f / sr;
      this.out[n] += wave(type, phase, dt) * envAt(tau, attack, peak, dur);
      phase += dt; if (phase >= 1) phase -= 1;
    }
    this.end = Math.max(this.end, at + dur + 0.05);
  }

  // A white-noise burst through a swept biquad.
  noiseBurst(dur, filter, f0, f1, peak = 0.3, at = 0, attack = 0.004) {
    const sr = this.sr;
    const n0 = Math.round(at * sr);
    const n1 = Math.min(this.out.length, Math.round((at + dur + 0.05) * sr));
    let x1 = 0, x2 = 0, y1 = 0, y2 = 0;
    for (let n = n0; n < n1; n++) {
      const tau = (n - n0) / sr;
      const f = f0 * Math.pow(f1 / f0, Math.min(tau, dur) / dur);
      const [b0, b1, b2, a1, a2] = biquad(filter, f, 1, sr);
      const x0 = this.noise();
      const y0 = b0 * x0 + b1 * x1 + b2 * x2 - a1 * y1 - a2 * y2;
      x2 = x1; x1 = x0; y2 = y1; y1 = y0;
      this.out[n] += y0 * envAt(tau, attack, peak, dur);
    }
    this.end = Math.max(this.end, at + dur + 0.05);
  }

  // A hat: noise through a fixed highpass, a hard 0.05 start (the old hat
  // had no attack ramp).
  hat(at = 0) {
    const sr = this.sr;
    const n0 = Math.round(at * sr);
    const n1 = Math.min(this.out.length, Math.round((at + 0.06) * sr));
    let x1 = 0, x2 = 0, y1 = 0, y2 = 0;
    for (let n = n0; n < n1; n++) {
      const tau = (n - n0) / sr;
      const [b0, b1, b2, a1, a2] = biquad('highpass', 7000, 1, sr);
      const x0 = this.noise();
      const y0 = b0 * x0 + b1 * x1 + b2 * x2 - a1 * y1 - a2 * y2;
      x2 = x1; x1 = x0; y2 = y1; y1 = y0;
      const g = tau < 0.04 ? 0.05 * Math.pow(EPS / 0.05, tau / 0.04) : EPS;
      this.out[n] += y0 * g;
    }
  }

  arp(type, freqs, gap, dur, peak) {
    freqs.forEach((f, i) => this.tone(type, f, f, dur, peak, i * gap));
  }

  // Trim the near-silent tail (the envelopes end at -80 dB).
  samples() {
    const n = Math.min(this.out.length, Math.ceil((this.end + 0.005) * this.sr));
    return this.out.subarray(0, Math.max(1, n));
  }
}

// ── sound effects ──
// The old `SFX` table, verbatim in shape: every effect is the same mix of
// tones, noise and arpeggios, so the rendered file sounds like the synth.
const SFX = {
  jump:        (r) => r.tone('square', 280, 560, 0.12, 0.12),
  double_jump: (r) => { r.tone('square', 420, 840, 0.11, 0.11); r.tone('sine', 1680, 1680, 0.08, 0.06, 0.05); },
  land:        (r) => { r.noiseBurst(0.07, 'lowpass', 900, 200, 0.18); r.tone('sine', 120, 60, 0.08, 0.2); },
  dash:        (r) => r.noiseBurst(0.25, 'bandpass', 600, 3200, 0.22),
  spark:       (r) => r.arp('sine', [1319, 1760], 0.05, 0.12, 0.16),
  checkpoint:  (r) => r.arp('triangle', [523, 659, 784, 1047], 0.07, 0.25, 0.2),
  goal:        (r) => {
    r.arp('triangle', [523, 659, 784, 1047, 1319], 0.1, 0.5, 0.24);
    r.arp('sine', [262, 330, 392], 0.1, 0.9, 0.12);
  },
  slam:        (r) => { r.tone('sine', 110, 40, 0.3, 0.35); r.noiseBurst(0.18, 'lowpass', 1200, 150, 0.25); },
  spin:        (r) => { r.tone('triangle', 500, 1200, 0.18, 0.14); r.tone('triangle', 1200, 500, 0.18, 0.12, 0.12); },
  crate_break: (r) => { r.noiseBurst(0.22, 'bandpass', 1800, 400, 0.3); r.tone('square', 180, 90, 0.12, 0.1); },
  switch:      (r) => { r.tone('square', 880, 880, 0.04, 0.12); r.tone('square', 1320, 1320, 0.05, 0.1, 0.05); },
  gate_open:   (r) => r.tone('sawtooth', 110, 440, 0.6, 0.12),
  fall:        (r) => r.tone('sine', 700, 120, 0.5, 0.2),
  zap:         (r) => { r.tone('sawtooth', 240, 120, 0.3, 0.16); r.noiseBurst(0.25, 'highpass', 3000, 6000, 0.12); },
  crumble:     (r) => r.noiseBurst(0.45, 'lowpass', 700, 120, 0.3),
  swap:        (r) => r.arp('square', [660, 990], 0.06, 0.07, 0.1),
};

// ── music ──
// Each track: tempo, root (MIDI), a scale, a chord loop (scale degrees), a
// lead pattern (indices into the chord, -1 rests), a voice and an optional
// pad. Sixteen steps per bar; `swing` delays the off-beats.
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

// A four-bar loop, rendered twice and cropped to the second period. The
// second period includes every tail that starts in the first, so the file is
// exactly one steady-state period: concatenating it with itself is seamless.
function renderTrack(name) {
  const tr = TRACKS[name];
  const exact = 64 * (60 / tr.bpm / 4) * MUSIC_SR;
  const loopLen = Math.round(exact);
  const sixteenth = loopLen / MUSIC_SR / 64;
  const total = loopLen * 2;
  const r = new Renderer(MUSIC_SR, total / MUSIC_SR, hash(name));
  r.out = new Float32Array(total);

  for (let i = 0; i < 128; i++) {
    const bar = Math.floor(i / 16) % tr.chords.length, s16 = i % 16;
    const chord = chordNotes(tr, tr.chords[bar]);
    const swing = tr.swing && i % 2 === 1 ? tr.swing * sixteenth : 0;
    const t = i * sixteenth + swing;
    if (s16 % 8 === 0) r.tone('triangle', midi(chord[0] - 24), midi(chord[0] - 24), sixteenth * 7, 0.22, t, 0.01);
    if (tr.pad && s16 === 0) chord.forEach((m) => r.tone('sine', midi(m - 12), midi(m - 12), sixteenth * 15, 0.05, t, 0.01));
    if (s16 % 2 === 0) {
      const k = tr.lead[(s16 / 2) % tr.lead.length];
      if (k >= 0) r.tone(tr.lead_type, midi(chord[k] + 12), midi(chord[k] + 12), sixteenth * 1.6, tr.lead_type === 'square' ? 0.05 : 0.08, t, 0.01);
    }
    if (!tr.pad && s16 % 4 === 2) r.hat(t);
  }
  return r.out.subarray(loopLen, total);
}

// ── WAV ──
function wav(samples, sr) {
  const data = Buffer.alloc(samples.length * 2);
  let peak = 0;
  for (let i = 0; i < samples.length; i++) {
    const v = Math.max(-1, Math.min(1, samples[i]));
    peak = Math.max(peak, Math.abs(v));
    data.writeInt16LE(Math.round(v * 32767), i * 2);
  }
  const header = Buffer.alloc(44);
  header.write('RIFF', 0);
  header.writeUInt32LE(36 + data.length, 4);
  header.write('WAVE', 8);
  header.write('fmt ', 12);
  header.writeUInt32LE(16, 16);
  header.writeUInt16LE(1, 20);          // PCM
  header.writeUInt16LE(1, 22);          // mono
  header.writeUInt32LE(sr, 24);
  header.writeUInt32LE(sr * 2, 28);     // byte rate
  header.writeUInt16LE(2, 32);          // block align
  header.writeUInt16LE(16, 34);         // bits
  header.write('data', 36);
  header.writeUInt32LE(data.length, 40);
  return { bytes: Buffer.concat([header, data]), peak };
}

function emit(rel, samples, sr) {
  const { bytes, peak } = wav(samples, sr);
  const file = join(outDir, rel);
  const secs = (samples.length / sr).toFixed(2);
  if (peak > 0.99) console.warn(`  ! ${rel} peaks at ${peak.toFixed(3)} (clipping)`);
  if (check) {
    if (!existsSync(file)) { console.error(`missing ${rel}`); return false; }
    if (!readFileSync(file).equals(bytes)) { console.error(`stale ${rel}`); return false; }
    console.log(`ok ${rel} (${secs}s)`);
    return true;
  }
  mkdirSync(dirname(file), { recursive: true });
  writeFileSync(file, bytes);
  console.log(`${rel}  ${secs}s  peak ${peak.toFixed(2)}  ${(bytes.length / 1024).toFixed(0)} KiB`);
  return true;
}

let all = true;
for (const name of Object.keys(SFX)) {
  const r = new Renderer(SFX_SR, 2.0, hash(`sfx:${name}`));
  SFX[name](r);
  all = emit(`sfx/${name}.wav`, r.samples(), SFX_SR) && all;
}
for (const name of Object.keys(TRACKS)) {
  all = emit(`music/${name}.wav`, renderTrack(name), MUSIC_SR) && all;
}
if (!all) process.exit(1);
