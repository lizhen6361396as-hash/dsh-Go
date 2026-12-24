// Antigravity runtime guards: usage cache/dedupe, Clash fallback/pin, and
// atomic guard state. All fixtures are local (fake CLI, stub fetch, temp HOME).
import assert from 'node:assert/strict';
import {
  chmodSync, existsSync, lstatSync, mkdirSync, mkdtempSync, readFileSync, readdirSync,
  rmSync, statSync, symlinkSync, truncateSync, writeFileSync,
} from 'node:fs';
import { tmpdir } from 'node:os';
import { delimiter, dirname, join } from 'node:path';
import { test } from 'node:test';

const EXPECTED_NODE = '美国635 中继 AI';

const FAKE_AGY = `#!/usr/bin/env node
const fs = require('node:fs');
const dir = process.env.AGY_TEST_DIR;
fs.appendFileSync(dir + '/calls', process.argv.slice(2).join(' ') + '\\n');
const delay = Number(process.env.AGY_TEST_DELAY || 0);
setTimeout(() => {
  if (process.env.AGY_TEST_FAIL === '1') {
    process.stderr.write('fake agy failure');
    process.exit(2);
  }
  process.stdout.write('{"ok":true}');
}, delay);
`;

async function agyFixture(t, tag, { delay = 0 } = {}) {
  const root = mkdtempSync(join(tmpdir(), 'agy-commands-'));
  const bin = join(root, 'bin');
  mkdirSync(bin);
  const script = join(bin, 'agy');
  writeFileSync(script, FAKE_AGY);
  chmodSync(script, 0o755);
  const saved = {
    PATH: process.env.PATH,
    AGY_TEST_DIR: process.env.AGY_TEST_DIR,
    AGY_TEST_FAIL: process.env.AGY_TEST_FAIL,
    AGY_TEST_DELAY: process.env.AGY_TEST_DELAY,
  };
  process.env.PATH = `${bin}${delimiter}${saved.PATH ?? ''}`;
  process.env.AGY_TEST_DIR = root;
  process.env.AGY_TEST_FAIL = '0';
  process.env.AGY_TEST_DELAY = String(delay);
  t.after(() => {
    for (const [name, value] of Object.entries(saved)) {
      if (value === undefined) delete process.env[name];
      else process.env[name] = value;
    }
    rmSync(root, { recursive: true, force: true });
  });
  const url = new URL(`../bridge/dsh-go-bridge/lib/agents/commands.js?agy-usage=${tag}`, import.meta.url).href;
  const mod = await import(url);
  const commands = mod.createAgentCommands({});
  const calls = () => existsSync(join(root, 'calls'))
    ? readFileSync(join(root, 'calls'), 'utf8').trim().split('\n').filter(Boolean).length
    : 0;
  return { commands, calls };
}

async function guardFixture(t, tag) {
  const root = mkdtempSync(join(tmpdir(), 'agy-guard-'));
  const savedHome = process.env.HOME;
  process.env.HOME = root;
  t.after(() => {
    if (savedHome === undefined) delete process.env.HOME;
    else process.env.HOME = savedHome;
    rmSync(root, { recursive: true, force: true });
  });
  const url = new URL(`../bridge/dsh-go-bridge/lib/agents/antigravity-guard.js?guard=${tag}`, import.meta.url).href;
  const mod = await import(url);
  return { mod, root, file: join(root, '.dsh-go', 'antigravity-guard.json') };
}

function jsonResponse(body, status = 200) {
  return new Response(JSON.stringify(body), { status, headers: { 'content-type': 'application/json' } });
}

function stubFetch(t, handler) {
  const original = globalThis.fetch;
  const calls = [];
  globalThis.fetch = async (url, options = {}) => {
    const call = {
      url: String(url),
      method: options.method || 'GET',
      body: options.body === undefined ? undefined : JSON.parse(options.body),
    };
    calls.push(call);
    return handler(call);
  };
  t.after(() => { globalThis.fetch = original; });
  return calls;
}

