import { execFileSync } from 'node:child_process';
import { lstatSync, mkdirSync, readFileSync, writeFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { isDeepStrictEqual } from 'node:util';
import { HARD_DENY } from '../packages/bridge/src/common.mjs';
import { normalizeConfig } from '../packages/bridge/src/config.mjs';
import { nativeMessagingDir } from '../packages/bridge/src/engines/install.mjs';
import { readPolicyFromConfig } from '../packages/bridge/src/live-policy.mjs';

export const extension = fileURLToPath(new URL('../engines/browser/apps/chrome-extension/', import.meta.url));
export const host = 'dev.fezco.freeuse';
// macOS gives the permissions to FreeUse, not to node or the terminal that starts it.
const permissionsHelp = file => `Mac apps need your permission. Install the FreeUse app, then open it from Applications and follow it:\nnode "${fileURLToPath(new URL('../bin/freeuse.mjs', import.meta.url))}" app --config "${file}"`;

export function hostPath(platform = process.platform, home) {
  if (!['linux', 'darwin'].includes(platform)) throw new Error('Brave setup requires Linux or macOS.');
  return join(nativeMessagingDir('brave', platform, home), `${host}.json`);
}

export function settings({ allow, extensionId, desktopOnly }, platform = process.platform) {
  if (desktopOnly && extensionId) throw new Error('--desktop-only cannot be combined with --extension-id');
  if (desktopOnly && !allow) throw new Error('--desktop-only requires --allow with exact macOS bundle IDs');
  if (extensionId !== undefined && !/^[a-p]{32}$/.test(extensionId)) throw new Error('Expected a 32-character extension ID from brave://extensions.');
  const ids = allow?.split(',').map(id => id.trim()) ?? [];
  if (ids.some(id => !/^[a-z0-9-]+(?:\.[a-z0-9-]+)+$/i.test(id) || HARD_DENY.has(id.toLowerCase()))) {
    throw new Error('Expected allowed exact bundle IDs, not app names, blocked apps or wildcards.');
  }
  const config = {
    apps: ids.length ? { engine: 'open-computer-use', allow: ids } : { engine: 'off' },
    tabs: desktopOnly ? { engine: 'off' } : { engine: 'open-browser-use', browser: 'brave' },
  };
  const opts = { appsSupported: platform === 'darwin' };
  normalizeConfig(config, opts);
  readPolicyFromConfig(config, opts);
  return config;
}

// A retry may finish an interrupted setup, but never overwrite a different policy or host.
function ensureJSON(path, expected) {
  const existing = lstatSync(path, { throwIfNoEntry: false });
  if (existing) {
    if (!existing.isFile() || !isDeepStrictEqual(JSON.parse(readFileSync(path, 'utf8')), expected)) {
      throw new Error(`Refusing to replace ${path}. Review the existing file first.`);
    }
    return;
  }
  mkdirSync(dirname(path), { recursive: true, mode: 0o700 });
  writeFileSync(path, JSON.stringify(expected, null, 2) + '\n', { mode: 0o600, flag: 'wx' });
}

export function setup(file, options, binary) {
  const config = settings(options);
  const desktop = config.apps.engine === 'off' ? null : binary('open-computer-use');
  const browser = options.desktopOnly ? null : binary('open-browser-use');
  ensureJSON(file, config);
  console.log(`Configuration: ${file}`);
  if (browser && options.extensionId) {
    const path = hostPath();
    ensureJSON(path, {
      name: host, description: 'FreeUse browser host', type: 'stdio', path: browser,
      allowed_origins: [`chrome-extension://${options.extensionId}/`],
    });
    console.log(`Brave native host: ${path}\nReload FreeUse at brave://extensions.`);
  } else if (browser) {
    console.log(`In a dedicated Brave profile, open brave://extensions, enable Developer mode and Load unpacked:\n${extension}\nRepeat this setup command with --extension-id ID from the FreeUse card to register the native host.`);
  }
  if (desktop) console.log(permissionsHelp(file));
  console.log('Check readiness with freeuse doctor --config FILE --live.');
}

export function checkLive(cfg, file) {
  let ready = true;
  function probe(command, args) {
    try {
      return JSON.parse(execFileSync(command, args, { timeout: 5000, stdio: ['ignore', 'pipe', 'pipe'] }));
    } catch { return null; }
  }
  if (cfg.tabsOn) {
    const args = ['info', '--timeout', '2s'];
    if (cfg.obuSocket) args.push('--socket', cfg.obuSocket);
    const info = probe(cfg.obuCommand, args)?.result;
    const connected = info?.metadata?.nativeHostName === host;
    console.log(`FreeUse extension: ${connected ? 'connected' : 'not connected; check the browser extension and native host'}`);
    if (!connected && !cfg.obuSocket && cfg.tabs.browser === 'brave') {
      const path = hostPath();
      if (!lstatSync(path, { throwIfNoEntry: false })) {
        console.log(`Missing Brave native host: ${path}\nRepeat setup with --extension-id, then reload FreeUse at brave://extensions.`);
      } else {
        console.log('Reload FreeUse at brave://extensions and check the extension popup for the native host error.');
      }
    }
    ready &&= connected;
  }
  if (cfg.appsOn) {
    const info = probe(cfg.ocuCommand, ['doctor', '--json']);
    for (const [label, key] of [['Accessibility', 'accessibilityTrusted'], ['Screen Recording', 'screenCaptureGranted']]) {
      const granted = info?.[key] === true;
      console.log(`${label}: ${granted ? 'granted' : info ? 'missing' : 'unknown'}`);
      ready &&= granted;
    }
    if (info && !info.allGranted) console.log(permissionsHelp(file));
  }
  return ready;
}
