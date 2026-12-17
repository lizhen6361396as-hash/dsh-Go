// Phone runtime hard gate: Antigravity may not start or submit without Clash on
// the target node. The fixture lives in temp HOME and never touches real guard state.
import assert from 'node:assert/strict';
import { mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { after, test } from 'node:test';

const home = mkdtempSync(join(tmpdir(), 'agy-gate-home-'));
const saved = { HOME: process.env.HOME, DSH_GO_RUNTIME_ROOT: process.env.DSH_GO_RUNTIME_ROOT };
process.env.HOME = home;
process.env.DSH_GO_RUNTIME_ROOT = '/host/runtime';

const { AgentHub } = await import('../bridge/dsh-go-bridge/lib/agents/hub.js');
const NODE = '美国635 中继 AI';

after(() => {
  if (saved.HOME === undefined) delete process.env.HOME;
  else process.env.HOME = saved.HOME;
  if (saved.DSH_GO_RUNTIME_ROOT === undefined) delete process.env.DSH_GO_RUNTIME_ROOT;
  else process.env.DSH_GO_RUNTIME_ROOT = saved.DSH_GO_RUNTIME_ROOT;
  rmSync(home, { recursive: true, force: true });
});

function jsonResponse(body, status = 200) {
  return new Response(JSON.stringify(body), { status, headers: { 'content-type': 'application/json' } });
}

function clashFetch(t, modeOf) {
  const original = globalThis.fetch;
  globalThis.fetch = async () => {
    const mode = modeOf();
    if (mode === 'down') throw new Error('connect ECONNREFUSED');
    if (mode === 'wrong') {
      return jsonResponse({ proxies: {
        '🤖AI服务': { now: '香港01' },
        '🔰国外流量': { now: '香港01' },
      } });
    }
    return jsonResponse({ proxies: {
      '🤖AI服务': { now: NODE },
      '🔰国外流量': { now: NODE },
    } });
  };
  t.after(() => { globalThis.fetch = original; });
}

function fixture(t) {
  const state = { opened: 0, submitted: [], disposed: 0, sessions: 0 };
  const session = () => ({
    ref: { sessionId: `s${++state.sessions}` },
    cwd: '/isolated',
    status: 'idle',
    capabilities: {},
    history: async () => [],
    subscribe: () => () => {},
    async submit(input, placement) {
      state.submitted.push({ input, placement });
      return { accepted: true };
    },
    async dispose() { state.disposed += 1; },
  });
  const module = {
    claudeBackend: { id: 'acp:agy', descriptor: { label: 'Antigravity' }, async open() { state.opened += 1; return session(); } },
    codexBackend: { id: 'codex', descriptor: { label: 'Codex' }, async open() { throw new Error('unused'); } },
    ACP_PRESETS: [],
  };
  const dataRoot = mkdtempSync(join(tmpdir(), 'agy-gate-data-'));
  const hub = new AgentHub({ dataRoot, load: async () => module });
  t.after(async () => {
    await hub.dispose();
    rmSync(dataRoot, { recursive: true, force: true });
  });
  return { hub, state };
}

test('phone hub refuses to start Antigravity while Clash is down or the node drifts', async t => {
  let mode = 'down';
  clashFetch(t, () => mode);
  const { hub, state } = fixture(t);
  const start = () => hub.start({ backendId: 'acp:agy', target: { kind: 'create', cwd: '/isolated' } });

  await assert.rejects(start(), error => error.code === 'risk-guard' && /禁止启动与使用/.test(error.message));
  assert.equal(state.opened, 0, 'no Antigravity process may be started without Clash');

  mode = 'wrong';
  await assert.rejects(start(), error => error.code === 'risk-guard' && /不匹配/.test(error.message));
  assert.equal(state.opened, 0, 'wrong node must not spawn Antigravity');

  mode = 'ok';
  const key = await start();
  assert.match(key, /^acp:agy\//);
  assert.equal(state.opened, 1);
});

test('phone hub blocks Antigravity submit when Clash goes down after start and allows it again on the target node', async t => {
  let mode = 'ok';
  clashFetch(t, () => mode);
  const { hub, state } = fixture(t);
  const key = await hub.start({ backendId: 'acp:agy', target: { kind: 'create', cwd: '/isolated' } });

  mode = 'down';
  await assert.rejects(
    hub.submit(key, { text: 'hello', clientMessageId: 'message-1' }),
    error => error.code === 'risk-guard' && /风控拦截/.test(error.message),
  );
  assert.equal(state.submitted.length, 0, 'blocked prompt must not reach Antigravity');

  mode = 'ok';
  await hub.submit(key, { text: 'hello', clientMessageId: 'message-2' });
  assert.equal(state.submitted.length, 1);
  assert.equal(state.submitted[0].input.text, 'hello');
});