test('agy-usage caches a successful result for 60s from completion, not from start', async t => {
  const { commands, calls } = await agyFixture(t, 'success', { delay: 150 });
  t.mock.timers.enable({ apis: ['Date'], now: 1_000_000 });
  const firstPromise = commands['agy-usage']();
  // The child is still running; the fake clock moves past what would be a
  // 59s-old start timestamp by the time the child exits.
  t.mock.timers.tick(59_000);
  const first = await firstPromise;
  assert.equal(first.ok, true);
  assert.equal(first.cached, false);
  assert.equal(calls(), 1);

  // 61s after the start, but only 2s after completion: must still be cached.
  t.mock.timers.tick(2_000);
  const second = await commands['agy-usage']();
  assert.equal(second.ok, true);
  assert.equal(second.cached, true);
  assert.equal(calls(), 1);

  // Past 60s from completion: a new call runs the CLI again.
  t.mock.timers.tick(60_000);
  const third = await commands['agy-usage']();
  assert.equal(third.ok, true);
  assert.equal(third.cached, false);
  assert.equal(calls(), 2);
});

test('agy-usage does not lock a failed query for 60s', async t => {
  const { commands, calls } = await agyFixture(t, 'failure');
  process.env.AGY_TEST_FAIL = '1';
  const failed = await commands['agy-usage']();
  assert.equal(failed.ok, false);
  assert.equal(failed.cached, false);
  assert.match(failed.error, /fake agy failure/);
  assert.equal(calls(), 1);

  process.env.AGY_TEST_FAIL = '0';
  const retried = await commands['agy-usage']();
  assert.equal(retried.ok, true);
  assert.equal(retried.cached, false);
  assert.equal(calls(), 2);

  const cached = await commands['agy-usage']();
  assert.equal(cached.ok, true);
  assert.equal(cached.cached, true);
  assert.equal(calls(), 2);
});

test('agy-usage deduplicates concurrent clicks into one CLI process', async t => {
  const { commands, calls } = await agyFixture(t, 'inflight', { delay: 250 });
  const first = commands['agy-usage']();
  const second = commands['agy-usage']();
  const [a, b] = await Promise.all([first, second]);
  assert.equal(a.ok, true);
  assert.equal(b.ok, true);
  assert.equal(a.cached, false);
  assert.equal(b.cached, false);
  assert.equal(calls(), 1);

  const cached = await commands['agy-usage']();
  assert.equal(cached.cached, true);
  assert.equal(calls(), 1);
});

test('checkClashGuard falls back through FALLBACK_GROUPS in order', async t => {
  const { mod } = await guardFixture(t, 'fallback-check');
  stubFetch(t, () => jsonResponse({ proxies: {
    GLOBAL: { now: EXPECTED_NODE },
    Proxy: { now: EXPECTED_NODE },
  } }));
  const result = await mod.checkClashGuard();
  assert.equal(result.ok, true);
  assert.deepEqual(result.currentNodes, { Proxy: EXPECTED_NODE });
  assert.deepEqual(result.mismatchedGroups, {});
});

test('pinClashNode uses the same fallback group selection as checkClashGuard', async t => {
  const { mod } = await guardFixture(t, 'fallback-pin');
  const calls = stubFetch(t, call => {
    if (call.method === 'GET') {
      return jsonResponse({ proxies: {
        GLOBAL: { all: ['DIRECT', EXPECTED_NODE], now: 'DIRECT' },
        Proxy: { all: ['DIRECT', EXPECTED_NODE], now: 'DIRECT' },
      } });
    }
    return new Response(null, { status: 204 });
  });
  const result = await mod.pinClashNode();
  assert.equal(result.ok, true);
  assert.deepEqual(result.pinnedGroups, { Proxy: EXPECTED_NODE });
  const puts = calls.filter(call => call.method === 'PUT');
  assert.equal(puts.length, 1);
  assert.match(puts[0].url, /\/proxies\/Proxy$/);
  assert.deepEqual(puts[0].body, { name: EXPECTED_NODE });
});

test('updateClashSettings clears the Clash cache immediately after saving', async t => {
  const { mod, root } = await guardFixture(t, 'cache-clear');
  const calls = stubFetch(t, () => jsonResponse({ proxies: {
    '🤖AI服务': { now: EXPECTED_NODE },
    '🔰国外流量': { now: EXPECTED_NODE },
  } }));
  assert.equal((await mod.checkClashGuard()).ok, true);
  assert.equal(calls.length, 1);
  assert.equal((await mod.checkClashGuard()).ok, true);
  assert.equal(calls.length, 1);

  mod.updateClashSettings({ preferredNode: EXPECTED_NODE });
  assert.equal(calls.length, 1, 'saving settings itself does not fetch');
  assert.equal((await mod.checkClashGuard()).ok, true);
  assert.equal(calls.length, 2);
  assert.equal(existsSync(join(root, '.dsh-go', 'antigravity-guard.json')), true);
});

