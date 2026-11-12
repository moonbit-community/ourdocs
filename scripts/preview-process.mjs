import { spawn } from 'node:child_process';

// Own a separate process group so terminal signals are forwarded exactly once
// and a stuck build/server cannot leave descendants behind when preview stops.
export function previewProcesses({ cwd, env, graceMs = 5000, onEscalate = () => {} }) {
  const grouped = process.platform !== 'win32';
  let child;
  let stopping = false;
  let timer;
  function signal(current, name) {
    if (!current?.pid) return;
    try {
      if (grouped) process.kill(-current.pid, name);
      else current.kill(name);
    } catch (error) { if (error.code !== 'ESRCH') throw error; }
  }
  return {
    get stopping() { return stopping; },
    stop(name) {
      if (stopping) {
        signal(child, 'SIGKILL');
        return;
      }
      stopping = true;
      if (!child) return;
      signal(child, name);
      const current = child;
      timer = setTimeout(() => {
        onEscalate();
        signal(current, 'SIGKILL');
      }, graceMs);
      timer.unref();
    },
    async run(command, args) {
      if (stopping) throw new Error('Preview startup interrupted.');
      const current = spawn(command, args, { cwd, env, stdio: 'inherit', detached: grouped });
      child = current;
      try {
        await new Promise((resolve, reject) => {
          current.once('error', reject);
          current.once('exit', (code, name) => code === 0 ? resolve() : reject(new Error(`${command} exited with ${name || code}.`)));
        });
        if (stopping) throw new Error('Preview startup interrupted.');
      } finally {
        clearTimeout(timer);
        // The direct child can exit before its own children finish stopping.
        if (stopping) signal(current, 'SIGKILL');
        child = undefined;
      }
    },
  };
}
