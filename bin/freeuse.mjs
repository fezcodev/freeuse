#!/usr/bin/env node
import { spawnSync } from 'node:child_process';
import { readFileSync } from 'node:fs';
import { parseArgs } from 'node:util';
import { installApp, serveApp } from '../cli/app.mjs';
import { connect } from '../cli/connect.mjs';
import { checkLive, extension, setup } from '../cli/setup.mjs';
import { binary } from '../distribution/engines.mjs';
import { configPath, loadConfig } from '../packages/bridge/src/config.mjs';
import { readPolicy } from '../packages/bridge/src/live-policy.mjs';
import { runHttp, runStdio } from '../packages/bridge/src/server.mjs';

const { name, version } = JSON.parse(readFileSync(new URL('../package.json', import.meta.url)));
const usage = `FreeUse ${version}

  freeuse setup --config FILE [--extension-id ID] [--allow BUNDLE_ID,...] [--desktop-only]
  freeuse extension                         Show the unpacked Brave extension directory
  freeuse doctor --config FILE [--live]     Check the build; optionally probe extension and permissions
  freeuse app --config FILE                 macOS: install or update the FreeUse app for this configuration
  freeuse mcp --config FILE                 Serve the enabled tools over stdio
  freeuse serve --config FILE               Serve HTTP using an existing authenticated configuration
  freeuse connect HOST --config /FILE [--remote-bin /PATH]   Run remote MCP over existing SSH
  freeuse locked-use enable|disable|status   Let agents use apps while this Mac is locked
  freeuse --version

Setup creates a new local configuration. Only --extension-id registers a Brave host.
No service or credentials are installed, except by locked-use enable, which asks for an administrator's password.
See README.md for platform requirements.`;

const string = { type: 'string' };
const flag = { type: 'boolean' };
const options = {
  setup: { config: string, 'extension-id': string, allow: string, 'desktop-only': flag },
  doctor: { config: string, live: flag },
  app: { config: string },
  'app-helper': { config: string }, // What the FreeUse app starts for itself.
  mcp: { config: string },
  serve: { config: string },
  connect: { config: string, 'remote-bin': string },
  extension: {},
  'locked-use': {},
};

function main([command, ...args]) {
  if (!command || command === '--help' || command === '-h' || args.includes('--help')) return console.log(usage);
  if (command === '--version' || command === '-v') return console.log(version);
  if (!Object.hasOwn(options, command)) throw new Error('Unknown command. See freeuse --help.');
  const { values, positionals } = parseArgs({ args, options: options[command], allowPositionals: ['connect', 'locked-use'].includes(command) });
  if (command === 'extension') return console.log(extension);
  if (command === 'locked-use') {
    if (positionals.length !== 1 || !['enable', 'disable', 'status'].includes(positionals[0])) throw new Error('Use freeuse locked-use enable, disable or status.');
    if (process.platform !== 'darwin') throw new Error('Only a Mac has this.');
    process.exitCode = spawnSync(binary('open-computer-use'), [command, positionals[0]], { stdio: 'inherit' }).status ?? 1;
    return;
  }
  if (!values.config) throw new Error('Specify --config FILE. FreeUse never selects a live bridge config by default.');
  if (command === 'connect') {
    if (positionals.length !== 1) throw new Error('Specify exactly one SSH host.');
    return connect(positionals[0], values.config, values['remote-bin']);
  }
  const file = configPath(values.config);
  if (command === 'setup') {
    return setup(file, { allow: values.allow, extensionId: values['extension-id'], desktopOnly: values['desktop-only'] }, binary);
  }
  // Answers also while the configuration is broken.
  if (command === 'app-helper') return serveApp(file);
  const cfg = loadConfig({ mode: command === 'serve' ? 'serve' : 'stdio', config: file });
  if (cfg.obuCommand || cfg.ocuCommand) throw new Error('Remove obuCommand and ocuCommand from the FreeUse config; this build uses only local engines.');
  cfg.readPolicy = () => readPolicy(file);
  cfg.readPolicy();
  if (command === 'app') return installApp(file);
  if (cfg.tabsOn) cfg.obuCommand = binary('open-browser-use');
  if (cfg.appsOn) cfg.ocuCommand = binary('open-computer-use');
  if (command === 'doctor') {
    console.log(`FreeUse ${version}\nBrowser: ${cfg.obuCommand ?? 'disabled'}\nDesktop: ${cfg.ocuCommand ?? 'disabled'}`);
    if (values.live && !checkLive(cfg, file)) process.exitCode = 3;
    return;
  }
  const serve = command === 'mcp' ? runStdio : runHttp;
  serve(cfg, { name, version });
}

try {
  await main(process.argv.slice(2));
} catch (err) {
  console.error(`freeuse: ${err instanceof SyntaxError ? 'Invalid JSON configuration.' : err.message}`);
  process.exitCode = 2;
}
