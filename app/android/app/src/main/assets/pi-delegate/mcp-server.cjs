#!/usr/bin/env node
// dsh-app: the master-visible delegation tool, as a local stdio MCP server.
//
// One tool, one direction, one hop — and **no spawning**. The app is the only thing that starts a
// child (it owns the identity record, the single-delegation gate, the turn counter and the
// cooperative exemption), so this server forwards one request over the app's local Unix socket and
// returns the app's answer. There is exactly one delegation path.
//
// Rules this file keeps (the ABI is v5-docs/ABI-CONTRACTS.md §8):
//   * no network: stdio for the master, a filesystem Unix socket for the app — never TCP;
//   * one direction: PI_DELEGATE_MASTER=dsh advertises delegate_to_pi, =pi advertises
//     delegate_to_dsh; there is never a second tool and never a way back to the master. The same
//     direction is stamped on **every** request (ping included), because the app keeps one capability
//     token per direction and refuses a request that does not say which side it speaks for;
//   * switches first: unless PI_DELEGATE_POLICY=cooperative the tool list is empty;
//   * readiness is proven: the tool is only advertised when the app answers a ping on the socket,
//     so a mounted-but-not-running app shows nothing instead of a tool that cannot work;
//   * one at a time: a second call while one is running is refused, not queued;
//   * a bounded prompt and a real answer or a real error code — never an invented one.
'use strict';

const readline = require('node:readline');
const net = require('node:net');

const MASTER = (process.env.PI_DELEGATE_MASTER || '').trim();
const POLICY = (process.env.PI_DELEGATE_POLICY || 'independent').trim();
const ENDPOINT = process.env.PI_DELEGATE_ENDPOINT || '';
const MAX_PROMPT = 256 * 1024;
// The app clamps this too; the master's own client timeout must never be smaller than the budget,
// so both ends use the same ceiling and the app answers RESERVE_MS early.
const MAX_CALL_MS = 180000;
const RESERVE_MS = 5000;
const CALL_TIMEOUT_MS = Math.min(Number(process.env.PI_DELEGATE_TIMEOUT_MS || MAX_CALL_MS), MAX_CALL_MS);
const BUDGET_MS = Math.max(1000, CALL_TIMEOUT_MS - RESERVE_MS);
// Pi's own MCP client uses `timeout` seconds and DSH's uses `toolCallTimeoutMs`; both are 600 s.
const PING_TIMEOUT_MS = 3000;

// The single mapping: the master decides the tool, everywhere.
const TOOL = MASTER === 'dsh' ? 'delegate_to_pi' : MASTER === 'pi' ? 'delegate_to_dsh' : null;
const PROTOCOL_VERSION = '2024-11-05';
let busy = false;
let currentTurn = null;

/** The master went away mid-turn: tell the app, so it stops the child it started. */
function cancelInFlight() {
  if (!busy || !currentTurn) return;
  const target = endpoint();
  if (!target) return;
  const socket = net.connect({ path: '\0' + target.name });
  socket.on('connect', () => socket.write(JSON.stringify({ op: 'cancel', direction: MASTER, token: target.token, turn: currentTurn }) + '\n'));
  socket.on('error', () => {});
  socket.on('close', () => {});
}

function reply(id, result) {
  process.stdout.write(JSON.stringify({ jsonrpc: '2.0', id, result }) + '\n');
}

function fail(id, code, message) {
  process.stdout.write(JSON.stringify({ jsonrpc: '2.0', id, error: { code, message } }) + '\n');
}

function text(content, isError = false) {
  return { content: [{ type: 'text', text: String(content) }], isError };
}

/**
 * The endpoint file the app publishes: abstract socket name + one per-boot capability token per
 * direction (`{"name":…,"tokens":{"dsh":…,"pi":…}}`). A v29 file with a single `token` is still
 * accepted, so a tool left mounted by an older build keeps working.
 */
function endpoint() {
  if (!ENDPOINT || !MASTER) return null;
  try {
    // In direct-glibc mode the guest path is remapped by the app's own preload; ask it.
    const direct = globalThis[Symbol.for('dsh.go.direct')];
    const path = direct && typeof direct.toHost === 'function' ? direct.toHost(ENDPOINT) : ENDPOINT;
    const parsed = JSON.parse(require('node:fs').readFileSync(path, 'utf8'));
    if (!parsed || typeof parsed.name !== 'string') return null;
    const token = parsed.tokens && typeof parsed.tokens[MASTER] === 'string'
      ? parsed.tokens[MASTER]
      : (typeof parsed.token === 'string' ? parsed.token : null);
    if (!token) return null;
    // The endpoint names the app process it belongs to: a stale file from an earlier process is
    // refused rather than dialled.
    if (typeof parsed.uid === 'number' && typeof parsed.pid === 'number' && parsed.uid !== process.getuid()) return null;
    return { name: parsed.name, token };
  } catch (_) {
    return null;
  }
}

