import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { accessSync, chmodSync, constants, copyFileSync, existsSync, mkdirSync, mkdtempSync, readFileSync, realpathSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { dirname, join } from 'node:path';
import { test } from 'node:test';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { binary, engines, executable } from './engines.mjs';
import { copyBuild, signingArgs } from './native.mjs';

function scratch(t) {
  const dir = realpathSync(mkdtempSync(join(tmpdir(), 'freeuse staging ')));
  t.after(() => rmSync(dir, { recursive: true, force: true }));
  return dir;
}

function fakeBuild(dir) {
  const header = Buffer.alloc(20);
  if (process.platform === 'darwin') {
    header.writeUInt32LE(0xfeedfacf);
    header.writeUInt32LE(process.arch === 'x64' ? 0x1000007 : 0x100000c, 4);
  } else {
    header.write('7f454c460201', 'hex');
    header.writeUInt16LE(process.arch === 'x64' ? 62 : 183, 18);
  }
  for (const name of engines) {
    const path = join(dir, executable(name));
    mkdirSync(dirname(path), { recursive: true });
    writeFileSync(path, header, { mode: 0o755 });
  }
}

test('development resolver uses only .build, never PATH', async t => {
  const dir = scratch(t);
  mkdirSync(join(dir, 'distribution'));
  const resolver = join(dir, 'distribution/engines.mjs');
  copyFileSync(new URL('./engines.mjs', import.meta.url), resolver);
  writeFileSync(join(dir, 'package.json'), '{}');
  const dev = await import(pathToFileURL(resolver));
  assert.throws(() => dev.binary(engines[0]), /npm run build/);
  const build = join(dir, '.build');
  mkdirSync(build);
  fakeBuild(build);
  for (const name of engines) assert.equal(dev.binary(name), join(build, executable(name)));
});

test('rejects unknown engines, missing execute permission, and a mislabeled build before copying', t => {
  assert.throws(() => binary('../other'), /Unknown FreeUse engine/);
  const dir = scratch(t);
  const dest = join(dir, 'out');
  fakeBuild(dir);
  const path = join(dir, executable(engines[1]));
  chmodSync(path, 0o644);
  assert.throws(() => copyBuild(dir, dest), /executable/);
  chmodSync(path, 0o755);
  writeFileSync(path, Buffer.alloc(20));
  assert.throws(() => copyBuild(dir, dest), /Expected a .* binary/);
  assert.equal(existsSync(dest), false);
  fakeBuild(dir);
  copyBuild(dir, dest);
  for (const name of engines) accessSync(join(dest, executable(name)), constants.X_OK);
});

test('Developer ID plan binds the team and engine, and verify alone never signs', () => {
  const team = 'ABCDEFGHIJ';
  const identity = `Developer ID Application: Example (${team})`;
  for (const name of engines) {
    const path = `/build path/${name}`;
    const [sign, verify] = signingArgs(name, path, team, identity);
    assert.deepEqual(sign, ['--force', '--sign', identity, '--identifier', `com.fezcodev.freeuse.${name}`,
      '--options', 'runtime', '--timestamp', path]);
    assert.deepEqual(signingArgs(name, path, team), [verify]);
    assert.deepEqual(verify.slice(0, 2), ['--verify', '--strict']);
    assert.ok(verify[3].includes(`identifier "com.fezcodev.freeuse.${name}"`));
    assert.ok(verify[3].includes(`certificate leaf[subject.OU] = "${team}"`));
    assert.ok(verify[3].includes('1.2.840.113635.100.6.1.13'));
    assert.throws(() => signingArgs(name, path, team, '-'), /Developer ID Application/);
    assert.throws(() => signingArgs(name, path, '1234567890', identity), /matching/);
    assert.throws(() => signingArgs(name, path, 'bad'), /Team ID/);
  }
});

test('offline tarballs resolve only the matching optional native package', {
  skip: process.platform !== 'linux' && 'macOS staging requires real signed builds',
}, async t => {
  const dir = scratch(t);
  fakeBuild(dir);
  const out = join(dir, 'out');
  const stage = fileURLToPath(new URL('./stage.mjs', import.meta.url));
  execFileSync(process.execPath, [stage, out, '--build-dir', dir], {
    cwd: dir, env: { ...process.env, npm_config_cache: join(dir, 'cache'), npm_config_loglevel: 'error' },
  });
  const unpack = name => {
    const root = join(dir, 'node_modules', name);
    mkdirSync(root, { recursive: true });
    const manifest = JSON.parse(readFileSync(join(out, name, 'package.json')));
    execFileSync('tar', ['-xzf', join(out, `${name}-${manifest.version}.tgz`), '--strip-components=1', '-C', root]);
    assert.deepEqual(JSON.parse(readFileSync(join(root, 'package.json'))), manifest);
    assert.equal(manifest.scripts, undefined);
    assert.equal(manifest.private, undefined);
    for (const file of ['LICENSE', 'UPSTREAM.md', 'engines/desktop/THIRD_PARTY_NOTICES.md',
      'engines/browser/LICENSE', 'engines/desktop/LICENSE', 'packages/bridge/LICENSE']) {
      assert.ok(existsSync(join(root, file)), file);
    }
    return { root, manifest };
  };
  const { root, manifest } = unpack('freeuse');
  const extension = 'engines/browser/apps/chrome-extension';
  for (const file of ['packages/bridge/src/server.mjs', `${extension}/manifest.json`, `${extension}/icons/icon-48.png`]) {
    assert.ok(existsSync(join(root, file)), file);
  }
  for (const file of ['.build', 'packages/bridge/dev', `${extension}/fixtures`, `${extension}/history.test.mjs`]) {
    assert.equal(existsSync(join(root, file)), false, file);
  }
  const cli = join(root, manifest.bin.freeuse);
  assert.equal(execFileSync(process.execPath, [cli, '--version'], { encoding: 'utf8' }).trim(), manifest.version);
  const staged = await import(pathToFileURL(join(root, 'distribution/engines.mjs')));
  mkdirSync(join(root, '.build'));
  fakeBuild(join(root, '.build'));
  assert.throws(() => staged.binary(engines[0]), /optional dependencies/);
  for (const target of ['linux-arm64', 'linux-x64', 'darwin-arm64', 'darwin-x64']) {
    assert.equal(manifest.optionalDependencies[`freeuse-${target}`], manifest.version);
  }
  const native = unpack(`freeuse-linux-${process.arch}`);
  assert.deepEqual(native.manifest.os, ['linux']);
  assert.deepEqual(native.manifest.cpu, [process.arch]);
  for (const name of engines) {
    const path = join(native.root, '.build', name);
    assert.equal(staged.binary(name), path);
    assert.deepEqual(readFileSync(path), readFileSync(join(dir, name)));
  }
  writeFileSync(join(native.root, 'package.json'), JSON.stringify({ ...native.manifest, version: '0.0.0-wrong' }));
  assert.throws(() => staged.binary(engines[0]), /mismatched/);
});
