import assert from 'node:assert/strict';
import { mkdtempSync, readFileSync, rmSync, statSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import test from 'node:test';
import { extension, hostPath, settings, setup } from '../cli/setup.mjs';
import { sshArgs } from '../cli/connect.mjs';

const extensionId = 'abcdefghijklmnop'.repeat(2);

test('setup is opt-in, repeatable and never repoints an existing native host', t => {
  const home = mkdtempSync(join(tmpdir(), 'freeuse-setup-'));
  const prior = process.env.HOME;
  process.env.HOME = home;
  t.after(() => {
    if (prior === undefined) delete process.env.HOME;
    else process.env.HOME = prior;
    rmSync(home, { recursive: true, force: true });
  });
  const file = join(home, 'profile/config.json');
  const manifest = hostPath();
  assert.ok(manifest.startsWith(home + '/'));
  const binary = name => join(home, name);
  setup(file, {}, binary);
  assert.equal(statSync(file).mode & 0o777, 0o600);
  assert.equal(JSON.parse(readFileSync(file)).apps.engine, 'off');
  assert.equal(statSync(manifest, { throwIfNoEntry: false }), undefined);
  setup(file, { extensionId }, binary);
  setup(file, { extensionId }, binary);
  const registered = JSON.parse(readFileSync(manifest));
  assert.equal(registered.name, 'dev.fezco.freeuse');
  assert.equal(registered.path, binary('open-browser-use'));
  assert.deepEqual(registered.allowed_origins, [`chrome-extension://${extensionId}/`]);
  const worker = readFileSync(join(extension, 'background.js'), 'utf8');
  assert.ok(worker.includes(`const NATIVE_HOST_NAME = "${registered.name}"`));
  assert.throws(() => setup(file, { extensionId: 'p'.repeat(32) }, binary), /Refusing/);
  assert.deepEqual(JSON.parse(readFileSync(manifest)), registered);
  writeFileSync(file, '{"tabsPaused":true}');
  assert.throws(() => setup(file, {}, binary), /Refusing/);
  assert.equal(JSON.parse(readFileSync(file)).tabsPaused, true);
});

test('Brave registration and macOS app configuration are explicit', () => {
  assert.equal(hostPath('darwin', '/Users/test'), '/Users/test/Library/Application Support/Google/Chrome/NativeMessagingHosts/dev.fezco.freeuse.json');
  assert.equal(hostPath('linux', '/home/test'), '/home/test/.config/BraveSoftware/Brave-Browser/NativeMessagingHosts/dev.fezco.freeuse.json');
  assert.throws(() => settings({ extensionId: '*' }), /extension ID/);
  for (const allow of ['*', 'Slack', 'com.apple.Terminal', 'com.example.A,']) {
    assert.throws(() => settings({ allow }, 'darwin'), /bundle IDs/);
  }
  assert.throws(() => settings({ allow: 'com.example.App' }, 'linux'), /macOS/);
  const desktop = settings({ desktopOnly: true, allow: 'com.example.App' }, 'darwin');
  assert.equal(desktop.tabs.engine, 'off');
  assert.deepEqual(desktop.apps.allow, ['com.example.App']);
});

test('remote MCP uses noninteractive SSH without forwarding or config interpolation', () => {
  const args = sshArgs('user@devbox', '/home/user/config.json', '/opt/bin/freeuse');
  assert.ok(args.includes('StrictHostKeyChecking=yes'));
  assert.ok(args.includes('BatchMode=yes'));
  assert.ok(args.includes('ForwardAgent=no'));
  assert.ok(args.includes('ServerAliveInterval=15'));
  assert.ok(args.includes('ServerAliveCountMax=4'));
  assert.deepEqual(args.slice(-5), ['user@devbox', '/opt/bin/freeuse', 'mcp', '--config', '/home/user/config.json']);
  for (const target of ['-V', 'bad host', 'user@-V', 'host;other']) assert.throws(() => sshArgs(target, '/config'));
  for (const path of ['~/config', '/a b', '/x;whoami', '/config\n', '/$(id)']) {
    assert.throws(() => sshArgs('host', path));
    assert.throws(() => sshArgs('host', '/config', path));
  }
});
