import assert from 'node:assert/strict';
import { execFile, execFileSync, spawn } from 'node:child_process';
import { once } from 'node:events';
import { promisify } from 'node:util';
import { hostPath } from '../cli/setup.mjs';
import { artifact, binary } from '../distribution/engines.mjs';
import { existsSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { test } from 'node:test';
import { fileURLToPath } from 'node:url';
import { McpChild } from '../packages/bridge/src/engines/mcp-child.mjs';

const root = fileURLToPath(new URL('../', import.meta.url));
const cli = join(root, 'bin/freeuse.mjs');
const version = JSON.parse(readFileSync(join(root, 'package.json'))).version;

async function start(t, command, args) {
  const child = new McpChild({ name: command, command, args, startTimeoutMs: 5000 });
  t.after(() => child.close());
  return child.start();
}

test('FreeUse serves the exact local browser catalog and honors live pause', async (t) => {
  const dir = mkdtempSync(join(tmpdir(), 'freeuse-'));
  t.after(() => rmSync(dir, { recursive: true, force: true }));
  const file = join(dir, 'config.json');
  const cfg = JSON.parse(readFileSync(join(root, 'examples/browser.json')));
  cfg.obuSocket = join(dir, 'not-connected.sock');
  writeFileSync(file, JSON.stringify(cfg));
  const report = execFileSync(process.execPath, [cli, 'doctor', '--config', file], { cwd: dir, encoding: 'utf8' });
  assert.ok(report.includes(join(root, '.build/open-browser-use')));
  assert.match(report, /Desktop: disabled/);
  const browser = await start(t, join(root, '.build/open-browser-use'), ['mcp']);
  const server = await start(t, process.execPath, [cli, 'mcp', '--config', file]);
  assert.equal(server.version, version);
  assert.deepEqual(browser.tools.map(tool => tool.name).sort(), [
    'ping', 'info', 'tabs', 'user_tabs', 'history', 'open_tab', 'claim_tab', 'close_tab', 'navigate', 'wait_load',
    'page_info', 'cdp', 'move_mouse', 'wait_file_chooser', 'set_file_chooser_files', 'finalize_tabs',
    'name_session', 'turn_ended', 'call', 'run_action_plan',
  ].sort());
  assert.deepEqual(server.tools, browser.tools);
  writeFileSync(file, JSON.stringify({ ...cfg, tabsPaused: true }));
  const result = await server.call('ping', {});
  assert.equal(result.isError, true);
  assert.match(result.content[0].text, /Browser control is paused/);
});

test('generated host manifest connects to an isolated FreeUse relay with a mock extension', {
  timeout: 10000, skip: process.platform !== 'linux',
}, async t => {
  const home = mkdtempSync(join(tmpdir(), 'fu-'));
  t.after(() => rmSync(home, { recursive: true, force: true }));
  const env = { ...process.env, HOME: home };
  const file = join(home, 'config.json');
  const id = 'abcdefghijklmnop'.repeat(2);
  execFileSync(process.execPath, [cli, 'setup', '--config', file, '--extension-id', id], { env });
  const manifest = JSON.parse(readFileSync(hostPath('linux', home)));
  const host = spawn(manifest.path, [manifest.allowed_origins[0]], { env, stdio: 'pipe' });
  t.after(() => host.kill());
  const [status] = await once(host.stderr, 'data', { signal: AbortSignal.timeout(3000) });
  assert.match(status.toString(), /FreeUse native host listening/);
  const probe = promisify(execFile)(process.execPath, [cli, 'doctor', '--config', file, '--live'], { env, timeout: 5000 });
  const respond = async () => {
    let frame = Buffer.alloc(0);
    for await (const chunk of host.stdout) {
      frame = Buffer.concat([frame, chunk]);
      if (frame.length < 4 || frame.length < 4 + frame.readUInt32LE()) continue;
      const request = JSON.parse(frame.subarray(4));
      assert.equal(request.method, 'getInfo');
      const reply = Buffer.from(JSON.stringify({ jsonrpc: '2.0', id: request.id,
        result: { metadata: { extensionId: id, nativeHostName: manifest.name } } }));
      const header = Buffer.alloc(4);
      header.writeUInt32LE(reply.length);
      host.stdin.write(Buffer.concat([header, reply]));
      return;
    }
    assert.fail('native host stopped before the probe');
  };
  const [{ stdout }] = await Promise.all([probe, respond()]);
  assert.match(stdout, /FreeUse extension: connected/);
});

test('Linux desktop binary speaks MCP without GUI access', { skip: process.platform !== 'linux' }, async (t) => {
  const desktop = await start(t, binary('open-computer-use'), ['mcp']);
  assert.ok(desktop.tools.some(tool => tool.name === 'get_app_state'));
});

// Opens a TextEdit window and needs the Accessibility and Screen Recording permissions, which the workflow gives to FreeUse.
test('several macOS sessions can take screenshots', {
  timeout: 60000, skip: process.platform !== 'darwin' || !process.env.CI || !existsSync(join(root, '.build', artifact('open-computer-use'))),
}, async t => {
  const dir = mkdtempSync(join(tmpdir(), 'freeuse-'));
  const file = join(dir, 'screenshot.txt');
  writeFileSync(file, 'hello');
  execFileSync('open', ['-g', '-a', 'TextEdit', file]);
  t.after(() => {
    execFileSync('pkill', ['-x', 'TextEdit']);
    rmSync(dir, { recursive: true, force: true });
  });
  await new Promise(resolve => setTimeout(resolve, 5000));
  const [a, b] = await Promise.all([1, 2].map(() => start(t, binary('open-computer-use'), ['mcp'])));
  for (const session of [a, b, a]) {
    const { content } = await session.call('get_app_state', { app: 'com.apple.TextEdit' });
    assert.ok(content.some(part => part.type === 'image'), content.map(part => part.text).join('\n'));
  }
});
