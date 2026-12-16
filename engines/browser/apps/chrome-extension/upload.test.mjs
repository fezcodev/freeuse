import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import test from 'node:test';
import vm from 'node:vm';

const source = await readFile(new URL('./background.js', import.meta.url), 'utf8');
const params = {
  session_id: 'test', turn_id: 'one', tabId: 7, origin: 'https://example.test', selector: '#attachment', files: ['/fixtures/a.txt'],
};

async function fixture({ nodes = [2], names = ['a.txt'], deny = false, moved = false, owned = true } = {}) {
  const calls = [];
  let reads = 0;
  const chrome = {
    tabs: { get: async () => ({ url: ++reads === 2 && moved ? 'https://other.test/' : params.origin }) },
    storage: { local: { get: async () => ({}), set: async () => {} } },
    debugger: {
      onDetach: { addListener() {} }, attach: async () => {},
      async sendCommand(target, method, args) {
        assert.equal(target.tabId, 7);
        calls.push(method);
        switch (method) {
          case 'DOM.getDocument': return { root: { nodeId: 1 } };
          case 'DOM.querySelectorAll': return { nodeIds: nodes };
          case 'DOM.describeNode': return { node: { localName: 'input', attributes: ['type', 'file'] } };
          case 'DOM.setFileInputFiles':
            assert.equal(args.nodeId, 2);
            if (deny) throw new Error('Not allowed');
            return {};
          case 'DOM.resolveNode': return { object: { objectId: 'o1' } };
          case 'Runtime.callFunctionOn': return { result: { value: names } };
          case 'Runtime.releaseObject': return {};
          default: throw new Error(method);
        }
      },
    },
  };
  const prefix = source.slice(0, source.indexOf('chrome.runtime.onInstalled.addListener'));
  const Backend = vm.runInNewContext(`${prefix}\nBrowserBackend;`, { chrome, URL });
  const backend = new Backend();
  await backend.store.ready;
  backend.getSessionTabs = async () => owned ? [{ id: 7 }] : [];
  return { backend, calls };
}

test('file selection is a single verified action without a chooser waiter', async () => {
  const { backend, calls } = await fixture();
  const result = await backend.uploadFiles(params);
  assert.equal(result.verified, true);
  assert.equal(result.selected, 1);
  assert.equal(calls.at(-1), 'Runtime.releaseObject');
  assert.equal(calls.filter(m => m === 'DOM.setFileInputFiles').length, 1);
});

test('rejects unowned, ambiguous, changed or invalid targets before selection', async () => {
  for (const [options, change, reason] of [
    [{ owned: false }, {}, /not part/], [{ nodes: [1, 2] }, {}, /exactly one/],
    [{ moved: true }, {}, /origin/], [{}, { files: ['relative'] }, /absolute/],
    [{}, { files: ['/a', '/b'] }, /only one/],
  ]) {
    const { backend, calls } = await fixture(options);
    await assert.rejects(backend.uploadFiles({ ...params, ...change }), reason);
    assert.ok(!calls.includes('DOM.setFileInputFiles'));
  }
});

test('no retries or fallback after browser refusal or an ambiguous readback', async () => {
  for (const [options, reason] of [[{ deny: true }, /manually/], [{ names: [] }, /unverified/]]) {
    const { backend, calls } = await fixture(options);
    await assert.rejects(backend.uploadFiles(params), reason);
    assert.equal(calls.filter(m => m === 'DOM.setFileInputFiles').length, 1);
  }
});
