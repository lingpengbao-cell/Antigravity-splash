'use strict';

const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const test = require('node:test');
const vm = require('node:vm');

const runtimeRoot = path.join(__dirname, '..', 'assets', 'runtime');
const sources = ['lib.js', 'runtime.js'].map(name => [
  name, fs.readFileSync(path.join(runtimeRoot, name), 'utf8')
]);
const pixelBudget = 2560 * 1440 * 1.5;

function element() {
  const handlers = new Map();
  return {
    style: {},
    addEventListener(type, handler) { handlers.set(type, handler); },
    dispatch(type, event = {}) {
      const handler = handlers.get(type);
      if (handler) handler(event);
    }
  };
}

function createCanvas() {
  const ctx = { setTransform() {}, save() {}, restore() {}, clearRect() {} };
  return { width: 300, height: 150, getContext() { return ctx; } };
}

async function createFixture(definition, behavior = 'buttonOnly') {
  const overlay = Object.assign(element(), { clientWidth: 5120, clientHeight: 2880 });
  const button = element();
  const canvas = createCanvas();
  const events = [];
  const frames = new Map();
  let nextFrameId = 0;
  let clock = 0;
  const win = element();
  const context = vm.createContext({
    window: win,
    document: { getElementById() { return null; }, createElement: createCanvas },
    performance: { now: () => clock },
    navigator: { language: 'en' },
    requestAnimationFrame(fn) { frames.set(++nextFrameId, fn); return nextFrameId; },
    cancelAnimationFrame(id) { frames.delete(id); },
    setTimeout,
    clearTimeout
  });
  Object.assign(win, {
    __AG_SPLASH_DEV_HARNESS__: true,
    devicePixelRatio: 2,
    chrome: { webview: { postMessage: event => events.push(event) } }
  });
  for (const [name, source] of sources) vm.runInContext(source, context, { filename: name });

  const runtime = win.AGSplashRuntime.create({
    overlay, canvas, skipHint: button, animRoot: element(),
    config: { readiness: { waitForApp: true }, safeArea: { top: 24 } }
  });
  win.AGSplash.register(Object.assign({
    id: 'fixture',
    computeTimeline() { return { buildMs: 20, exitMs: 1000 }; },
    render() {}
  }, definition));
  const click = { stopPropagation() {} };
  const key = keyName => ({ key: keyName, target: overlay, preventDefault() {} });
  runtime.loadAndStart({ id: 'fixture', manifest: { ui: { skipBehavior: behavior } } }, 'full', false);
  await new Promise(resolve => setImmediate(resolve));
  assert.equal(frames.size, 1, JSON.stringify(events));
  return {
    runtime, overlay, button, canvas, events, win, click, key,
    tick(elapsedMs = 16) {
      clock += elapsedMs;
      const pending = [...frames.values()];
      frames.clear();
      for (const frame of pending) frame(clock);
    }
  };
}

test('canvas budget includes all runtime-managed layers on 5K and adapts on resize', async () => {
  const layers = [];
  let notified;
  const fixture = await createFixture({
    mount(ctx) { layers.push(ctx.lib.createLayer({ scale: 1 }), ctx.lib.createLayer({ scale: 0.5 })); },
    resize(size) { notified = size; }
  });
  const { canvas, runtime } = fixture;
  const pixels = () => [canvas, ...layers.map(layer => layer.canvas)]
    .reduce((sum, surface) => sum + surface.width * surface.height, 0);
  assert.ok(pixels() <= pixelBudget, 'combined 5K backing stores allocate ' + pixels());
  assert.equal(runtime.getState().ctx.size.width, 5120);
  assert.equal(runtime.getState().ctx.size.safeArea.top, 24);
  fixture.tick();
  runtime.resize(1920, 1080, 1);
  assert.equal(notified.width, 1920);
  assert.equal(notified.dpr, 1);
  assert.equal(layers[1].canvas.width, 960);
  runtime.resize(5120, 2880, 2);
  assert.ok(pixels() <= pixelBudget, 'combined backing stores after resize allocate ' + pixels());
  assert.equal(notified.dpr, runtime.getState().ctx.size.dpr);
});

test('button-only skip leaves the background alone after the first frame', async () => {
  const { overlay, button, events, win, tick, click, key } = await createFixture({});
  assert.equal(button.disabled, true);
  tick(); tick(100);
  assert.equal(button.disabled, false);
  assert.equal(events.filter(event => event.type === 'first-frame').length, 1);
  overlay.dispatch('click');
  win.dispatch('keydown', key(' '));
  assert.equal(events.filter(event => event.type === 'skip').length, 0);
  button.dispatch('click', click);
  win.dispatch('keydown', key('Escape'));
  assert.equal(events.filter(event => event.type === 'skip').length, 1);
});

test('entire overlay can send a skip while awaiting the first frame', async () => {
  const { overlay, events } = await createFixture({});
  overlay.dispatch('click');
  assert.equal(events.filter(event => event.type === 'skip').length, 1);
  assert.ok(!events.some(event => event.type === 'first-frame'));
});

test('Tab can focus the enabled skip control in the embedded runtime', async () => {
  const { button, events, win, tick, key } = await createFixture({});
  let focusCount = 0;
  let prevented = 0;
  button.focus = () => { focusCount++; };
  const tab = Object.assign(key('Tab'), { preventDefault() { prevented++; } });
  win.dispatch('keydown', tab);
  assert.equal(focusCount, 0);
  tick();
  win.dispatch('keydown', { ...tab, altKey: true });
  assert.equal(focusCount, 0);
  win.dispatch('keydown', tab);
  win.dispatch('keydown', { ...tab, target: button });
  assert.equal(focusCount, 1);
  assert.equal(prevented, 1);
  assert.ok(!events.some(event => event.type === 'skip'));
});

test('exit phase disables the button before the native handoff starts', async () => {
  const { runtime, button, events, tick } = await createFixture({});
  tick(); tick(100);
  assert.equal(runtime.getState().phase, 'wait');
  assert.equal(button.disabled, false);
  runtime.handleIncomingMessage({ type: 'app-ready' });
  tick();
  assert.equal(runtime.getState().phase, 'exit');
  assert.equal(button.disabled, true);
  assert.ok(!events.some(event => event.type === 'exit-start'));
  for (let i = 0; i < 12; i++) tick(100);
  for (const type of ['exit-start', 'fade', 'done']) {
    assert.equal(events.filter(event => event.type === type).length, 1, type);
  }
});
