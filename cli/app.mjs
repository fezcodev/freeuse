import { execFileSync } from 'node:child_process';
import { accessSync, constants, cpSync, existsSync, mkdirSync, readFileSync, readdirSync, renameSync, rmSync, writeFileSync } from 'node:fs';
import { homedir, networkInterfaces, userInfo } from 'node:os';
import { dirname, join } from 'node:path';
import { createInterface } from 'node:readline';
import { fileURLToPath } from 'node:url';
import { binary, macApp } from '../distribution/engines.mjs';
import { HARD_DENY, run, sleep } from '../packages/bridge/src/common.mjs';
import { loadConfig } from '../packages/bridge/src/config.mjs';
import { applyPolicy, PolicyError, readPolicy } from '../packages/bridge/src/live-policy.mjs';
import { stableNode } from '../packages/bridge/src/service.mjs';
import { health } from '../packages/bridge/src/setup.mjs';
import { host as nativeHost } from './setup.mjs';

const appID = 'com.fezcodev.freeuse';
export const engineID = 'com.fezcodev.freeuse.open-computer-use';

// ---------- freeuse app: puts the window and menu bar app into Applications ----------

function writable(dir) {
  try { accessSync(dir, constants.W_OK); return true; } catch { return false; }
}

// Tells the app which node, freeuse and configuration to use. It keeps no settings of its own there.
export const linkFile = (home = homedir()) => join(home, 'Library/Application Support/FreeUse/app.json');

export async function installApp(config, { source = macApp(), dirs = ['/Applications', join(homedir(), 'Applications')], home } = {}) {
  if (process.platform !== 'darwin') throw new Error('The FreeUse app requires macOS.');
  const dir = dirs.find(writable) ?? dirs.at(-1);
  mkdirSync(dir, { recursive: true });
  const app = join(dir, 'FreeUse.app');
  if (existsSync(app)) {
    const id = await run('/usr/bin/plutil', ['-extract', 'CFBundleIdentifier', 'raw', join(app, 'Contents/Info.plist')]);
    if (id.stdout.trim() !== appID) throw new Error(`Refusing to replace ${app}. It is another app.`);
  }
  const link = linkFile(home);
  mkdirSync(dirname(link), { recursive: true, mode: 0o700 });
  writeFileSync(link, JSON.stringify({ node: stableNode(), cli: fileURLToPath(new URL('../bin/freeuse.mjs', import.meta.url)), config }, null, 2) + '\n', { mode: 0o600 });

  const next = join(dir, '.FreeUse-next.app');
  rmSync(next, { recursive: true, force: true });
  cpSync(source, next, { recursive: true });
  const running = `^${app.replace(/[^\w/ -]/g, '\\$&')}/Contents/MacOS/FreeUse`;
  const wasOpen = (await run('/usr/bin/pkill', ['-f', running])).ok;
  for (let i = 0; i < 40 && (await run('/usr/bin/pgrep', ['-f', running])).ok; i++) await sleep(100);
  rmSync(app, { recursive: true, force: true });
  renameSync(next, app);
  // It was in the menu bar: bring it back there, without a window.
  if (wasOpen) await run('/usr/bin/open', ['-g', app, '--args', '--background']);
  console.log(`Installed ${app}\nOpen it like any other app. Permissions, allowed apps and Pause are in it.`);
}

// ---------- the app's own helper ----------

// The service that runs this configuration. FreeUse installs none, so its name can be anything.
export function findService(config, dir = join(homedir(), 'Library/LaunchAgents')) {
  let files = [];
  try { files = readdirSync(dir).filter(name => name.endsWith('.plist')); } catch { /* No such folder. */ }
  for (const name of files) {
    const plist = join(dir, name);
    try {
      if (!readFileSync(plist).includes(config)) continue;
      const job = JSON.parse(execFileSync('/usr/bin/plutil', ['-convert', 'json', '-o', '-', plist], { encoding: 'utf8', timeout: 5000 }));
      const args = job.ProgramArguments ?? [];
      if (args.includes('serve') && args[args.indexOf('--config') + 1] === config) {
        return { label: job.Label, plist, log: job.StandardErrorPath ?? job.StandardOutPath ?? null };
      }
    } catch { /* Not readable, or not a job. */ }
  }
  return null;
}

async function serverState(cfg) {
  // Agents on this Mac can also start FreeUse themselves, without any server.
  if (!cfg.host || !cfg.port || !cfg.tokenFile) return { state: 'local' };
  const host = ['localhost', '0.0.0.0'].includes(cfg.host) ? '127.0.0.1' : cfg.host;
  // Don't follow a LAN address to another machine when this Mac changes networks.
  if (!Object.values(networkInterfaces()).flat().some(nic => nic?.address === host)) return { state: 'no-address' };
  const info = await health(host, cfg.port, 0, cfg.tokenFile);
  if (!info?.ok) return { state: 'stopped' };
  return { state: 'running', version: info.version, connected: info.activity?.sessions ?? null, working: info.activity?.working ?? null };
}

async function readJSON(command, args) {
  try { return JSON.parse((await run(command, args, 10_000)).stdout); } catch { return null; }
}

const permissions = { accessibility: ['Accessibility', 'accessibilityTrusted'], screenshots: ['ScreenCapture', 'screenCaptureGranted'] };

