#!/usr/bin/env node
// Mo Venture (games/mo-venture) over monad's stub DOM and recording stub
// WebGL. Staged and run by scripts/web-smoke.sh:
//
//   node target/web/mo-venture/smoke/mo_venture_smoke.mjs target/web/mo-venture/app.wasm [webgl2|webgl1|webgl1-nodepth|none]
//
// It reads the game through the Oak-rendered HUD (`#hud-sparks`, `#hud-time`,
// `#hud-falls`, `#hud-message` and the hidden `#hud-pos` "x y z"). Checks, in order:
//   - mount and setup: two programs, three meshes; the HUD appears;
//   - shadows: frame 1 builds the shadow map (depth texture, framebuffer,
//     depth program); each frame then renders the casters depth-only into
//     it before the main pass. `webgl1-nodepth` (WebGL1 without
//     WEBGL_depth_texture) builds none and draws lit without shadows;
//   - idle: Mo stands still on the start island;
//   - keys: holding W runs Mo into the level (-z); Space jumps and lands;
//   - autopilot: P hands Mo to the route bot, which climbs the stairs and
//     collects sparks without falling;
//   - context loss: a lost frame draws nothing; restore draws again;
//   - heap: a further LONG_FRAMES frames (default 900, 15 s of play) keep
//     the wasm memory under HEAP_CEILING_MIB (default 256). The game makes
//     about 11 MB of garbage per frame; before monad's web collector
//     (PLAN.md gap G13, closed) this ran out of the 4 GB heap by frame ~360.

