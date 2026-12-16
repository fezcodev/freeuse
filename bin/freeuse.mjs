#!/usr/bin/env node
import { accessSync, constants, readFileSync, statSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import { parseArgs } from 'node:util';
import { configPath, loadConfig } from '../packages/bridge/src/config.mjs';
import { readPolicy } from '../packages/bridge/src/live-policy.mjs';
import { runHttp, runStdio } from '../packages/bridge/src/server.mjs';

const { name, version } = JSON.parse(readFileSync(new URL('../package.json', import.meta.url)));
const usage = `FreeUse ${version}

  freeuse doctor --config FILE   Check policy and local engine binaries, without starting them
  freeuse mcp    --config FILE   Serve the enabled tools over stdio
  freeuse serve  --config FILE   Serve authenticated HTTP using an existing bridge config
  freeuse --version

Build with npm run build. Config files are trusted local files; see examples/browser.json.`;

function binary(name) {
  const path = fileURLToPath(new URL(`../.build/${name}`, import.meta.url));
  try {
    accessSync(path, constants.X_OK);
    if (statSync(path).isFile()) return path;
  } catch { /* Report one actionable build error for missing and non-executable files. */ }
  throw new Error(`Cannot execute ${path}. Run npm run build first.`);
}

function main([command, ...args]) {
  if (!command || command === '--help' || command === '-h') return console.log(usage);
  if (command === '--version' || command === '-v') return console.log(version);
  if (!['doctor', 'mcp', 'serve'].includes(command)) throw new Error('Unknown command. See freeuse --help.');
  const { values } = parseArgs({ args, options: { config: { type: 'string' } } });
  if (!values.config) throw new Error('Specify --config FILE. FreeUse never selects a live bridge config by default.');
  const file = configPath(values.config);
  const cfg = loadConfig({ mode: command === 'serve' ? 'serve' : 'stdio', config: file });
  if (cfg.obuCommand || cfg.ocuCommand) throw new Error('Remove obuCommand and ocuCommand from the FreeUse config; this build uses only local engines.');
  cfg.readPolicy = () => readPolicy(file);
  cfg.readPolicy();
  if (cfg.tabsOn) cfg.obuCommand = binary('open-browser-use');
  if (cfg.appsOn) cfg.ocuCommand = binary('open-computer-use');

  if (command === 'doctor') {
    console.log(`FreeUse ${version}\nBrowser: ${cfg.obuCommand ?? 'disabled'}\nDesktop: ${cfg.ocuCommand ?? 'disabled'}`);
    return;
  }
  const serve = command === 'mcp' ? runStdio : runHttp;
  serve(cfg, { name, version });
}

try {
  main(process.argv.slice(2));
} catch (err) {
  console.error(`freeuse: ${err instanceof SyntaxError ? 'Invalid JSON configuration.' : err.message}`);
  process.exitCode = 2;
}