// Using apps while the Mac is locked: null if this build can't, and nothing is installed that could be removed.
async function lockedUse(engine) {
  const now = await readJSON(engine, ['locked-use', 'status', '--json']);
  if (!now) return null;
  const on = now.pluginInstalled || now.brokerInstalled;
  if (!on && !now.bundledPluginVersion) return null;
  return {
    on, works: now.available,
    outdated: on && !!now.bundledPluginVersion && now.installedPluginVersion !== now.bundledPluginVersion,
    missing: ['accessibility', 'inputMonitoring'].filter(name => now[`guardian${name[0].toUpperCase()}${name.slice(1)}`] === false),
  };
}

// The requests that the app sends, one JSON object per line. Only its stdin reaches this, never HTTP or MCP.
export function helper(file, { engine = () => binary('open-computer-use'), browser = () => binary('open-browser-use'), agents } = {}) {
  const read = () => loadConfig({ mode: 'stdio', config: file });
  const engineApp = () => { try { return dirname(dirname(dirname(engine()))); } catch { return null; } };
  let service;
  let sawScreen;

  const requests = {
    async state() {
      const policy = readPolicy(file);
      const cfg = read();
      const server = await serverState(cfg);
      if (!service || server.state === 'stopped') service = findService(file, agents);
      return {
        policy, server, browser: cfg.tabs.browser, blocked: [...HARD_DENY],
        service: service?.label ?? null, log: service?.log && existsSync(service.log) ? service.log : null,
        engine: cfg.appsOn ? engineApp() : null,
      };
    },

    // null: no answer, so unknown.
    async checks() {
      const cfg = read();
      const socket = cfg.obuSocket ? ['--socket', cfg.obuSocket] : [];
      const [mac, info, locked] = await Promise.all([
        cfg.appsOn ? readJSON(engine(), ['doctor', '--json']) : null,
        cfg.tabsOn ? readJSON(browser(), ['info', '--timeout', '2s', ...socket]) : null,
        cfg.appsOn && process.platform === 'darwin' ? lockedUse(engine()) : null,
      ]);
      const screenshots = mac?.[permissions.screenshots[1]] ?? null;
      // A running engine never learns that it may take screenshots now. The server starts a new one for the next call.
      if (sawScreen === false && screenshots) await run('/usr/bin/pkill', ['-f', `^${engine().replace(/[^\w/ -]/g, '\\$&')} mcp`]);
      sawScreen = screenshots ?? sawScreen;
      return {
        accessibility: mac?.[permissions.accessibility[1]] ?? null, screenshots,
        browser: cfg.tabsOn ? info?.result?.metadata?.nativeHostName === nativeHost : null,
        lockedUse: locked,
      };
    },

    async save({ revision, patch }) {
      return { policy: applyPolicy(file, revision, patch) };
    },

    // Before a person allows FreeUse in System Settings. An entry from an older build still looks switched on
    // there but no longer counts, so it goes first. From macOS 27.3 on, only apps that asked can be picked.
    async prepare({ permission, ask }) {
      const [list, key] = permissions[permission];
      if ((await readJSON(engine(), ['doctor', '--json']))?.[key] !== false) return {};
      await run('/usr/bin/tccutil', ['reset', list, engineID], 10_000);
      if (ask) await run(engine(), ['request-permission', permission], 10_000);
      return {};
    },

    // Both ways change the login rules, so macOS asks an administrator for the password.
    async lockedUse({ on }) {
      const done = await run(engine(), ['locked-use', on ? 'enable' : 'disable'], 600_000);
      const why = done.stderr.trim();
      if (!done.ok && !why.includes('(-128)')) { // -128: somebody pressed Cancel.
        throw new PolicyError(/execution error: ([\s\S]*?) \(-?\d+\)$/m.exec(why)?.[1] || why.split('\n').at(-1) || 'FreeUse could not do that.');
      }
      return {};
    },

    async start() {
      service = findService(file, agents);
      if (!service) throw new PolicyError('No background service runs this configuration.');
      const domain = `gui/${userInfo().uid}`;
      const job = `${domain}/${service.label}`;
      const known = (await run('/bin/launchctl', ['print', job])).ok;
      const started = await run('/bin/launchctl', known ? ['kickstart', job] : ['bootstrap', domain, service.plist]);
      if (!started.ok) throw new PolicyError('macOS could not start the server. The log may say why.');
      const cfg = read();
      await health(cfg.host, cfg.port, 10_000, cfg.tokenFile);
      return {};
    },
  };

  return async line => {
    let id;
    try {
      const { do: name, ...request } = JSON.parse(line);
      id = request.id;
      if (!Object.hasOwn(requests, name)) throw new PolicyError('Unknown request.');
      return { id, ok: await requests[name](request) };
    } catch (err) {
      return { id, error: err instanceof PolicyError ? err.message : 'FreeUse could not do that. Check its configuration.' };
    }
  };
}

export function serveApp(file) {
  const answer = helper(file);
  const input = createInterface({ input: process.stdin });
  input.on('line', async line => process.stdout.write(JSON.stringify(await answer(line)) + '\n'));
  input.on('close', () => process.exit(0));
}
