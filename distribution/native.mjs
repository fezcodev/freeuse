import { execFileSync } from 'node:child_process';
import { closeSync, cpSync, lstatSync, mkdirSync, openSync, readSync } from 'node:fs';
import { join } from 'node:path';
import { artifact, engines, executable, windowApp } from './engines.mjs';

// What .build holds: path, its executable, and the identifier it is signed with.
const id = 'com.fezcodev.freeuse';
export const parts = [
  ...engines.map(name => [artifact(name), executable(name), `${id}.${name}`]),
  ...(process.platform === 'darwin' ? [[windowApp, join(windowApp, 'Contents/MacOS/FreeUse'), id]] : []),
];

// Only thin, little-endian 64-bit outputs from the native builds are supported.
function checkBinary(path, os, arch) {
  const stat = lstatSync(path);
  if (!stat.isFile() || !(stat.mode & 0o111)) throw new Error(`Expected an executable file: ${path}`);
  const header = Buffer.alloc(20);
  const fd = openSync(path, 'r');
  try {
    if (readSync(fd, header) !== header.length) throw new Error(`Truncated binary: ${path}`);
  } finally {
    closeSync(fd);
  }
  const elf = header.toString('hex', 0, 6) === '7f454c460201';
  const mach = header.readUInt32LE(0) === 0xfeedfacf;
  if (os === 'linux' && elf && header.readUInt16LE(18) === { x64: 62, arm64: 183 }[arch]) return;
  if (os === 'darwin' && mach && header.readUInt32LE(4) === { x64: 0x1000007, arm64: 0x100000c }[arch]) return;
  throw new Error(`Expected a ${os}-${arch} binary: ${path}`);
}

export function copyBuild(source, dest) {
  for (const [, executable] of parts) checkBinary(join(source, executable), process.platform, process.arch);
  mkdirSync(dest);
  for (const [path] of parts) cpSync(join(source, path), join(dest, path), { recursive: true });
}

export function signingArgs(id, path, team, identity) {
  if (!/^[A-Z0-9]{10}$/.test(team)) throw new Error('Specify a ten-character Apple Team ID.');
  const requirement = `identifier "${id}" and anchor apple generic and certificate leaf[subject.OU] = "${team}" ` +
    'and certificate 1[field.1.2.840.113635.100.6.2.6] exists and certificate leaf[field.1.2.840.113635.100.6.1.13] exists';
  const commands = [];
  if (identity !== undefined) {
    if (!identity.startsWith('Developer ID Application: ') || !identity.endsWith(` (${team})`)) {
      throw new Error('Use the full Developer ID Application identity matching the Team ID.');
    }
    commands.push(['--force', '--sign', identity, '--identifier', id, '--options', 'runtime', '--timestamp', path]);
  }
  commands.push(['--verify', '--strict', '--verbose=2', `-R=${requirement}`, path]);
  return commands;
}

export function codesign(dir, team, identity) {
  if (process.platform !== 'darwin') throw new Error('Developer ID signing and verification require macOS.');
  for (const [path, executable, id] of parts) {
    checkBinary(join(dir, executable), 'darwin', process.arch);
    for (const args of signingArgs(id, join(dir, path), team, identity)) {
      execFileSync('/usr/bin/codesign', args, { stdio: 'inherit' });
    }
  }
}
