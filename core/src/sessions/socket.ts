// The core's socket for cc-hook (CC-52): a Unix socket in a folder of this Mac user's own, at
// mode 0700, under the core's TMPDIR. The folder is what keeps other users out: anything
// that can reach the socket can tell the core about a session, so the core refuses a folder
// that is a link, is not a folder, belongs to someone else or lets anyone else in. It never
// changes a folder it did not make. The socket is the one thing the core writes to disk; it
// removes it when it stops, and when its process exits.
//
// Each connection carries one line, cc-hook's message, which the core reads back with
// readHookMessage and drops unless it is exactly one: one of Claude Code's hooks, or since
// CC-65 a Codex turn's end. The listener reads at most
// MAX_HOOK_MESSAGE_BYTES of a connection and holds none for longer than CONNECTION_MS.

import { lstatSync, mkdirSync, unlinkSync } from "node:fs";
import { createConnection, createServer, type Server, type Socket } from "node:net";
import { join } from "node:path";
import { type HookLine, MAX_HOOK_MESSAGE_BYTES, readHookMessage } from "../hook/message.ts";

/** The folder's name under TMPDIR, and the socket's in it. */
export const SOCKET_FOLDER = "cc-for-mac";
export const SOCKET_NAME = "hook.sock";
/** How long a connection may stay open before its line is in. */
export const CONNECTION_MS = 2000;
/** The most connections the listener holds at once; past it, it closes new ones. */
export const MAX_CONNECTIONS = 32;

/** Why a folder is not one of this user's own at 0700, or null when it is. */
export function privateFolderProblem(path: string): string | null {
  let stat: ReturnType<typeof lstatSync>;
  try {
    stat = lstatSync(path);
  } catch (error) {
    return `it cannot be read (${(error as NodeJS.ErrnoException).code ?? "error"})`;
  }
  if (stat.isSymbolicLink()) return "it is a link";
  if (!stat.isDirectory()) return "it is not a folder";
  const uid = process.getuid?.();
  if (uid !== undefined && stat.uid !== uid) return `it belongs to user ${stat.uid}, not to this user (${uid})`;
  const mode = stat.mode & 0o777;
  if (mode !== 0o700) return `its mode is ${mode.toString(8).padStart(4, "0")}, not 0700`;
  return null;
}

/**
 * The folder for the socket under `tmp`: made at 0700 when it is not there, then checked as
 * any other. Throws, saying why, when it is not this user's own at 0700.
 */
export function socketFolder(tmp: string): string {
  const folder = join(tmp, SOCKET_FOLDER);
  try {
    mkdirSync(folder, { mode: 0o700 });
  } catch (error) {
    if ((error as NodeJS.ErrnoException).code !== "EEXIST") {
      throw new Error(`The core cannot make the hooks' folder ${folder}: ${(error as Error).message}`);
    }
  }
  const problem = privateFolderProblem(folder);
  if (problem !== null) throw new Error(`The core refuses the hooks' folder ${folder}: ${problem}.`);
  return folder;
}

/** Whether something already answers on the socket: another core, which this one leaves alone. */
function answers(path: string): Promise<boolean> {
  return new Promise((resolve) => {
    const probe = createConnection({ path });
    const done = (answered: boolean) => {
      probe.destroy();
      resolve(answered);
    };
    probe.once("connect", () => done(true));
    probe.once("error", () => done(false));
    setTimeout(() => done(false), 1000).unref();
  });
}

export class HookListener {
  private server?: Server;
  private readonly connections = new Set<Socket>();
  private ownsSocket = false;
  readonly path: string;

  constructor(
    readonly folder: string,
    private readonly heard: (message: HookLine) => void,
  ) {
    this.path = join(folder, SOCKET_NAME);
  }

  /** Listens, or throws saying why it cannot. */
  async listen(): Promise<void> {
    let existing: ReturnType<typeof lstatSync> | undefined;
    try {
      existing = lstatSync(this.path);
    } catch {
      existing = undefined;
    }
    if (existing !== undefined) {
      if (!existing.isSocket()) throw new Error(`Something that is not a socket is at ${this.path}.`);
      if (await answers(this.path)) throw new Error(`Another core listens at ${this.path}.`);
      // A socket nobody answers on: left by a core that did not get to remove it.
      unlinkSync(this.path);
    }
    const server = createServer((socket) => this.accept(socket));
    server.maxConnections = MAX_CONNECTIONS;
    await new Promise<void>((resolve, reject) => {
      server.once("error", reject);
      server.listen(this.path, () => {
        server.off("error", reject);
        resolve();
      });
    });
    server.on("error", () => {});
    this.server = server;
    this.ownsSocket = true;
  }

  private accept(socket: Socket): void {
    this.connections.add(socket);
    let received = Buffer.alloc(0);
    let done = false;
    const finish = () => {
      if (done) return;
      done = true;
      clearTimeout(timer);
      socket.destroy();
      this.connections.delete(socket);
      const text = received.toString("utf8");
      const end = text.indexOf("\n");
      if (end < 0) return;
      const message = readHookMessage(text.slice(0, end));
      if (message !== null) this.heard(message);
    };
    const timer = setTimeout(finish, CONNECTION_MS);
    socket.on("data", (chunk: Buffer) => {
      received = Buffer.concat([received, chunk]);
      if (received.includes(0x0a)) finish();
      else if (received.length >= MAX_HOOK_MESSAGE_BYTES) {
        received = Buffer.alloc(0);
        finish();
      }
    });
    socket.on("end", finish);
    socket.on("error", finish);
    socket.on("close", finish);
  }

  /** Stops listening and removes the socket. Synchronous, so that it can run as the process exits. */
  close(): void {
    for (const socket of this.connections) socket.destroy();
    this.connections.clear();
    this.server?.close();
    this.server = undefined;
    if (this.ownsSocket) {
      this.ownsSocket = false;
      try {
        unlinkSync(this.path);
      } catch {
        // Gone already.
      }
    }
  }
}
