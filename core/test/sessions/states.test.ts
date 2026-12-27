// A session's state from its hooks and from `claude agents --json` (CC-52): each of CC-9's
// recorded payloads gives its state, a Notification is a hint, and the list's statuses map
// onto the same states.
import { describe, expect, test } from "bun:test";
import { hookMessage } from "../../src/hook/message.ts";
import { readAgents, stateOfAgent } from "../../src/sessions/agents.ts";
import { stateOfHook } from "../../src/sessions/states.ts";
import { EXPECTED, recordedPayloads } from "./payloads.ts";

describe("each of CC-9's recorded payloads gives its state", () => {
  const payloads = recordedPayloads("0f6c7a52-2b2b-4c52-9a52-00000000cc52", "/Users/someone/cc-app");

  test("all fifteen are there", () => {
    expect(payloads.map(([label]) => label).sort()).toEqual(Object.keys(EXPECTED).sort());
  });

  for (const [label, input] of payloads) {
    test(label, () => {
      const message = hookMessage(input, 4242);
      expect(message).not.toBeNull();
      expect(stateOfHook(message!)).toEqual(EXPECTED[label] as never);
    });
  }

  test("another tool's PreToolUse means the session works, and an unknown notification says nothing", () => {
    const base = { session_id: "s", cwd: "/x" };
    expect(stateOfHook(hookMessage({ ...base, hook_event_name: "PreToolUse", tool_name: "Bash" }, 4242)!)).toEqual({ state: { state: "working" } });
    expect(stateOfHook(hookMessage({ ...base, hook_event_name: "Notification", notification_type: "auth_success" }, 4242)!)).toBeNull();
  });
});

describe("claude agents --json's statuses become the same states", () => {
  test("the process's status while it is alive, else a background session's state, else ended", () => {
    expect(stateOfAgent({ status: "busy" })).toEqual({ state: "working" });
    expect(stateOfAgent({ status: "idle" })).toEqual({ state: "turn_ended" });
    expect(stateOfAgent({ status: "waiting", waitingFor: "permission prompt" })).toEqual({ state: "waiting", waitingFor: "permission" });
    expect(stateOfAgent({ status: "waiting", waitingFor: "sandbox request" })).toEqual({ state: "waiting", waitingFor: "permission" });
    expect(stateOfAgent({ status: "waiting", waitingFor: "worker request" })).toEqual({ state: "waiting", waitingFor: "permission" });
    expect(stateOfAgent({ status: "waiting", waitingFor: "input needed" })).toEqual({ state: "waiting", waitingFor: "question" });
    expect(stateOfAgent({ status: "waiting", waitingFor: "dialog open" })).toEqual({ state: "waiting", waitingFor: "form" });
    expect(stateOfAgent({ status: "waiting", waitingFor: "something new" })).toEqual({ state: "waiting" });
    expect(stateOfAgent({ state: "working" })).toEqual({ state: "working" });
    expect(stateOfAgent({ state: "blocked" })).toEqual({ state: "waiting" });
    expect(stateOfAgent({ state: "done" })).toEqual({ state: "turn_ended" });
    expect(stateOfAgent({ state: "failed" })).toEqual({ state: "ended" });
    expect(stateOfAgent({ state: "stopped" })).toEqual({ state: "ended" });
    expect(stateOfAgent({})).toEqual({ state: "ended" });
    // The status wins over the state while the process is alive.
    expect(stateOfAgent({ status: "busy", state: "done" })).toEqual({ state: "working" });
  });

  test("the list keeps what it can read, and only the fields the core uses", () => {
    const agents = readAgents(
      JSON.stringify([
        { cwd: "/a", kind: "interactive", startedAt: 1, pid: 300, status: "busy", sessionId: "aaa-1", name: "  tidy  " },
        { cwd: "relative", kind: "interactive", startedAt: 1 },
        { cwd: "/b", kind: "background", startedAt: 2, id: "bg1", state: "blocked", extra: { deep: true } },
        "not an entry",
      ]),
    );
    expect(agents).toEqual([
      { cwd: "/a", kind: "interactive", sessionId: "aaa-1", pid: 300, name: "tidy", state: "working" },
      { cwd: "/b", kind: "background", id: "bg1", state: "waiting" },
    ]);
    expect(() => readAgents('{"not":"a list"}')).toThrow();
  });
});