import { readFile } from 'node:fs/promises';
import { readFileSync, existsSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { imports } from '../web.js';
import { host } from '../web_runtime.js';
import { installDocument, body, fail, stub } from './stub_dom.mjs';
import { installGl, glStub } from './stub_gl.mjs';

const path = process.argv[2];
const mode = process.argv[3] || 'webgl2';
if (!path) {
  console.error('usage: node mo_venture_smoke.mjs <app.wasm> [webgl2|webgl1|webgl1-nodepth|none]');
  process.exit(2);
}

installDocument();
// The page asks who is signed in (`/api/me`) and loads the shipped levels
// (`/levels/<n>.gltf`) at start. There is no broker here: `/api/me` is a
// 404 (the start screen says "offline"), and the level files are served
// from the build directory, so the shipped files are what the game plays.
const ORIGIN = 'http://127.0.0.1:8080';
globalThis.location.origin = ORIGIN;
const fetched = [];
const encoder = new TextEncoder();
globalThis.fetch = async (url) => {
  const u = String(url);
  fetched.push(u);
  let status = 404;
  let text = '{"error":"not_found","message":"no broker"}';
  const m = u.match(/\/levels\/(\d+)\.gltf$/);
  if (m) {
    const file = join(dirname(path), 'levels', `${m[1]}.gltf`);
    if (existsSync(file)) { status = 200; text = readFileSync(file, 'utf8'); }
  }
  const body = encoder.encode(text);
  return {
    ok: status === 200,
    status,
    headers: { forEach: () => {} },
    arrayBuffer: async () => body.buffer.slice(body.byteOffset, body.byteOffset + body.byteLength),
  };
};
// The page is a touch page on a phone; the checks below include the stick.
// (The stub's matchMedia reads this map at call time.) `TOUCH=0` runs the
// desktop (help-panel) page instead.
const touch = process.env.TOUCH !== '0';
if (touch) {
  stub.mediaMatches['(pointer: coarse)'] = true;
  stub.mediaMatches['(any-pointer: coarse)'] = true;
}
installGl({ dpr: 1, clientWidth: 640, clientHeight: 360 });
glStub.mode = mode === 'webgl1-nodepth' ? 'webgl1' : mode;
glStub.noDepthTexture = mode === 'webgl1-nodepth';
const shadows = mode !== 'webgl1-nodepth';

function byId(id) {
  const walk = (n) => {
    if (n.attrs && n.attrs.id === id) return n;
    for (const c of n.childNodes || []) {
      const found = walk(c);
      if (found) return found;
    }
    return null;
  };
  return walk(body);
}

const bytes = await readFile(path);
const { instance } = await WebAssembly.instantiate(bytes, imports);
host.bind(instance);
host.set_root('#app');
instance.exports.oak_mount();

const canvas = byId('forge');
if (!canvas || canvas.tagName !== 'CANVAS') fail('mount did not create <canvas id="forge">');

const count = (calls, name) => calls.filter((c) => c[0] === name).length;

let pending = null;
globalThis.requestAnimationFrame = (cb) => { pending = cb; };
let now = 1000;
let gl = null;
function frame() {
  if (typeof pending !== 'function') fail('the frame loop is not scheduled');
  const cb = pending;
  pending = null;
  const before = gl ? gl.calls.length : 0;
  cb(now);
  now += 16;
  return gl ? gl.calls.slice(before) : [];
}
function frames(n) { for (let i = 0; i < n; i++) frame(); }

host.start_ticks(instance);
// Setup is the first frame's `after_render` effect (`oak_mount` only builds
// the DOM), so the WebGL context and its programs exist after one tick.
frame();

if (mode === 'none') {
  // The failure is reported as a message the next batch folds in.
  frames(2);
  const status = byId('forge-status');
  if (!status || !status.textContent.includes('no WebGL context')) {
    fail(`no-WebGL status: ${JSON.stringify(status && status.textContent)}`);
  }
  console.log(`ok: ${path} [none] -> the missing context is reported`);
  process.exit(0);
}

gl = glStub.contexts[0];
if (!gl) fail('setup did not create a WebGL context');
if (count(gl.calls, 'linkProgram') !== 2) fail(`setup linked ${count(gl.calls, 'linkProgram')} programs`);
if (count(gl.calls, 'bufferData') !== 6) fail(`setup made ${count(gl.calls, 'bufferData')} bufferData calls, want 6 (3 meshes)`);

function text(n) { return n ? n.textContent : ''; }
const hud = (k) => {
  const n = byId('hud-' + k);
  return n ? n.textContent.trim() : undefined;
};
// The HUD lands in the model the batch after the frame that made it (the
// frame effect returns a message), so give the first frames a moment.
function settle(n) { frames(n); }
const pos = () => (hud('pos') || '').split(' ').map(Number);

// ── start screen ──
// The page boots on the start screen: the level list, Play, the co-op
// block (offline here) and nothing drawn (the game is paused behind it).
frames(6);
await new Promise((r) => setTimeout(r, 20));
frames(6);
if (!byId('start')) fail('the page did not boot on the start screen');
for (let i = 0; i < 6; i++) if (!byId('level-' + i)) fail(`the start screen lists no level ${i + 1}`);
if (!byId('start-play')) fail('the start screen has no Play button');
const account = byId('account');
if (!account || !/Offline/.test(text(account))) fail(`with no broker the account line says ${JSON.stringify(account && text(account))}`);
// Only the picked level's file is fetched (level 1 at start; another one
// when the player picks it), so a phone parses one file at a time.
const levelFetches = fetched.filter((u) => /\/levels\/\d+\.gltf$/.test(u));
if (levelFetches.length !== 1 || !levelFetches[0].endsWith('/levels/1.gltf')) fail(`the page fetched level files ${JSON.stringify(levelFetches)}, want just 1.gltf`);
byId('level-2').fire('click', { button: 0 });
frames(2);
await new Promise((r) => setTimeout(r, 20));
frames(2);
if (!fetched.some((u) => u.endsWith('/levels/3.gltf'))) fail('picking level 3 did not fetch its file');
byId('level-0').fire('click', { button: 0 });
frames(1);
byId('start-play').fire('click', { button: 0 });

// ── mount ──
// The first frame that draws is frame 1 for every check below.
let f1 = null;
for (let i = 0; i < 5; i++) {
  const f = frame();
  if (count(f, 'drawElements') > 0) { f1 = f; break; }
}
if (!f1) fail('the game never drew after Play');
if (byId('start')) fail('Play did not leave the start screen');
if (count(f1, 'drawElements') < 40) fail(`frame 1 drew ${count(f1, 'drawElements')} meshes, want the whole level`);
settle(4);
if (hud('sparks') !== '0/20') fail(`HUD sparks ${JSON.stringify(hud('sparks'))}, want "0/20"`);

// ── shadows ──
if (count(f1, 'createFramebuffer') !== (shadows ? 1 : 0)) fail(`frame 1 made ${count(f1, 'createFramebuffer')} framebuffers`);
if (shadows) {
  if (count(f1, 'checkFramebufferStatus') !== 1) fail('the shadow framebuffer was not checked');
  if (count(f1, 'linkProgram') !== 1) fail(`frame 1 linked ${count(f1, 'linkProgram')} programs, want the depth program`);
}
{
  const f = frame();
  const binds = f.filter((c) => c[0] === 'bindFramebuffer');
  const main = f.length - f.slice().reverse().findIndex((c) => c[0] === 'bindFramebuffer');
  const mainDraws = shadows ? count(f.slice(main), 'drawElements') : count(f, 'drawElements');
  if (shadows) {
    if (binds.length !== 2 || binds[0][2] === null || binds[1][2] !== null) fail(`shadow frame framebuffer binds: ${JSON.stringify(binds)}`);
    if (count(f, 'colorMask') !== 2 || count(f, 'polygonOffset') !== 1) fail('the depth pass did not mask colour and offset depth');
    const casters = count(f, 'drawElements') - mainDraws;
    if (!(casters >= 30 && casters < mainDraws)) fail(`depth pass drew ${casters} casters for ${mainDraws} draws`);
  } else if (binds.length !== 0 || count(f, 'colorMask') !== 0) fail('a shadow pass ran without depth textures');
  if (mainDraws < 40) fail(`the main pass drew ${mainDraws} meshes`);
}

// ── idle ──
frames(20);
const [x0, y0, z0] = pos();
if (!(Math.abs(z0 - 1.5) < 0.05 && Math.abs(y0 - 0.71) < 0.05)) fail(`idle Mo at ${hud('pos')}, want about 0 0.71 1.5`);

// ── keys ──
window.fire('keydown', { code: 'KeyW', key: 'w' });
frames(25);
window.fire('keyup', { code: 'KeyW', key: 'w' });
frames(15);
const [, , z1] = pos();
if (!(z1 < z0 - 2.0)) fail(`holding W moved Mo from z ${z0} to ${z1}, want at least 2 units into the level`);

// The page is the Oak program: window subscriptions are `WebEvent -> Msg`
// and cannot ask the host to preventDefault (Oak's `Subscription.window` has
// no flags). The page is full-screen with `overflow: hidden`, so Space does
// not scroll it; the jump below is the check that the key reached the game.
window.fire('keydown', { code: 'Space', key: ' ' });
frames(12);
const [, yUp] = pos();
window.fire('keyup', { code: 'Space', key: ' ' });
frames(40);
const [, yDown] = pos();
if (!(yUp > y0 + 0.8)) fail(`Space lifted Mo only to y ${yUp}`);
if (!(Math.abs(yDown - y0) < 0.05)) fail(`after the jump Mo is at y ${yDown}, want back on the ground`);

// ── autopilot ──
const sparksBefore = Number((hud('sparks') || '0/').split('/')[0]);
window.fire('keydown', { code: 'KeyP', key: 'p' });
frame();
window.fire('keyup', { code: 'KeyP', key: 'p' });
frames(110);
const [, yBot, zBot] = pos();
const sparksAfter = Number((hud('sparks') || '0/').split('/')[0]);
if (!(zBot < -6 && yBot > 1.8)) fail(`the autopilot did not climb the stairs (at ${hud('pos')})`);
if (!(sparksAfter >= sparksBefore + 3)) fail(`the autopilot collected ${sparksAfter - sparksBefore} sparks`);
if (hud('falls') !== '0') fail(`the autopilot fell ${hud('falls')} times`);

// ── touch stick ──
// Hand control back to the player, then check the stick: it must be
// stick-local (the knob is pointer-events:none), owned by one pointer, and
// released by its leave/cancel handlers.
if (touch) {
window.fire('keydown', { code: 'KeyP', key: 'p' });
frame();
window.fire('keyup', { code: 'KeyP', key: 'p' });
frames(20);
const stick = byId('stick');
const jumpBtn = byId('t-jump');
if (!stick || !jumpBtn) fail('the touch UI is missing despite a coarse pointer');
// The stick only reads stick-local offsets when the knob cannot be the
// pointer's target (it is the child whose centre a thumb lands on).
let styleText = '';
{
  const walk = (n) => {
    if (n.tagName === 'STYLE') styleText += n.textContent;
    for (const c of n.childNodes || []) walk(c);
  };
  walk(body);
}
if (!/\.knob\s*\{[^}]*pointer-events:\s*none/.test(styleText)) {
  fail('the knob is still a pointer target (missing pointer-events:none)');
}
const zt0 = pos()[2];
stick.fire('pointerdown', { pointerId: 7, pointerType: 'touch', buttons: 1, offsetX: 78, offsetY: 78 });
frames(10);
if (Math.abs(pos()[2] - zt0) >= 0.05) fail(`a centred stick moved Mo (z ${zt0} -> ${pos()[2]})`);
stick.fire('pointermove', { pointerId: 7, pointerType: 'touch', buttons: 1, offsetX: 78, offsetY: 20 });
frames(10);
const zt1 = pos()[2];
if (!(zt1 < zt0 - 0.3)) fail(`the stick up did not move Mo (z ${zt0} -> ${zt1})`);
// A second finger on JUMP must not release the stick.
jumpBtn.fire('pointerdown', { pointerId: 8, pointerType: 'touch', buttons: 1 });
frames(4);
jumpBtn.fire('pointerup', { pointerId: 8, pointerType: 'touch', buttons: 0 });
frames(8);
const zt2 = pos()[2];
if (!(zt2 < zt1 - 0.1)) fail(`lifting JUMP released the stick (z ${zt1} -> ${zt2})`);
// A mouse hover (no button) must not steer, even with the opposite offset.
stick.fire('pointermove', { pointerId: 1, pointerType: 'mouse', buttons: 0, offsetX: 78, offsetY: 130 });
frames(8);
const zt3 = pos()[2];
if (!(zt3 < zt2 - 0.1)) fail(`a mouse hover steered the stick (z ${zt2} -> ${zt3})`);
// Leaving the stick releases it (this handler used to be dead).
stick.fire('pointerleave', { pointerId: 7, pointerType: 'touch' });
frames(20);
const zr = pos()[2];
frames(10);
if (Math.abs(pos()[2] - zr) >= 0.1) fail(`the stick stayed held after pointerleave (z ${zr} -> ${pos()[2]})`);
}

// ── context loss and restore ──
glStub.lost = true;
if (count(frame(), 'drawElements') !== 0) fail('a lost context was drawn to');
glStub.lost = false;
const back = frame();
if (count(back, 'linkProgram') !== (shadows ? 3 : 2) || count(back, 'drawElements') < 30) fail('the restored context did not draw the level');
if (count(back, 'createFramebuffer') !== (shadows ? 1 : 0)) fail('the restored context did not rebuild the shadow map');

// ── heap: garbage is collected ──
const memory = instance.exports.memory;
const mib = (b) => (b / 1048576).toFixed(1);
const longFrames = Number(process.env.LONG_FRAMES || 900);
const ceiling = Number(process.env.HEAP_CEILING_MIB || 256) * 1048576;
let peak = memory.buffer.byteLength;
gl.calls.length = 0;
const loopStart = Date.now();
for (let i = 0; i < longFrames; i++) {
  frame();
  if (gl.calls.length > 100000) gl.calls.length = 0;
  peak = Math.max(peak, memory.buffer.byteLength);
}
const msPerFrame = (Date.now() - loopStart) / longFrames;
if (peak > ceiling) fail(`wasm memory reached ${mib(peak)} MiB over ${longFrames} frames (ceiling ${mib(ceiling)} MiB)`);

console.log(`ok: ${path} [${mode}] -> setup, HUD, idle, run, jump, touch stick, autopilot up the stairs (sparks ${hud('sparks')}), loss + restore, ${longFrames} more frames at ${msPerFrame.toFixed(2)} ms/frame, peak ${mib(peak)} MiB`);
