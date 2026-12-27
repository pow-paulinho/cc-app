// Whether a process is still the one it was (CC-8): a process id with the time it started,
// read with ps, so that an id the system reused after a reboot does not pass for the old
// process. ps reads nothing of hc's, which matters after a logout: the first hc call of a
// new login repairs the core, and the proof looks before that.
import { readFileSync } from "node:fs";

export type Identity = { pid: number; started: string } | null;

/** The process's id and start time, or null when it is gone or has exited and waits to be reaped. */
export function identity(pid: number | null | undefined): Identity {
  if (!pid) return null;
  const out = Bun.spawnSync(["/bin/ps", "-o", "stat=", "-o", "lstart=", "-p", String(pid)], {
    env: { PATH: "/usr/bin:/bin", LC_ALL: "C" },
    stdout: "pipe",
    stderr: "ignore",
  });
  const line = out.stdout.toString().trim();
  const [stat, ...rest] = line.split(/\s+/);
  if (out.exitCode !== 0 || !line || stat.startsWith("Z")) return null;
  return { pid, started: rest.join(" ") };
}

/** Whether the process that had this identity is still running. */
export function alive(before: Identity): boolean | null {
  if (!before) return null;
  const now = identity(before.pid);
  return now !== null && now.started === before.started;
}

/** When the system booted, as the system says it. */
export function bootTime(): string {
  if (process.platform === "darwin") {
    const out = Bun.spawnSync(["/usr/sbin/sysctl", "-n", "kern.boottime"], { stdout: "pipe", env: { PATH: "/usr/bin:/bin" } });
    return out.stdout.toString().trim().match(/sec = (\d+)/)?.[1] ?? out.stdout.toString().trim();
  }
  return readFileSync("/proc/stat", "utf8").match(/^btime (\d+)$/m)?.[1] ?? "unknown";
}

/** The operating system's own version. */
export function systemVersion(): string {
  const argv = process.platform === "darwin" ? ["/usr/bin/sw_vers", "-productVersion"] : ["/bin/uname", "-sr"];
  return Bun.spawnSync(argv, { stdout: "pipe", env: { PATH: "/usr/bin:/bin" } }).stdout.toString().trim();
}
