// Regression for the rc.5 session-deletion seam inside `initializeAgent`.
//
// rc.1 bound the parent agent as an `initializeAgent` argument; rc.5 dropped it and carries the
// parent on the session header (`parentSession`). The ported seam must therefore refuse a child
// whose parent session is being deleted *without* naming a binding that no longer exists, and it
// must still let an ordinary create through. The test reads the shipped patched file (the same
// region the patch edits) and runs those two guard lines against fake seams, so a future
// re-anchor that reintroduces `parentAgent`, or that drops the parent check, fails here.
//
//   DSH_AGENT_LOOP_JS=<patched dsh-agent-loop/lib/index.js> \
//     node --test runtime/tests/session-deletion-parent-admission.test.mjs
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { test } from 'node:test';

const source = readFileSync(
  process.env.DSH_AGENT_LOOP_JS ?? 'runtime/.work/rc5-work/node_modules/@deepseek-ai/dsh-agent-loop/lib/index.js',
  'utf8',
);

/** The guard as shipped: from the ownership try-block up to the first assertion after it. */
function guardSource() {
  const anchor = 'const untrack = this.ownership.track(dispose);';
  const start = source.indexOf(anchor);
  assert.notEqual(start, -1, 'initializeAgent ownership block not found');
  const region = source.slice(start, start + 1600);
  const lines = region.split('\n');
  const from = lines.findIndex((line) => line.includes('dshGoDeletion'));
  assert.notEqual(from, -1, 'the deletion admission guard is missing');
  const guards = [];
  for (const line of lines.slice(from)) {
    const trimmed = line.trim();
    if (trimmed.startsWith('//')) continue;          // the port's explanatory comment
    if (!line.includes('dshGoDeletion')) {
      if (guards.length > 0) break;                  // end of the guard block
      continue;
    }
    guards.push(line);
  }
  return guards.map((line) => line.trim()).filter(Boolean).join('\n');
}

/** Run those lines with a fake session and a fake seam. */
function run(sessionHeader, seam) {
  const admitted = [];
  const ownerCtx = {
    get: (name) => (name === 'sessionPersistence' ? { dshGoDeletion: seam(admitted) } : undefined),
  };
  const session = { header: sessionHeader };
  const id = 'session-child';
  const body = guardSource();
  // eslint-disable-next-line no-new-func -- the shipped lines are the subject under test
  const fn = new Function('ownerCtx', 'session', 'id', body);
  fn(ownerCtx, session, id);
  return admitted;
}

test('the guard names no rc.1-only binding', () => {
  assert.ok(!/\bparentAgent\b/.test(source), 'parentAgent no longer exists in rc.5 initializeAgent');
});

test('an ordinary session admits only itself, and is not refused', () => {
  const admitted = run({}, (seen) => ({
    deleted: () => false,
    assertAdmit: (value) => {
      seen.push(value);
    },
  }));
  assert.deepEqual(admitted, ['session-child']);
});

test('a child also admits its parent session', () => {
  const admitted = run({ origin: 'subagent', parentSession: 'session-parent' }, (seen) => ({
    deleted: () => false,
    assertAdmit: (value) => {
      seen.push(value);
    },
  }));
  assert.deepEqual(admitted, ['session-child', 'session-parent']);
});

test('a deleted parent refuses the child instead of creating it', () => {
  let refused = false;
  try {
    run({ origin: 'subagent', parentSession: 'session-parent' }, () => ({
      deleted: (value) => value === 'session-parent',
      assertAdmit: (value) => {
        if (value === 'session-parent') throw new Error('session is being deleted');
      },
    }));
  } catch (error) {
    refused = /session is being deleted/.test(String(error));
  }
  assert.equal(refused, true, 'a child of a deleted session must be refused');
});

test('a deleted session refuses itself (benign delete path untouched)', () => {
  let refused = false;
  try {
    run({}, () => ({
      deleted: () => true,
      assertAdmit: () => {
        throw new Error('session is being deleted');
      },
    }));
  } catch (error) {
    refused = /session is being deleted/.test(String(error));
  }
  assert.equal(refused, true, 'an initialize of a deleted session must be refused');
});
