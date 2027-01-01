import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { test } from 'node:test';
import { fileURLToPath } from 'node:url';

const cli = fileURLToPath(new URL('../bin/freeuse.mjs', import.meta.url));
const run = (...args) => spawnSync(process.execPath, [cli, ...args], { encoding: 'utf8', timeout: 5000 });

test('help and version do not require engines or configuration', () => {
  assert.match(run('--help').stdout, /freeuse mcp/);
  const { version } = JSON.parse(readFileSync(new URL('../package.json', import.meta.url)));
  assert.equal(run('--version').stdout.trim(), version);
});

test('never implicitly picks up an existing bridge or broadens its policy', () => {
  for (const args of [['mcp'], ['serve'], ['doctor'], ['mcp', '--approve-all'], ['setup']]) {
    const result = run(...args);
    assert.equal(result.status, 2);
    assert.equal(result.stdout, '');
    assert.match(result.stderr, /freeuse:/);
  }
});

test('locked-use takes one known action, and only a Mac has it', () => {
  for (const args of [[], ['recover'], ['enable', 'now']]) assert.match(run('locked-use', ...args).stderr, /enable, disable or status/);
  if (process.platform !== 'darwin') assert.match(run('locked-use', 'enable').stderr, /Only a Mac/);
});

test('configuration checks fail before any engine or listener starts', (t) => {
  const dir = mkdtempSync(join(tmpdir(), 'freeuse-'));
  t.after(() => rmSync(dir, { recursive: true, force: true }));
  const file = join(dir, 'config.json');
  const tabs = { engine: 'open-browser-use' };
  for (const [command, data, error] of [
    ['mcp', '{"example":"sensitive-data",', /Invalid JSON/],
    ['mcp', {}, /both off/],
    ['mcp', { tabs, tabsPaused: 'no' }, /boolean/],
    ['doctor', { tabs, obuCommand: 'other' }, /local engines/],
    ['serve', { tabs }, /host, port and tokenFile/],
    ['serve', { tabs, host: '127.0.0.1', port: 54321, tokenFile: 'unused', approve: 'all' }, /allowlist/],
  ]) {
    writeFileSync(file, typeof data === 'string' ? data : JSON.stringify(data));
    const result = run(command, '--config', file);
    assert.equal(result.status, 2);
    assert.equal(result.stdout, '');
    assert.match(result.stderr, error);
    assert.doesNotMatch(result.stderr, /sensitive-data/);
  }
});
