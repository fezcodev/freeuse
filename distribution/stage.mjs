import { execFileSync } from 'node:child_process';
import { copyFileSync, lstatSync, mkdirSync, readFileSync, writeFileSync } from 'node:fs';
import { dirname, join, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';
import { parseArgs } from 'node:util';
import { codesign, copyBuild } from './native.mjs';

const root = fileURLToPath(new URL('../', import.meta.url));
const notices = ['LICENSE', 'UPSTREAM.md', 'engines/browser/LICENSE', 'engines/desktop/LICENSE',
  'engines/desktop/THIRD_PARTY_NOTICES.md', 'packages/bridge/LICENSE'];
const extension = 'engines/browser/apps/chrome-extension';
const targets = ['darwin-arm64', 'darwin-x64', 'linux-arm64', 'linux-x64'];

function runtimeFiles() {
  const tracked = execFileSync('git', ['ls-files', '-z', '--', 'bin', 'cli', 'packages/bridge/src', extension],
    { cwd: root, encoding: 'utf8' });
  return tracked.split('\0').filter(path => path && !path.includes('/fixtures/') && !path.endsWith('.test.mjs'));
}

function stagePackage(output, manifest, files) {
  const dir = join(output, manifest.name);
  mkdirSync(dir);
  for (const file of [...notices, ...files]) {
    const source = join(root, file);
    if (!lstatSync(source).isFile()) throw new Error(`Expected a regular file: ${source}`);
    mkdirSync(dirname(join(dir, file)), { recursive: true });
    copyFileSync(source, join(dir, file));
  }
  writeFileSync(join(dir, 'package.json'), JSON.stringify(manifest, null, 2) + '\n');
  return dir;
}

function main() {
  const { positionals, values } = parseArgs({ allowPositionals: true, options: {
    'build-dir': { type: 'string', default: join(root, '.build') }, 'team-id': { type: 'string' },
  } });
  if (positionals.length !== 1) throw new Error('Usage: stage.mjs NEW_DIR [--build-dir DIR] [--team-id TEAM_ID]');
  const { platform: os, arch: cpu } = process;
  const target = `${os}-${cpu}`;
  if (!targets.includes(target)) throw new Error(`Unsupported target: ${target}`);
  if (os === 'darwin' && !values['team-id']) throw new Error('macOS staging requires --team-id and signed builds.');
  const { version, license, repository, description, bin } = JSON.parse(readFileSync(join(root, 'package.json')));
  const output = resolve(positionals[0]);
  mkdirSync(output);
  const native = stagePackage(output, {
    name: `freeuse-${target}`, version, license, repository, os: [os], cpu: [cpu],
    description: `Native engines for FreeUse (${target}).`,
  }, []);
  const build = join(native, '.build');
  copyBuild(resolve(values['build-dir']), build);
  if (os === 'darwin') codesign(build, values['team-id']);

  const frontend = stagePackage(output, {
    name: 'freeuse', version, license, repository, description, bin, type: 'module', freeuseNative: true,
    engines: { node: '>=20.6' }, // Synchronous import.meta.resolve without a flag.
    optionalDependencies: Object.fromEntries(targets.map(t => [`freeuse-${t}`, version])),
  }, ['README.md', 'examples/browser.json', 'packages/bridge/package.json', 'distribution/engines.mjs', ...runtimeFiles()]);
  for (const cwd of [native, frontend]) {
    execFileSync('npm', ['pack', '--offline', '--ignore-scripts', '--no-update-notifier', '--pack-destination', output],
      { cwd, stdio: 'inherit' });
  }
}

try {
  main();
} catch (error) {
  console.error(error.message);
  process.exitCode = 1;
}
