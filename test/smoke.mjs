import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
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
  assert.ok(browser.tools.some(tool => tool.name === 'open_tab'));
  assert.deepEqual(server.tools, browser.tools);
  writeFileSync(file, JSON.stringify({ ...cfg, tabsPaused: true }));
  const result = await server.call('ping', {});
  assert.equal(result.isError, true);
  assert.match(result.content[0].text, /Browser control is paused/);
});

test('Linux desktop binary speaks MCP without GUI access', { skip: process.platform !== 'linux' }, async (t) => {
  const desktop = await start(t, join(root, '.build/open-computer-use'), ['mcp']);
  assert.ok(desktop.tools.some(tool => tool.name === 'get_app_state'));
});