test('saveGuard replaces the file via temp file + rename instead of writing in place', async t => {
  const { mod, root, file } = await guardFixture(t, 'atomic');
  const dir = dirname(file);
  mkdirSync(dir, { recursive: true });
  const outside = join(root, 'outside.json');
  writeFileSync(outside, '{"keep":true}\n');
  symlinkSync(outside, file);

  mod.updateGuardSettings({ maxConcurrentAgy: 2 });

  // Atomic rename replaces the symlink itself; it never follows it and
  // overwrites the old target in place.
  assert.equal(lstatSync(file).isSymbolicLink(), false);
  assert.equal(readFileSync(outside, 'utf8'), '{"keep":true}\n');
  assert.equal(JSON.parse(readFileSync(file, 'utf8')).maxConcurrentAgy, 2);
  assert.equal(statSync(file).mode & 0o777, 0o600);
  assert.deepEqual(readdirSync(dir), ['antigravity-guard.json']);
});

test('guard settings default to 1, soft network reminder by default, and cap manual chat at 2', async t => {
  const { mod } = await guardFixture(t, 'settings-hard');
  assert.equal(mod.guardSettings().maxConcurrentAgy, 1);
  assert.equal(mod.guardSettings().maxHiveConcurrentAgy, 1);
  assert.equal(mod.guardSettings().strictNetworkGuard, false);
  const optedIn = mod.updateGuardSettings({ strictNetworkGuard: true, maxConcurrentAgy: 99 });
  assert.equal(optedIn.strictNetworkGuard, true);
  assert.equal(optedIn.maxConcurrentAgy, 1);
  assert.equal(mod.guardSettings().strictNetworkGuard, true);
  assert.equal(mod.updateGuardSettings({ strictNetworkGuard: false }).strictNetworkGuard, false);
  assert.equal(mod.updateGuardSettings({ maxConcurrentAgy: 0 }).maxConcurrentAgy, 1);
  assert.equal(mod.updateGuardSettings({ maxConcurrentAgy: 2 }).maxConcurrentAgy, 2);
  assert.equal(mod.updateGuardSettings({ maxConcurrentAgy: 3 }).maxConcurrentAgy, 2);
});

test('enforceAgyNetworkGate stays non-blocking by default and blocks when strictNetworkGuard is enabled', async t => {
  const { mod } = await guardFixture(t, 'start-gate');
  let mode = 'down';
  stubFetch(t, () => {
    if (mode === 'down') throw new Error('connect ECONNREFUSED');
    if (mode === 'wrong') {
      return jsonResponse({ proxies: {
        '🤖AI服务': { now: '香港01' },
        '🔰国外流量': { now: '香港01' },
      } });
    }
    return jsonResponse({ proxies: {
      '🤖AI服务': { now: EXPECTED_NODE },
      '🔰国外流量': { now: EXPECTED_NODE },
    } });
  });
  // Default reminder mode does not hard-block startup.
  assert.equal((await mod.enforceAgyNetworkGate()).allowed, true);
  // Opting into strictNetworkGuard enforces blocking when Clash is down or drifted.
  mod.updateGuardSettings({ strictNetworkGuard: true });
  const down = await mod.enforceAgyNetworkGate();
  assert.equal(down.allowed, false);
  assert.match(down.error, /风控拦截/);
  mode = 'wrong';
  const drift = await mod.enforceAgyNetworkGate();
  assert.equal(drift.allowed, false);
  assert.match(drift.error, /不匹配/);
  mode = 'ok';
  const allowed = await mod.enforceAgyNetworkGate();
  assert.equal(allowed.allowed, true);
});

