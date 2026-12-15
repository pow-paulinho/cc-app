// The boards this core reads, with their keys, held in memory only.
//
// The app hands them over in boards.set, at start and after every restart of the
// core, and nothing else gives the core a key: it reads no file, no environment
// variable and no keychain. What the core learns of each board (its status, when
// it was last read) is kept beside the key, and the key never leaves this module
// except in the Authorization header of a GET to that board.

import type { Runtime } from "../runtime/index.ts";
import type { BoardStateMessage, BoardStatus } from "../protocol/messages.ts";
import { cut } from "../protocol/schema.ts";
import { type BoardClient, type BoardCredential, type GetResult, isBase, isBoardName, origin } from "./client.ts";

type Entry = {
  credential: BoardCredential;
  status: BoardStatus;
  message?: string;
  until?: number;
  checkedAt?: number;
  lastOkAt?: number;
};

export const boardIdOf = (credential: { tenant: string; repo: string }) => `${credential.tenant}/${credential.repo}`;

/** Why a set of boards cannot be held, or null when it can. */
export function invalidBoards(boards: BoardCredential[]): string | null {
  const seen = new Set<string>();
  for (const [index, board] of boards.entries()) {
    if (!isBoardName(board.tenant, board.repo)) return `$.params.boards[${index}] is not a board this core can read`;
    if (!isBase(board.base)) return `$.params.boards[${index}].base must be https, or http on this machine`;
    const id = boardIdOf(board);
    if (seen.has(id)) return `$.params.boards[${index}] names ${id} twice`;
    seen.add(id);
  }
  return null;
}

/** What a service's /health said that its boards take on before they are read. */
export type ServiceStatus = "too_old" | "outside_perimeter" | "unreachable";

export class Registry {
  private entries = new Map<string, Entry>();
  /**
   * Services, by origin, whose /health said something every board there shares: a
   * sign-in in front of it, or a protocol newer than this core's. Boards added later
   * at that origin start with it. "unreachable" is not kept: it may pass.
   */
  private services = new Map<string, { status: ServiceStatus; message: string }>();

  constructor(
    private readonly client: BoardClient,
    private readonly runtime: Runtime,
  ) {}

  /**
   * Holds exactly these boards from now on. A board whose base and key are unchanged
   * keeps what the core learned of it; any other starts unchecked, and the client
   * forgets it, so a board that stopped accepting an old key is read with the new one.
   */
  set(boards: BoardCredential[]): void {
    const next = new Map<string, Entry>();
    for (const credential of boards) {
      const id = boardIdOf(credential);
      const held = this.entries.get(id);
      const same =
        held !== undefined &&
        held.credential.key === credential.key &&
        origin(held.credential.base) === origin(credential.base);
      if (held && same) {
        next.set(id, held);
      } else {
        const base = origin(credential.base);
        this.client.forget(id, { ...credential, base });
        const service = this.services.get(base);
        next.set(id, {
          credential: { ...credential, base },
          status: service?.status ?? "unchecked",
          message: service?.message,
        });
      }
    }
    for (const id of this.entries.keys()) {
      if (!next.has(id)) this.client.forget(id);
    }
    this.entries = next;
  }

  /** The boards held, by id, in order. */
  ids(): string[] {
    return [...this.entries.keys()].sort();
  }

  /** The origins of the boards held, each once. */
  origins(): string[] {
    return [...new Set([...this.entries.values()].map((entry) => entry.credential.base))].sort();
  }

  /**
   * Records what a service's /health said. When it is not ok, every board at that
   * origin that has not been read yet takes the service's status and message; a board
   * that has been read keeps what its own read said.
   */
  serviceAnswered(base: string, status: ServiceStatus, message: string): void {
    if (status === "unreachable") {
      this.services.delete(base);
    } else {
      this.services.set(base, { status, message });
    }
    for (const entry of this.entries.values()) {
      if (entry.credential.base === base && entry.checkedAt === undefined) {
        entry.status = status;
        entry.message = message;
      }
    }
  }

  credential(id: string): BoardCredential | undefined {
    return this.entries.get(id)?.credential;
  }

  /**
   * Updates a board's status from a read of it made with `credential`, and answers the
   * board's state after it; undefined when the board is no longer held. A read made
   * with a key that boards.set has replaced since changes nothing held: its state is
   * answered from a copy, so the new key's status is never one the old key earned. A
   * refusal of this core's own budget changes nothing either.
   */
  record(id: string, result: GetResult, credential: BoardCredential): BoardStateMessage | undefined {
    const held = this.entries.get(id);
    if (!held) return undefined;
    const entry = held.credential === credential ? held : { ...held, credential };
    if (result.kind !== "over_budget") this.apply(entry, result);
    return this.stateOf(id, entry);
  }

  private apply(entry: Entry, result: Exclude<GetResult, { kind: "over_budget" }>): void {
    const now = this.runtime.now();
    entry.checkedAt = now;
    entry.until = undefined;
    entry.message = undefined;
    switch (result.kind) {
      case "ok":
      case "not_found":
        entry.status = "ok";
        entry.lastOkAt = now;
        return;
      case "paused":
        entry.status = "paused";
        entry.until = result.until;
        entry.message = result.message;
        return;
      default:
        entry.status = result.kind;
        entry.message = result.message;
    }
  }

  state(id: string): BoardStateMessage | undefined {
    const entry = this.entries.get(id);
    return entry ? this.stateOf(id, entry) : undefined;
  }

  private stateOf(id: string, entry: Entry): BoardStateMessage {
    const iso = (ms: number | undefined) => (ms === undefined ? undefined : new Date(ms).toISOString());
    const state: BoardStateMessage = { board: id, base: entry.credential.base, status: entry.status };
    if (entry.message !== undefined) state.message = cut(entry.message, 500);
    if (entry.until !== undefined) state.until = iso(entry.until);
    if (entry.checkedAt !== undefined) state.checked_at = iso(entry.checkedAt);
    if (entry.lastOkAt !== undefined) state.last_ok_at = iso(entry.lastOkAt);
    return state;
  }

  states(): BoardStateMessage[] {
    return [...this.entries.keys()].sort().flatMap((id) => this.state(id) ?? []);
  }
}
