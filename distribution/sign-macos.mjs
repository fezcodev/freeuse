import { resolve } from 'node:path';
import { fileURLToPath } from 'node:url';
import { codesign, copyBuild } from './native.mjs';

const build = fileURLToPath(new URL('../.build/', import.meta.url));
const [action, directory, team, ...args] = process.argv.slice(2);
try {
  const sign = action === 'sign' && args.length === 1 && args[0];
  const verify = action === 'verify' && args.length === 0;
  if (!directory || !team || (!sign && !verify)) {
    throw new Error('Usage: sign-macos.mjs sign NEW_DIR TEAM_ID "Developer ID Application: … (TEAM_ID)" | verify DIR TEAM_ID');
  }
  if (process.platform !== 'darwin') throw new Error('Developer ID signing and verification require macOS.');
  const dir = resolve(directory);
  if (sign) copyBuild(build, dir);
  codesign(dir, team, args[0]);
} catch (error) {
  console.error(error.message);
  process.exitCode = 1;
}