test('enforceAgySend enforces default 1-way, manual 2-way cap, hive 1-way hard lock, and optional strict Clash check', async t => {
  const { mod } = await guardFixture(t, 'send-gate');
  let mode = 'ok';
  stubFetch(t, () => {
    if (mode === 'down') throw new Error('connect ECONNREFUSED');
    return jsonResponse({ proxies: {
      '🤖AI服务': { now: EXPECTED_NODE },
      '🔰国外流量': { now: EXPECTED_NODE },
    } });
  });
  // Default cap is 1: 2nd manual chat blocked until user explicitly switches to 2.
  const defaultBlocked = await mod.enforceAgySend({ key: 'acp:agy/a', runningOthers: 1, hasPrompt: true });
  assert.equal(defaultBlocked.allowed, false);
  assert.match(defaultBlocked.error, /并发上限（1 路/);

  // User opts into 2-way manual chat.
  mod.updateGuardSettings({ maxConcurrentAgy: 2 });
  const manualSecond = await mod.enforceAgySend({ key: 'acp:agy/a', runningOthers: 1, isHive: false, hasPrompt: true });
  assert.equal(manualSecond.allowed, true);
  const manualThird = await mod.enforceAgySend({ key: 'acp:agy/a', runningOthers: 2, isHive: false, hasPrompt: true });
  assert.equal(manualThird.allowed, false);
  assert.match(manualThird.error, /并发上限（2 路/);

  // Even with manual cap=2, Hive remains hard-locked to 1-way concurrency.
  const hiveBlocked = await mod.enforceAgySend({ key: 'acp:agy/h', runningOthers: 1, isHive: true, hasPrompt: true });
  assert.equal(hiveBlocked.allowed, false);
  assert.match(hiveBlocked.error, /蜂巢自动协作已硬锁最多 1 路/);
  const hiveSingle = await mod.enforceAgySend({ key: 'acp:agy/h', runningOthers: 0, isHive: true, hasPrompt: true });
  assert.equal(hiveSingle.allowed, true);

  // Default reminder mode lets send pass when Clash is unreachable (UI handles confirmation popup).
  mode = 'down';
  const softAllowed = await mod.enforceAgySend({ key: 'acp:agy/a', runningOthers: 0, hasPrompt: true, bypassCache: true });
  assert.equal(softAllowed.allowed, true);

  // Opt-in strictNetworkGuard blocks send when Clash is down.
  mod.updateGuardSettings({ strictNetworkGuard: true });
  const noPrompt = await mod.enforceAgySend({ key: 'acp:agy/a', runningOthers: 3, hasPrompt: false });
  assert.equal(noPrompt.allowed, true);
  mode = 'down';
  const blocked = await mod.enforceAgySend({ key: 'acp:agy/a', runningOthers: 0, hasPrompt: true, bypassCache: true });
  assert.equal(blocked.allowed, false);
  assert.match(blocked.error, /风控拦截/);
});

test('readAgyBinary validates ELF binaries and always closes the fd', async t => {
  const { mod, root } = await guardFixture(t, 'binary');
  const fakeDir = join(root, 'agy-is-a-directory');
  mkdirSync(fakeDir);
  const notElf = join(root, 'agy-script');
  writeFileSync(notElf, '#!/bin/sh\n');

  if (existsSync('/proc/self/fd')) {
    const openFds = () => readdirSync('/proc/self/fd').length;
    const before = openFds();
    // Opening a directory succeeds; readSync throws EISDIR. The fd must still
    // be closed, otherwise each audit attempt leaks a descriptor.
    for (let i = 0; i < 32; i++) {
      const result = mod.readAgyBinary([fakeDir, notElf]);
      assert.equal(result.ok, false);
      assert.match(result.detail, /不是标准 ELF/);
    }
    const after = openFds();
    assert.ok(after - before < 4, `readAgyBinary leaked fds: before=${before} after=${after}`);
  }

  const elf = join(root, 'agy-elf');
  writeFileSync(elf, Buffer.from([0x7f, 0x45, 0x4c, 0x46]));
  truncateSync(elf, 21 * 1024 * 1024);
  const good = mod.readAgyBinary([elf]);
  assert.equal(good.ok, true);
  assert.match(good.detail, /原版 ELF 二进制完好/);
});

// Keep assertions above independent of real ~/.dsh-go: every guard fixture
// points HOME at a temp directory and restores it afterwards.
test('guard fixtures never touch the real home directory', async t => {
  const { file } = await guardFixture(t, 'isolation');
  assert.equal(file.startsWith(tmpdir()), true);
});
