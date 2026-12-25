// The system's monotonic clocks, read through libc (CC-8). The terminal proof's harness
// writes CLOCK_UPTIME_RAW in nanoseconds when it draws its first frame. That clock stops
// while the Mac sleeps and CLOCK_MONOTONIC does not, so the two differ by every sleep
// since boot, and neither is the time `date` gives. The proof reads each clock before it
// starts the harness and takes the one under which the harness's time falls a plausible
// interval later: CLOCK_UPTIME_RAW first, the others only if a harness ever writes
// another. Bun's process.hrtime counts from the process's own start, so it cannot be
// compared across processes.
import { dlopen, FFIType, ptr } from "bun:ffi";

const darwin = process.platform === "darwin";

/** Clock ids, as <time.h> numbers them on each system. */
export const CLOCK_IDS: Record<string, number> = darwin
  ? { uptime_raw: 8, monotonic: 6, monotonic_raw: 4 }
  : { monotonic: 1, monotonic_raw: 4, boottime: 7 };

/** The clock the terminal proof's harness writes on macOS, and the stand-in on each system. */
export const DEFAULT_CLOCK = darwin ? "uptime_raw" : "monotonic";

type Reader = (id: number) => bigint;

function libcReader(): Reader {
  if (darwin) {
    const lib = dlopen("/usr/lib/libSystem.B.dylib", {
      clock_gettime_nsec_np: { args: [FFIType.i32], returns: FFIType.u64 },
    });
    return (id) => BigInt(lib.symbols.clock_gettime_nsec_np(id));
  }
  const lib = dlopen("libc.so.6", {
    clock_gettime: { args: [FFIType.i32, FFIType.ptr], returns: FFIType.i32 },
  });
  const spec = new BigInt64Array(2);
  return (id) => {
    if (lib.symbols.clock_gettime(id, ptr(spec)) !== 0) throw new Error(`clock_gettime(${id}) failed`);
    return spec[0] * 1_000_000_000n + spec[1];
  };
}

let reader: Reader | null = null;

/** Every clock this system has, read back to back, in nanoseconds. */
export function readClocks(): Record<string, bigint> {
  reader ??= libcReader();
  const now: Record<string, bigint> = {};
  for (const [name, id] of Object.entries(CLOCK_IDS)) now[name] = reader(id);
  return now;
}

/** The default clock, for a time this process writes for another to read. */
export function now(): bigint {
  return readClocks()[DEFAULT_CLOCK];
}

export type Matched = { clock: string; ns: bigint };

/**
 * The clock under which `ready` falls after `start`, and less than `limitNs` after it.
 * The default clock wins a tie: clocks that have not drifted apart give the same answer.
 * Null when none does, as when the harness keeps a clock of its own.
 */
export function matchClock(start: Record<string, bigint>, ready: bigint, limitNs = 120_000_000_000n): Matched | null {
  const names = [DEFAULT_CLOCK, ...Object.keys(start).filter((name) => name !== DEFAULT_CLOCK)];
  for (const name of names) {
    const at = start[name];
    if (at === undefined) continue;
    const ns = ready - at;
    if (ns >= 0n && ns < limitNs) return { clock: name, ns };
  }
  return null;
}
