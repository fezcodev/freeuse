import { spawn } from 'node:child_process';

// SSH receives one remote shell command. Only accept an alias and simple absolute paths.
export function sshArgs(target, config, executable = 'freeuse') {
  if (!/^(?:[a-z0-9_][a-z0-9_.-]*@)?[a-z0-9][a-z0-9_.-]*$/i.test(target)) {
    throw new Error('Specify an SSH host alias or user@hostname.');
  }
  const absolute = /^\/[a-zA-Z0-9._+/-]+$/;
  if (!absolute.test(config) || (executable !== 'freeuse' && !absolute.test(executable))) {
    throw new Error('Remote paths must be absolute and contain no spaces or shell syntax.');
  }
  return ['-T', '-o', 'BatchMode=yes', '-o', 'StrictHostKeyChecking=yes', '-o', 'ClearAllForwardings=yes',
    '-o', 'ForwardAgent=no', '-o', 'ForwardX11=no',
    // Ends a dead link after 60 to 75 s. Less patience also ends links that TCP would still recover about 55 s in.
    '-o', 'ServerAliveInterval=15', '-o', 'ServerAliveCountMax=4', '--', target, executable, 'mcp', '--config', config];
}

export function connect(target, config, executable) {
  const child = spawn('ssh', sshArgs(target, config, executable), { stdio: 'inherit' });
  const forward = signal => child.kill(signal);
  const signals = ['SIGINT', 'SIGTERM', 'SIGHUP'];
  for (const signal of signals) process.on(signal, forward);
  child.on('error', () => { console.error('freeuse: could not start ssh'); });
  child.on('close', code => {
    for (const signal of signals) process.off(signal, forward);
    process.exitCode = code === 0 ? 0 : 1;
  });
}