/** One request to the app over the abstract socket; resolves with the parsed answer or null. */
function askApp(request, timeoutMs) {
  return new Promise((resolve) => {
    const target = endpoint();
    if (!target) return resolve(null);
    let settled = false;
    const done = (value) => {
      if (settled) return;
      settled = true;
      clearTimeout(timer);
      try { socket.destroy(); } catch (_) {}
      resolve(value);
    };
    // Abstract namespace: proot passes the address through untranslated, and direct mode never
    // touches it. No TCP, no filesystem path.
    const socket = net.connect({ path: '\0' + target.name });
    const timer = setTimeout(() => done(null), timeoutMs);
    let buffer = '';
    socket.setEncoding('utf8');
    // The direction is stamped here, once, for every request (ping and delegate alike): the app
    // checks the token *against* it and refuses a request that does not name its side.
    socket.on('connect', () => socket.write(JSON.stringify({ ...request, direction: MASTER, token: target.token }) + '\n'));
    socket.on('data', (chunk) => {
      buffer += chunk;
      const at = buffer.indexOf('\n');
      if (at < 0) return;
      const line = buffer.slice(0, at);
      try {
        done(JSON.parse(line));
      } catch (_) {
        done(null);
      }
    });
    socket.on('error', () => done(null));
    socket.on('close', () => done(null));
  });
}

async function toolReady() {
  if (!TOOL || POLICY !== 'cooperative') return false;
  const answer = await askApp({ op: 'ping' }, PING_TIMEOUT_MS);
  if (!answer || answer.ok !== true) return false;
  // The app answers for the direction it was asked in: a mismatched answer is a stale/mismounted
  // endpoint, not a ready tool.
  if (answer.direction && answer.direction !== MASTER) return false;
  if (answer.tool && answer.tool !== TOOL) return false;
  // Discovery must NOT depend on a turn: the host reads tools/list once at boot,
  // long before any prompt. The turn is required for *invocation* (callTool),
  // where an active, trusted turn is the delegation gate.
  return true;
}

function tools(ready) {
  if (!ready) return [];
  return [{
    name: TOOL,
    description: 'Hand one bounded task to the other local engine and return its answer. '
      + 'Single hop: the other engine cannot delegate back. No network is used.',
    inputSchema: {
      type: 'object',
      properties: {
        prompt: { type: 'string', description: 'The task text. One bounded prompt; no files, no session ids.' },
      },
      required: ['prompt'],
    },
  }];
}

async function callTool(id, params) {
  if (!TOOL) return fail(id, -32601, 'no delegation direction configured');
  if (POLICY !== 'cooperative') return reply(id, text('delegation is disabled: the policy is Independent', true));
  if (params && params.name && params.name !== TOOL) return fail(id, -32602, `unknown tool ${params.name}`);
  const prompt = params && params.arguments && params.arguments.prompt;
  if (typeof prompt !== 'string' || !prompt.length) return reply(id, text('a prompt is required', true));
  if (Buffer.byteLength(prompt, 'utf8') > MAX_PROMPT) return reply(id, text('the prompt is too long', true));
  if (busy) return reply(id, text('another delegation is running', true));
  const ping = await askApp({ op: 'ping' }, PING_TIMEOUT_MS);
  const turn = ping && typeof ping.turn === 'string' ? ping.turn : null;
  if (!turn) return reply(id, text('delegate_turn_required', true));
  busy = true;
  currentTurn = turn;
  try {
    const answer = await askApp({ op: 'delegate', turn, prompt, timeoutMs: BUDGET_MS }, BUDGET_MS + RESERVE_MS);
    if (!answer) return reply(id, text('delegate_unavailable: the app did not answer', true));
    if (!answer.ok) return reply(id, text(String(answer.error || 'delegate_failed'), true));
    return reply(id, text(answer.text || ''));
  } finally {
    busy = false;
    currentTurn = null;
  }
}

const rl = readline.createInterface({ input: process.stdin });
rl.on('line', (line) => {
  if (!line.trim()) return;
  let message;
  try { message = JSON.parse(line); } catch (_) { return; }
  const { id, method, params } = message;
  if (method === 'initialize') {
    return reply(id, {
      protocolVersion: PROTOCOL_VERSION,
      capabilities: { tools: {} },
      serverInfo: { name: 'dsh-app-delegate', version: '2.0.0' },
    });
  }
  if (method === 'tools/list') {
    toolReady().then((ready) => reply(id, { tools: tools(ready) })).catch(() => reply(id, { tools: [] }));
    return;
  }
  if (method === 'tools/call') {
    callTool(id, params || {}).catch((error) => reply(id, text(String(error && error.message || error), true)));
    return;
  }
  if (method === 'notifications/cancelled') {
    cancelInFlight();
    return;
  }
  if (method === 'shutdown' || method === 'exit') {
    cancelInFlight();
    if (id !== undefined) reply(id, {});
    process.exit(0);
  }
  if (method === 'notifications/initialized') return;
  if (id !== undefined) fail(id, -32601, `unknown method ${method}`);
});

// An aborted master (stdin closed, SIGTERM) must not leave the app's child running.
process.on('SIGTERM', () => { cancelInFlight(); process.exit(0); });
process.on('SIGINT', () => { cancelInFlight(); process.exit(0); });
process.stdin.on('end', () => { cancelInFlight(); process.exit(0); });
process.stdin.on('close', () => { cancelInFlight(); process.exit(0); });
