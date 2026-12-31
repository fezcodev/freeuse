import { accessSync, constants, readFileSync, statSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

const root = fileURLToPath(new URL('../', import.meta.url));
const pkg = JSON.parse(readFileSync(join(root, 'package.json')));
export const engines = ['open-browser-use', 'open-computer-use'];
// What the build puts in .build for an engine; on macOS the desktop engine is an app folder (see Makefile).
export const artifact = name => (process.platform === 'darwin' && name === 'open-computer-use' ? 'FreeUse.app' : name);
export const executable = name => (artifact(name) === name ? name : join(artifact(name), 'Contents/MacOS', name));

function nativeRoot() {
  const name = `freeuse-${process.platform}-${process.arch}`;
  if (pkg.optionalDependencies?.[name] !== pkg.version) throw new Error(`Unsupported FreeUse target: ${name}`);
  try {
    const path = fileURLToPath(import.meta.resolve(`${name}/package.json`));
    const native = JSON.parse(readFileSync(path));
    if (native.name === name && native.version === pkg.version) return dirname(path);
  } catch { /* npm can omit optional dependencies. */ }
  throw new Error(`Missing or mismatched ${name}@${pkg.version}. Reinstall freeuse with optional dependencies enabled.`);
}

// The window and menu bar app. The engine can't sit inside it: macOS would then count screenshots as this app's.
export const windowApp = 'app/FreeUse.app';

export function binary(name) {
  if (!engines.includes(name)) throw new Error(`Unknown FreeUse engine: ${name}`);
  return built(executable(name));
}

export const macApp = () => dirname(dirname(dirname(built(join(windowApp, 'Contents/MacOS/FreeUse')))));

function built(file) {
  const path = join(pkg.freeuseNative ? nativeRoot() : root, '.build', file);
  try {
    accessSync(path, constants.X_OK);
    if (statSync(path).isFile()) return path;
  } catch { /* Give the same instructions for missing and non-executable builds. */ }
  const fix = pkg.freeuseNative ? 'Reinstall freeuse with optional dependencies enabled.' : 'Run npm run build first.';
  throw new Error(`Cannot execute ${path}. ${fix}`);
}
