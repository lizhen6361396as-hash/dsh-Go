import assert from 'node:assert/strict';
import test from 'node:test';
import { mountDshPeer } from '../bridge/dsh-go-bridge/lib/agents/dsh-peer.js';

test('DSH exposes its configured models as Hive agents and applies the chosen model to that seat', async () => {
  const live = new Map(), selected = [];
  let created = 0;
  const add = id => {
    const agent = {
      id,
      status: 'running',
      session: { id, header: { cwd: '/phone', origin: 'user' }, snapshotEvents: () => [] },
      ctx: { plugin() {} },
      model: { select: selection => selected.push({ id, ...selection }) },
    };
    live.set(id, agent);
    return agent;
  };
  const ctx = {
    on: () => () => {},
    get(name) {
      if (name === 'agents') return { get: id => live.get(id), list: () => [...live.values()] };
      if (name === 'sessionController') return {
        create: async () => { const sessionId = `s${++created}`; add(sessionId); return { sessionId }; },
        resume: async sessionId => ({ agent: live.get(sessionId) }),
      };
      if (name === 'llm') return {
        listProviders: () => [{ id: 'deepseek', name: 'DeepSeek' }, { id: 'relay', name: 'Relay' }],
        listModels: async provider => provider === 'deepseek'
          ? [{ provider, id: 'deepseek-v4.1-flash', name: 'DeepSeek V4.1 Flash' }]
          : [{ provider, id: 'gpt-6.3-astra', name: 'GPT 6.3 Astra' }],
        resolveCallConfig: async selection => selection,
      };
      return undefined;
    },
  };
  const { driver } = mountDshPeer(ctx, { getPeers: () => undefined, wanted: () => true });
  const agents = await driver.agents();
  assert.deepEqual(agents.map(agent => agent.id), ['dsh', 'dsh:deepseek:deepseek-v4.1-flash', 'dsh:relay:gpt-6.3-astra']);
  assert.match(agents.find(agent => agent.id === 'dsh:deepseek:deepseek-v4.1-flash').label, /DeepSeek V4.1 Flash/);
  assert.match(agents.find(agent => agent.id === 'dsh:relay:gpt-6.3-astra').label, /GPT 6.3 Astra/);

  const first = await driver.open('dsh:relay:gpt-6.3-astra', '/phone');
  assert.equal(first, 'dsh/s1');
  assert.deepEqual(selected, [{ id: 's1', provider: 'relay', model: 'gpt-6.3-astra' }]);

  const plain = await driver.open('dsh', '/phone');
  assert.equal(plain, 'dsh/s2');
  assert.equal(selected.length, 1, 'the plain DSH agent keeps the host default model');
});
