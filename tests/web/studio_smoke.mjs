#!/usr/bin/env node
// Forge Studio (motes/forge-studio) over monad's stub DOM and recording
// stub WebGL. Staged and run by scripts/web-smoke.sh:
//
//   node target/web/studio/smoke/studio_smoke.mjs app.wasm [webgl2|webgl1|none]
//
// Checks: the sample document mounts (3 nodes, hierarchy rows, Scene info
// panel and its tool); tree and canvas selection; orbit/pan/zoom change the
// camera seam; the plugin can be disabled and re-enabled (panel and tool
// appear/disappear); frames draw the two meshes; the heap stays bounded.

import { readFile } from 'node:fs/promises';
import { imports } from '../web.js';
import { host } from '../web_runtime.js';
import { installDocument, body, fail } from './stub_dom.mjs';
import { installGl, glStub } from './stub_gl.mjs';

const path = process.argv[2];
const mode = process.argv[3] || 'webgl2';
if (!path) {
  console.error('usage: node studio_smoke.mjs <app.wasm> [webgl2|webgl1|none]');
  process.exit(2);
}

installDocument();
installGl({ dpr: 1, clientWidth: 800, clientHeight: 500 });
glStub.mode = mode;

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

let pending = null;
globalThis.requestAnimationFrame = (cb) => { pending = cb; };
let now = 1000;
let gl = null;
function frame() {
  if (typeof pending !== 'function') fail('the frame loop is not scheduled');
  const cb = pending;
  pending = null;
  cb(now);
  now += 16;
}
function frames(n) { for (let i = 0; i < n; i++) frame(); }
const count = (calls, name) => calls.filter((c) => c[0] === name).length;
const text = (n) => (n ? n.textContent : '');
const attr = (id, name) => {
  const n = byId(id);
  return n ? n.attrs[name] : undefined;
};

host.start_ticks(instance);
frames(6);

if (!byId('studio-view') || byId('studio-view').tagName !== 'CANVAS') {
  fail('mount did not create <canvas id="studio-view">');
}
if (mode === 'none') {
  frames(4);
  const e = byId('studio-error');
  if (!e || !text(e).includes('no WebGL context')) {
    fail(`no-WebGL error: ${JSON.stringify(text(e))}`);
  }
  console.log(`ok: ${path} [none] -> the missing context is reported`);
  process.exit(0);
}

gl = glStub.contexts[0];
if (!gl) fail('setup did not create a WebGL context');
frames(6);

// ── the sample document ──
if (text(byId('studio-node-count')).trim() !== '3') {
  fail(`node count ${JSON.stringify(text(byId('studio-node-count')))}`);
}
for (const i of [0, 1, 2]) {
  if (!byId(`node-${i}`)) fail(`the hierarchy has no row node-${i}`);
}
if (text(byId('studio-node-count')).trim() !== '3') fail('the hierarchy row count is not 3');
if (!byId('panel-scene-info')) fail('the scene-info plugin panel is missing');
if (!text(byId('studio-tools')).includes('scene_summary')) {
  fail(`the plugin tool is not listed (${JSON.stringify(text(byId('studio-tools')))})`);
}
if (text(byId('studio-warnings')).trim() !== '') {
  // The sample imports cleanly; warnings must be empty.
  fail(`unexpected warnings ${JSON.stringify(text(byId('studio-warnings')))}`);
}

// ── selection by tree and by canvas ──
byId('node-1').fire('click', { button: 0 });
frames(2);
if (text(byId('studio-selected')).trim() !== '1') {
  fail(`tree selection is ${JSON.stringify(text(byId('studio-selected')))}`);
}
byId('studio-view').fire('click', { offsetX: 400, offsetY: 250 });
frames(2);
const picked = Number(text(byId('studio-selected')).trim());
if (!(picked === 0 || picked === 1)) fail(`canvas click selected ${picked}`);

// ── orbit / pan / zoom ──
const eye0 = attr('studio-camera', 'data-eye');
const dist0 = attr('studio-camera', 'data-distance');
const canvas = byId('studio-view');
canvas.fire('pointermove', { offsetX: 100, offsetY: 100, pointerType: 'mouse' });
canvas.fire('pointerdown', { offsetX: 100, offsetY: 100, button: 2, buttons: 2, pointerType: 'mouse' });
canvas.fire('pointermove', { offsetX: 180, offsetY: 100, buttons: 2, pointerType: 'mouse' });
frames(3);
if (attr('studio-camera', 'data-eye') === eye0) {
  fail(`right-drag did not orbit (eye ${JSON.stringify(eye0)} -> ${JSON.stringify(attr('studio-camera', 'data-eye'))}, status ${JSON.stringify(text(byId('studio-status')))}, draws ${count(gl.calls, 'drawElements')})`);
}
canvas.fire('pointerup', { offsetX: 180, offsetY: 100, button: 2, buttons: 0, pointerType: 'mouse' });
frames(2);

const eye1 = attr('studio-camera', 'data-eye');
const dist1 = attr('studio-camera', 'data-distance');
canvas.fire('pointermove', { offsetX: 120, offsetY: 120, pointerType: 'mouse' });
canvas.fire('pointerdown', { offsetX: 120, offsetY: 120, button: 1, buttons: 4, pointerType: 'mouse' });
canvas.fire('pointermove', { offsetX: 160, offsetY: 140, buttons: 4, pointerType: 'mouse' });
frames(3);
if (attr('studio-camera', 'data-eye') === eye1) fail('middle-drag did not pan');
if (attr('studio-camera', 'data-distance') !== dist1) fail('middle-drag changed the zoom');
canvas.fire('pointerup', { offsetX: 160, offsetY: 140, button: 1, buttons: 0, pointerType: 'mouse' });
frames(2);

const dist2 = attr('studio-camera', 'data-distance');
canvas.fire('wheel', { deltaY: 100, deltaMode: 0 });
frames(3);
if (attr('studio-camera', 'data-distance') === dist2) fail('the wheel did not zoom');

// ── the plugin toggles ──
byId('studio-plugins-toggle').fire('click', { button: 0 });
frames(2);
const toggle = byId('plugin-toggle-studio.scene-info');
if (!toggle) fail('the plugins popover has no scene-info toggle');
toggle.fire('click', { button: 0 });
frames(2);
if (byId('panel-scene-info')) fail('disabling the plugin left its panel');
if (text(byId('studio-tools')).includes('scene_summary')) fail('disabling the plugin left its tool');
byId('plugin-toggle-studio.scene-info').fire('click', { button: 0 });
frames(2);
if (!byId('panel-scene-info')) fail('re-enabling the plugin did not restore its panel');

// ── rendering and heap ──
frames(4);
if (count(gl.calls, 'drawElements') < 2) {
  fail(`the viewport drew ${count(gl.calls, 'drawElements')} times, want the 2 sample meshes`);
}
frames(600);
const heapMiB = instance.exports.memory.buffer.byteLength / (1024 * 1024);
const ceiling = Number(process.env.HEAP_CEILING_MIB || 128);
if (heapMiB > ceiling) fail(`heap ${heapMiB.toFixed(1)} MiB exceeds ${ceiling} MiB`);

console.log(`ok: ${path} [${mode}] -> sample (3 nodes), selection, orbit/pan/zoom, plugin toggle, 2 draws, heap ${heapMiB.toFixed(1)} MiB`);
