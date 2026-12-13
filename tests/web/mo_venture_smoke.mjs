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
//   - the goal ends the level: level 3's goal is moved next to its start, so
//     walking in shows the finish card (stars, scores, NEXT), freezes Mo and
//     NEXT starts level 4;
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
import { installGl, glStub, finishImages } from './stub_gl.mjs';

const path = process.argv[2];
const mode = process.argv[3] || 'webgl2';
if (!path) {
  console.error('usage: node mo_venture_smoke.mjs <app.wasm> [webgl2|webgl1|webgl1-nodepth|none]');
  process.exit(2);
}

installDocument();
// The page asks who is signed in (`/api/me`) and loads the shipped levels
// (`/levels/<n>.glb`) at start. There is no broker here: `/api/me` is a
// 404 (the start screen says "offline"), and the level files are served
// from the build directory, so the shipped files are what the game plays.
const ORIGIN = process.env.ORIGIN || 'http://127.0.0.1:8080';
const LOCAL = /^http:\/\/(127\.0\.0\.1|localhost)/.test(ORIGIN);
globalThis.location.origin = ORIGIN;
const fetched = [];
const encoder = new TextEncoder();
// Level 3 is the finish check's level (see the end of this file): its goal is
// moved to just past its start, so walking in from the spawn ends the level
// in a few frames instead of a full playthrough. The page fetches this file
// only when its start-screen card is clicked, which the level-list check does.
function goal_next_to_start(text) {
  const doc = JSON.parse(text);
  const start = doc.nodes.find((n) => n.extras && n.extras.mo === 'start');
  const goal = doc.nodes.find((n) => n.extras && n.extras.mo === 'goal');
  const [x, y, z] = start.translation;
  goal.translation = [x, y + 0.6, z - 3];
  return doc;
}
// The shipped levels are Binary glTF: a header, a JSON chunk and a BIN chunk.
// Patching the goal means decoding the JSON chunk, editing it and reassembling
// the file with the ORIGINAL BIN chunk (the geometry is untouched).
const GLB_JSON = 0x4e4f534a;
const GLB_BIN = 0x004e4942;
function patch_glb_goal(buf) {
  const total = buf.readUInt32LE(8);
  let off = 12;
  let jsonLen = 0;
  let bin = Buffer.alloc(0);
  while (off < total) {
    const len = buf.readUInt32LE(off);
    const type = buf.readUInt32LE(off + 4);
    const data = buf.subarray(off + 8, off + 8 + len);
    if (type === GLB_JSON) jsonLen = len;
    if (type === GLB_BIN) bin = data;
    off += 8 + len;
  }
  const doc = goal_next_to_start(buf.subarray(20, 20 + jsonLen).toString('utf8').trimEnd());
  let json = Buffer.from(JSON.stringify(doc), 'utf8');
  while (json.length % 4 !== 0) json = Buffer.concat([json, Buffer.from(' ')]);
  const header = Buffer.alloc(12);
  header.writeUInt32LE(0x46546c67, 0);
  header.writeUInt32LE(2, 4);
  header.writeUInt32LE(12 + 8 + json.length + 8 + bin.length, 8);
  const jc = Buffer.alloc(8);
  jc.writeUInt32LE(json.length, 0);
  jc.writeUInt32LE(GLB_JSON, 4);
  const bc = Buffer.alloc(8);
  bc.writeUInt32LE(bin.length, 0);
  bc.writeUInt32LE(GLB_BIN, 4);
  return Buffer.concat([header, jc, json, bc, bin]);
}
globalThis.fetch = async (url) => {
  const u = String(url);
  fetched.push(u);
  let status = 404;
  let bytes = encoder.encode('{"error":"not_found","message":"no broker"}');
  if (u.endsWith('/levels/index.json')) {
    const file = join(dirname(path), 'levels', 'index.json');
    if (existsSync(file)) {
      status = 200;
      bytes = readFileSync(file);
    }
  } else if (u.endsWith('/models/models.glb')) {
    const file = join(dirname(path), 'models', 'models.glb');
    if (existsSync(file)) {
      status = 200;
      bytes = readFileSync(file);
    }
  } else {
    const m = u.match(/\/levels\/(\d+)\.glb$/);
    if (m) {
      const file = join(dirname(path), 'levels', `${m[1]}.glb`);
      if (existsSync(file)) {
        status = 200;
        const raw = readFileSync(file);
        bytes = m[1] === '3' ? patch_glb_goal(raw) : raw;
      }
    }
  }
  return {
    ok: status === 200,
    status,
    headers: { forEach: () => {} },
    arrayBuffer: async () => bytes.buffer.slice(bytes.byteOffset, bytes.byteOffset + bytes.byteLength),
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
// The page queues its content fetches on the first frame and waits for
// `models.glb` before its first setup (so the renderer is created with the
// model meshes — there is no placeholder frame and no second setup). Drive
// frames until that setup runs: a context appears, or `[none]` reports the
// missing context in `#forge-status`.
frame();
for (let i = 0; i < 200 && glStub.contexts.length === 0 && !byId('forge-status'); i++) {
  await new Promise((r) => setTimeout(r, 5));
  frame();
}

// ── audio assets ──
// `web/audio.js` fetches these by name; the build must carry every rendered
// file (scripts/render-audio.mjs) as a WAV.
const SFX = ['jump', 'double_jump', 'land', 'dash', 'spark', 'checkpoint', 'goal',
  'slam', 'spin', 'crate_break', 'switch', 'gate_open', 'fall', 'zap', 'crumble', 'swap'];
const TRACKS = ['menu', 'skyway', 'clouds', 'docks', 'spire', 'vines', 'bricks'];
const audioDir = join(dirname(path), 'audio');
for (const [dir, names] of [['sfx', SFX], ['music', TRACKS]]) {
  for (const name of names) {
    const file = join(audioDir, dir, `${name}.wav`);
    if (!existsSync(file)) fail(`missing audio asset ${file}`);
    const bytes = readFileSync(file);
    if (bytes.subarray(0, 4).toString() !== 'RIFF' || bytes.subarray(8, 12).toString() !== 'WAVE') {
      fail(`audio asset ${file} is not a WAV`);
    }
    if (bytes.length < 44 + 64) fail(`audio asset ${file} is empty`);
  }
}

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
// The base cube/sphere/cylinder plus the models' meshes (one per
// primitive/material pair); each is two buffers (vertices, indices).
if (count(gl.calls, 'bufferData') < 6) fail(`setup made ${count(gl.calls, 'bufferData')} bufferData calls, want the base and model meshes`);
if (count(gl.calls, 'createTexture') < 6) fail(`setup created ${count(gl.calls, 'createTexture')} textures, want the six surface textures`);
// Resolve the stub images before Play; the first drawing frame then uploads
// them (and later frames must not upload again).
finishImages();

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
for (let i = 0; i < 10; i++) if (!byId('level-' + i)) fail(`the start screen lists no level ${i + 1}`);
if (!byId('start-play')) fail('the start screen has no Play button');
const account = byId('account');
if (!account || !/Offline/.test(text(account))) fail(`with no broker the account line says ${JSON.stringify(account && text(account))}`);
// Only the picked level's file is fetched (level 1 at start; another one
// when the player picks it), plus the roster index, so a phone parses one
// level at a time.
const levelFetches = fetched.filter((u) => /\/levels\/\d+\.glb$/.test(u));
if (levelFetches.length !== 1 || !levelFetches[0].endsWith('/levels/1.glb')) fail(`the page fetched level files ${JSON.stringify(levelFetches)}, want just 1.glb`);
if (!fetched.some((u) => u.endsWith('/levels/index.json'))) fail('the page did not fetch the level roster');
if (!fetched.some((u) => u.endsWith('/models/models.glb'))) fail('the page did not fetch the model library');
byId('level-2').fire('click', { button: 0 });
frames(2);
await new Promise((r) => setTimeout(r, 20));
frames(2);
if (!fetched.some((u) => u.endsWith('/levels/3.glb'))) fail('picking level 3 did not fetch its file');
byId('level-0').fire('click', { button: 0 });
frames(1);
byId('start-play').fire('click', { button: 0 });
// The setup wait above already settled models.glb (the first setup is
// deferred until it arrives), so Play starts on the next frame: the first
// drawn frame is still the one the checks below call frame 1.

// On a real host the autopilot is not offered: no AUTO, and P does nothing.
if (!LOCAL) {
  frames(40);
  if (byId('t-pilot')) fail('AUTO is shown on a page served from a real host');
  const before = byId('hud-pos') ? byId('hud-pos').textContent : '';
  window.fire('keydown', { code: 'KeyP', key: 'p' });
  frames(2);
  window.fire('keyup', { code: 'KeyP', key: 'p' });
  frames(60);
  const after = byId('hud-pos') ? byId('hud-pos').textContent : '';
  if (before !== after) fail(`P moved Mo on a real host (${before} -> ${after})`);
  console.log(`ok: ${path} [${mode}] -> on ${ORIGIN}: no AUTO, P ignored`);
  process.exit(0);
}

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
{
  // The texture upload happens on the first drawn frame after the images
  // resolve; with the model library preloaded that can be one frame before
  // the harness starts looking, so check the cumulative stream.
  const uploads = gl.calls.filter((c) => c[0] === 'texImage2D');
  if (uploads.length < 1) fail('the game uploaded no surface texture');
  if (!uploads.some((c) => JSON.stringify(c).includes('textures/grass.png'))) fail(`uploaded ${JSON.stringify(uploads)}, want textures/grass.png`);
}
{
  const f = frame();
  const again = f.filter((c) => c[0] === 'texImage2D' && JSON.stringify(c).includes('/textures/'));
  if (again.length !== 0) fail(`a ready surface texture was uploaded twice: ${JSON.stringify(again)}`);
}
settle(4);
if (hud('sparks') !== '0/25') fail(`HUD sparks ${JSON.stringify(hud('sparks'))}, want "0/25"`);

// ── shadows ──
if (count(f1, 'createFramebuffer') !== (shadows ? 1 : 0)) fail(`frame 1 made ${count(f1, 'createFramebuffer')} framebuffers`);
if (shadows && count(f1, 'checkFramebufferStatus') !== 1) fail('the shadow framebuffer was not checked');
// Frame 1 links the space sky's program (and the depth program with shadows),
// and draws the sky as one full-screen triangle before the scene.
if (count(f1, 'linkProgram') !== (shadows ? 2 : 1)) fail(`frame 1 linked ${count(f1, 'linkProgram')} programs, want the sky${shadows ? ' and depth' : ''} program(s)`);
{
  const n = f1.map((c) => c[0]);
  const sky = n.indexOf('drawArrays');
  if (count(f1, 'drawArrays') !== 1) fail(`frame 1 drew the sky ${count(f1, 'drawArrays')} times`);
  if (!(sky >= 0 && sky < n.lastIndexOf('drawElements'))) fail('the sky was not drawn before the scene');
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
// Sound: the jump and the landing reached the audio bridge's element.
{
  const a = byId('forge-audio');
  if (!a || !(Number(a.attrs['data-seq']) >= 1)) fail(`the audio element saw no sound events (data-seq ${a && a.attrs['data-seq']})`);
  if (a.attrs['data-music'] !== 'skyway') fail(`the music for the Skyway is ${JSON.stringify(a.attrs['data-music'])}`);
}
if (!(Math.abs(yDown - y0) < 0.05)) fail(`after the jump Mo is at y ${yDown}, want back on the ground`);

// ── autopilot ──
// The page is served from 127.0.0.1, so the developer's AUTO button is there
// (the ORIGIN=https://... run below checks it is not on a real host).
if (touch && !byId('t-pilot')) fail('AUTO is missing on a page served from this machine');
const sparksBefore = Number((hud('sparks') || '0/').split('/')[0]);
window.fire('keydown', { code: 'KeyP', key: 'p' });
frame();
window.fire('keyup', { code: 'KeyP', key: 'p' });
frames(110);
const [, yBot, zBot] = pos();
const sparksAfter = Number((hud('sparks') || '0/').split('/')[0]);
const sparksAtAutopilot = hud('sparks');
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
if (count(back, 'linkProgram') !== (shadows ? 4 : 3) || count(back, 'drawElements') < 30) fail('the restored context did not draw the level');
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

// ── the goal ends the level ──
// Level 3's file (fetched when its start-screen card was clicked above) has
// its goal just past its start, so walking in finishes it. The level key 3
// switches to it; reaching the goal must end the level: the finish card with
// the run's stars and scores, a NEXT button, and a frozen Mo behind it.
window.fire('keydown', { code: 'Digit3', key: '3' });
frame();
window.fire('keyup', { code: 'Digit3', key: '3' });
frames(3);
window.fire('keydown', { code: 'KeyW', key: 'w' });
let fin = null;
for (let i = 0; i < 180 && !(fin = byId('finish-dialog')); i++) frame();
window.fire('keyup', { code: 'KeyW', key: 'w' });
if (!fin) fail(`reaching the goal did not show #finish-dialog (title ${text(byId('hud-title'))})`);
{
  const levelLine = text(byId('finish-level'));
  if (!levelLine.includes('Drift Docks') || !levelLine.includes('/10')) {
    fail(`the finish card's level line is ${JSON.stringify(levelLine)}`);
  }
  // Only the start's spark, and no fall: the goal plus the clean run.
  const stars = text(byId('finish-stars'));
  const filled = (stars.match(/★/g) || []).length;
  const want = 1 + (hud('falls') === '0' ? 1 : 0);
  if (filled !== want) fail(`the finish card shows ${filled} stars (${stars}), want ${want}`);
  if (text(byId('finish-sparks')) !== hud('sparks')) fail('the finish card sparks differ from the HUD');
  if (text(byId('finish-time')) !== hud('time')) fail('the finish card time differs from the HUD');
  if (text(byId('finish-falls')) !== hud('falls')) fail('the finish card falls differ from the HUD');
  if (!byId('finish-next')) fail('the finish card has no NEXT button');
}
// The level has ended: W does not move Mo behind the card.
{
  const before = hud('pos');
  window.fire('keydown', { code: 'KeyW', key: 'w' });
  frames(20);
  window.fire('keyup', { code: 'KeyW', key: 'w' });
  if (hud('pos') !== before) fail(`the ended level still moves Mo (${before} -> ${hud('pos')})`);
}
// NEXT starts the next level.
byId('finish-next').fire('click', { button: 0 });
frames(4);
if (byId('finish-dialog')) fail('NEXT did not leave the finish card');
if (!/Sun Spire/.test(text(byId('hud-title')))) fail(`NEXT did not start the next level (${text(byId('hud-title'))})`);

console.log(`ok: ${path} [${mode}] -> setup, HUD, idle, run, jump, touch stick, autopilot up the stairs (sparks ${sparksAtAutopilot}), loss + restore, ${longFrames} more frames at ${msPerFrame.toFixed(2)} ms/frame, peak ${mib(peak)} MiB, goal ends the level (finish card, stars, NEXT)`);
