import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { createServer } from 'node:http';
import { existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, statSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { test } from 'node:test';
import { fileURLToPath } from 'node:url';
import { findService, helper, installApp, linkFile } from '../cli/app.mjs';

const mac = process.platform === 'darwin';
const tabs = { engine: 'open-browser-use', browser: 'brave' };
const token = 't'.repeat(40);

function scratch(t, config) {
  const dir = mkdtempSync(join(tmpdir(), 'freeuse-app-'));
  t.after(() => rmSync(dir, { recursive: true, force: true }));
  const file = join(dir, 'config.json');
  if (config) writeFileSync(file, JSON.stringify(config));
  const program = (name, body) => {
    writeFileSync(join(dir, name), `#!/bin/sh\n${body}\n`, { mode: 0o755 });
    return () => join(dir, name);
  };
  return { dir, file, program };
}

const asker = answer => {
  let id = 0;
  return async (name, rest = {}) => {
    const reply = await answer(JSON.stringify({ id: ++id, do: name, ...rest }));
    assert.equal(reply.id, id);
    return reply;
  };
};

test('the helper reports settings and saves exactly one revision', async t => {
  const { dir, file } = scratch(t, { tabs });
  const ask = asker(helper(file, { agents: dir }));
  const { ok } = await ask('state');
  assert.deepEqual(ok.server, { state: 'local' });
  assert.deepEqual([ok.policy.appsOn, ok.policy.tabsOn, ok.policy.pausedUntil, ok.browser, ok.service, ok.engine], [false, true, 0, 'brave', null, null]);
  assert.ok(ok.blocked.includes('com.fezcodev.freeuse') && ok.blocked.includes('com.fezcodev.freeuse.open-computer-use'));
  const paused = await ask('save', { revision: ok.policy.revision, patch: { pausedUntil: -1 } });
  assert.equal(paused.ok.policy.pausedUntil, -1);
  assert.equal(JSON.parse(readFileSync(file)).pausedUntil, -1);
  assert.match((await ask('save', { revision: ok.policy.revision, patch: { pausedUntil: 0 } })).error, /changed elsewhere/);
  for (const patch of [{ tokenFile: 'x' }, { approve: 'all' }]) {
    assert.match((await ask('save', { revision: paused.ok.policy.revision, patch })).error, /Unknown live setting/);
  }
  assert.match((await ask('constructor')).error, /Unknown request/);
  assert.equal(JSON.parse(readFileSync(file)).pausedUntil, -1);
});

test('the helper keeps answering while the configuration is broken, without quoting it', async t => {
  const { dir, file } = scratch(t);
  const ask = asker(helper(file, { agents: dir }));
  writeFileSync(file, '{"tokenFile":"sensitive-data",');
  for (const name of ['state', 'checks', 'start']) {
    const reply = await ask(name);
    assert.ok(reply.error);
    assert.doesNotMatch(reply.error, /sensitive-data/);
  }
  writeFileSync(file, JSON.stringify({ tabs }));
  assert.ok((await ask('state')).ok);
});

test('the helper asks this server, with its token, who is connected and who works', async t => {
  const { dir, file } = scratch(t);
  const server = createServer((req, res) => {
    const known = req.headers.authorization === `Bearer ${token}`;
    res.end(JSON.stringify({ ok: true, version: '1.2.3', ...(known ? { activity: { sessions: 3, calls: 0, working: 1 } } : {}) }));
  });
  await new Promise(resolve => server.listen(0, '127.0.0.1', resolve));
  writeFileSync(join(dir, 'token'), token);
  writeFileSync(file, JSON.stringify({ tabs, host: '127.0.0.1', port: server.address().port, tokenFile: join(dir, 'token') }));
  const ask = asker(helper(file, { agents: dir }));
  assert.deepEqual((await ask('state')).ok.server, { state: 'running', version: '1.2.3', connected: 3, working: 1 });
  writeFileSync(join(dir, 'token'), 'x'.repeat(40));
  assert.deepEqual((await ask('state')).ok.server, { state: 'running', version: '1.2.3', connected: null, working: null });
  await new Promise(resolve => server.close(resolve));
  assert.deepEqual((await ask('state')).ok.server, { state: 'stopped' });
  assert.match((await ask('start')).error, /No background service/);
});

test('the browser check needs the FreeUse extension', async t => {
  const { file, program } = scratch(t, { tabs });
  const answers = body => asker(helper(file, { browser: program('browser', body) }))('checks');
  const info = name => `echo '{"result":{"metadata":{"nativeHostName":"${name}"}}}'`;
  assert.deepEqual((await answers(info('dev.fezco.freeuse'))).ok, { accessibility: null, screenshots: null, browser: true, lockedUse: null });
  assert.equal((await answers(info('another.host'))).ok.browser, false);
  assert.equal((await answers('exit 1')).ok.browser, false);
});

test('macOS permissions come from the engine itself; no answer stays unknown', { skip: !mac }, async t => {
  const { dir, file, program } = scratch(t, { apps: { engine: 'open-computer-use', allow: ['com.example.App'] } });
  const checks = async body => (await asker(helper(file, { agents: dir, engine: program('engine', body) }))('checks')).ok;
  assert.deepEqual(await checks(`echo '{"accessibilityTrusted":true,"screenCaptureGranted":false}'`), { accessibility: true, screenshots: false, browser: null, lockedUse: null });
  assert.deepEqual(await checks('exit 1'), { accessibility: null, screenshots: null, browser: null, lockedUse: null });
});

test('tells whether apps work on the locked Mac, and why a change of it failed', { skip: !mac }, async t => {
  const { dir, file, program } = scratch(t, { apps: { engine: 'open-computer-use', allow: ['com.example.App'] } });
  const ask = body => asker(helper(file, { agents: dir, engine: program('engine', body) }));
  const locked = async status => (await ask(`[ "$1" = doctor ] && echo '{}' || echo '${JSON.stringify(status)}'`)('checks')).ok.lockedUse;
  const off = { pluginInstalled: false, brokerInstalled: false, available: false };
  assert.equal(await locked(off), null);
  assert.deepEqual(await locked({ ...off, bundledPluginVersion: '2' }), { on: false, works: false, outdated: false, missing: [] });
  assert.deepEqual(await locked({ pluginInstalled: true, brokerInstalled: true, available: false, installedPluginVersion: '1', bundledPluginVersion: '2', guardianAccessibility: true, guardianInputMonitoring: false }),
    { on: true, works: false, outdated: true, missing: ['inputMonitoring'] });
  assert.equal((await locked({ ...off, pluginInstalled: true })).on, true, 'also what is only left over can be removed');
  const change = body => ask(body)('lockedUse', { on: true });
  assert.deepEqual((await change('[ "$*" = "locked-use enable" ]')).ok, {});
  assert.deepEqual((await change('echo "0:9: execution error: User canceled. (-128)" >&2; echo "Not completed." >&2; exit 1')).ok, {});
  assert.equal((await change('echo "0:9: execution error: Not done: It is there already. (1)" >&2; echo "Not completed." >&2; exit 1')).error, 'Not done: It is there already.');
  assert.equal((await change('echo "Unlock the Mac first." >&2; exit 1')).error, 'Unlock the Mac first.');
});

test('finds the service that runs exactly this configuration', { skip: !mac }, t => {
  const { dir, file } = scratch(t, { tabs });
  const job = (name, args) => {
    writeFileSync(join(dir, `${name}.plist`), JSON.stringify({ Label: name, ProgramArguments: args, StandardErrorPath: join(dir, 'log') }));
    execFileSync('plutil', ['-convert', 'xml1', join(dir, `${name}.plist`)]);
  };
  job('a.other', ['node', 'freeuse.mjs', 'serve', '--config', `${file}.other`]);
  job('b.not-a-server', ['node', 'freeuse.mjs', 'doctor', '--config', file]);
  assert.equal(findService(file, dir), null);
  job('c.server', ['node', 'freeuse.mjs', 'serve', '--config', file]);
  assert.deepEqual(findService(file, dir), { label: 'c.server', plist: join(dir, 'c.server.plist'), log: join(dir, 'log') });
});

test('installs and replaces only the FreeUse app, and links it to this configuration', { skip: !mac }, async t => {
  const { dir, file } = scratch(t, { tabs });
  const bundle = (path, id, version) => {
    mkdirSync(join(path, 'Contents/MacOS'), { recursive: true });
    writeFileSync(join(path, 'Contents/MacOS/FreeUse'), version, { mode: 0o755 });
    writeFileSync(join(path, 'Contents/Info.plist'), `<plist version="1.0"><dict><key>CFBundleIdentifier</key><string>${id}</string></dict></plist>`);
    return path;
  };
  const dirs = [join(dir, 'missing'), join(dir, 'Applications')];
  const install = version => installApp(file, { source: bundle(join(dir, `source-${version}/FreeUse.app`), 'com.fezcodev.freeuse', version), dirs, home: dir });
  await install('1');
  await install('2');
  const app = join(dirs[1], 'FreeUse.app');
  assert.equal(readFileSync(join(app, 'Contents/MacOS/FreeUse'), 'utf8'), '2');
  assert.equal(existsSync(join(dirs[1], '.FreeUse-next.app')), false);
  const link = JSON.parse(readFileSync(linkFile(dir)));
  assert.equal(link.config, file);
  assert.equal(link.cli, fileURLToPath(new URL('../bin/freeuse.mjs', import.meta.url)));
  assert.equal(statSync(linkFile(dir)).mode & 0o777, 0o600);
  rmSync(app, { recursive: true });
  bundle(app, 'com.example.other', '0');
  await assert.rejects(install('3'), /another app/);
  assert.equal(readFileSync(join(app, 'Contents/MacOS/FreeUse'), 'utf8'), '0');
});
