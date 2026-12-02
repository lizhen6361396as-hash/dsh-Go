import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { resolve } from 'node:path';
import { pathToFileURL } from 'node:url';
import test from 'node:test';

const prefix = process.env.DSH_TEST_PREFIX ?? process.env.DSH_PREFIX;
const version = prefix && JSON.parse(readFileSync(resolve(prefix,
  'node_modules/@deepseek-ai/dsh/package.json'), 'utf8')).version;
if (process.env.DSH_REQUIRE_RC5_GUARD === '1') assert.equal(version, '0.2.2-rc.5');
const options = { skip: version !== '0.2.2-rc.5' && 'prepared DSH 0.2.2-rc.5 prefix required' };
const namespace = 'llm-pi-ai';
const blocked = /requires its official client/;
const model = 'test-model';
const restricted = 'https://BUSINESSAICODE.GOOGLEAPIS.COM.:443';
const allowed = 'https://generativelanguage.googleapis.com/v1beta';

function profile(baseURL) {
  return { baseURL, api: 'openai-completions', models: [{ id: model }], apiKeyEnv: 'SYNTHETIC_TEST_KEY' };
}

async function makeHost(providers, credentialRead) {
  const { Config, apply } = await import(pathToFileURL(resolve(prefix,
    'node_modules/@deepseek-ai/dsh-llm-pi-ai/lib/index.js')));
  const handlers = new Map();
  let adapter;
  let discovery;
  let directory;
  const fiber = { entry: { options: { id: namespace } } };
  apply({
    fiber,
    inject() {},
    on(name, handler) { handlers.set(name, handler); },
    get: name => name === 'credentials' ? { resolve: credentialRead } : undefined,
    waterfall: (_name, _request, headers) => headers,
    llm: {
      registerAdapter(_routes, value) { adapter = value; return { replace() {} }; },
      registerConfigurableProviders(value) { directory = value; return { replace() {} }; },
      registerModelDiscovery(_namespace, handler) { discovery = handler; },
    },
    logger: { warn() {}, error() {} },
  }, Config({ providers }));
  return {
    adapter, discovery, directory,
    validate(next) { return handlers.get('internal/config')(fiber, () => ({ providers: next })); },
  };
}

test('managed writes reject orchestration endpoints and accept ordinary providers', options, async () => {
  const host = await makeHost({}, () => assert.fail('config validation touched a credential'));
  for (const endpoint of [restricted, 'https://businessaicode.us.rep.googleapis.com',
    'https://businessaicode.eu.rep.googleapis.com', 'https://businessaicode.mtls.googleapis.com',
    'https://cloudcode-pa.googleapis.com']) {
    assert.throws(() => host.validate({ local: profile(endpoint) }), blocked);
  }
  for (const endpoint of [allowed, 'https://aiplatform.googleapis.com',
    'https://businessaicode.googleapis.com.example.invalid/v1']) {
    assert.doesNotThrow(() => host.validate({ local: profile(endpoint) }));
  }
});

test('restored restricted profiles stay editable but cannot list or dispatch models', options, async t => {
  const credentialRead = t.mock.fn(async () => ({ value: 'synthetic' }));
  const network = t.mock.method(globalThis, 'fetch', () => assert.fail('unexpected network request'));
  const { adapter, directory, validate } = await makeHost({
    restricted: profile(restricted), ordinary: profile(allowed),
  }, credentialRead);
  assert.match(directory.find(entry => entry.provider === 'restricted').error, blocked);
  assert.deepEqual(await adapter.listModels('restricted'), []);
  await assert.rejects(adapter.resolveModel('restricted', model), blocked);
  await assert.rejects(async () => {
    for await (const _ of adapter.stream({ provider: 'restricted', model })) { /* no output */ }
  }, blocked);
  assert.equal(credentialRead.mock.callCount(), 0);
  assert.equal(network.mock.callCount(), 0);
  assert.equal((await adapter.listModels('ordinary'))[0].id, model);
  assert.doesNotThrow(() => validate({ restricted: profile(allowed) }));
});

test('managed discovery rejects the destination before credentials and network', options, async t => {
  const credentialRead = t.mock.fn(async () => ({ value: 'synthetic' }));
  const network = t.mock.method(globalThis, 'fetch', async () => new Response(JSON.stringify({ data: [{ id: model }] })));
  const { discovery } = await makeHost({ ordinary: profile(allowed), restored: profile(restricted) }, credentialRead);
  await assert.rejects(discovery({ provider: 'ordinary', baseURL: restricted }), blocked);
  await assert.rejects(discovery({ provider: 'restored', baseURL: allowed }), blocked);
  await assert.rejects(discovery({ baseURL: restricted, apiKey: 'synthetic', headers: [{ name: 'x-test', value: 'synthetic' }] }), blocked);
  assert.equal(credentialRead.mock.callCount(), 0);
  assert.equal(network.mock.callCount(), 0);
  assert.equal((await discovery({ provider: 'ordinary', baseURL: allowed }))[0].id, model);
  assert.equal(network.mock.callCount(), 1);
});
