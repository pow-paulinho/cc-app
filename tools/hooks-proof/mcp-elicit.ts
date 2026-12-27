// A throwaway MCP server for the proof's elicitation run (CC-9). Claude Code starts it
// from the --mcp-config file run.sh writes, and talks to it in JSON-RPC, one message a
// line, over stdin and stdout (MCP's stdio transport).
//
// It offers one tool, ask_colour. When Claude calls it, the server asks the person, with
// an elicitation/create request in form mode, which of two colours they prefer: that
// request is what makes Claude Code show its form and run the Elicitation hook. The tool
// answers Claude with only what the person did (accepted, declined or cancelled), not
// what they chose, and the server keeps nothing.
//
// The protocol it follows is MCP's (https://modelcontextprotocol.io): initialize, then
// tools/list and tools/call, with the elicitation capability the client declares at
// initialize (Claude Code's MCP documentation, "Elicitation modes Claude Code declares").

const TOOL = "ask_colour";
const ELICIT_ID = "cc-hooks-proof-elicit";

type Message = Record<string, unknown>;

let clientElicits = false;
let pendingCall: unknown = null;

function write(message: Message): void {
  process.stdout.write(`${JSON.stringify({ jsonrpc: "2.0", ...message })}\n`);
}

function answer(id: unknown, result: unknown): void {
  write({ id, result });
}

function refuse(id: unknown, code: number, message: string): void {
  write({ id, error: { code, message } });
}

function onRequest(message: Message): void {
  const { id, method } = message;
  const params = (message.params ?? {}) as Message;
  switch (method) {
    case "initialize": {
      const capabilities = (params.capabilities ?? {}) as Message;
      clientElicits = typeof capabilities.elicitation === "object" && capabilities.elicitation !== null;
      answer(id, {
        protocolVersion: typeof params.protocolVersion === "string" ? params.protocolVersion : "2025-06-18",
        capabilities: { tools: {} },
        serverInfo: { name: "cc-hooks-proof", version: "0.0.1" },
      });
      return;
    }
    case "ping":
      answer(id, {});
      return;
    case "tools/list":
      answer(id, {
        tools: [
          {
            name: TOOL,
            description:
              "Asks the person, in a form, which of two colours they prefer, and says whether they answered. For the hooks proof.",
            inputSchema: { type: "object", properties: {} },
          },
        ],
      });
      return;
    case "tools/call": {
      if (params.name !== TOOL) {
        refuse(id, -32602, `no tool named ${String(params.name)}`);
        return;
      }
      if (!clientElicits) {
        answer(id, {
          content: [{ type: "text", text: "This client takes no elicitation requests." }],
          isError: true,
        });
        return;
      }
      if (pendingCall !== null) {
        answer(id, { content: [{ type: "text", text: "A form is already open." }], isError: true });
        return;
      }
      pendingCall = id;
      write({
        id: ELICIT_ID,
        method: "elicitation/create",
        params: {
          message: "Which colour do you prefer? (A question for the hooks proof; any answer will do.)",
          requestedSchema: {
            type: "object",
            properties: { colour: { type: "string", title: "Colour", enum: ["red", "blue"] } },
            required: ["colour"],
          },
        },
      });
      return;
    }
    default:
      if (id !== undefined) refuse(id, -32601, `no method ${String(method)}`);
  }
}

function onResponse(message: Message): void {
  if (message.id !== ELICIT_ID || pendingCall === null) return;
  const result = (message.result ?? {}) as Message;
  const action = typeof result.action === "string" ? result.action : "no answer";
  const call = pendingCall;
  pendingCall = null;
  const said = { accept: "accepted", decline: "declined", cancel: "cancelled" }[action] ?? "gave no answer";
  answer(call, { content: [{ type: "text", text: `The person ${said} the form.` }] });
}

function onLine(line: string): void {
  if (line.trim() === "") return;
  let message: Message;
  try {
    message = JSON.parse(line) as Message;
  } catch {
    return;
  }
  if (typeof message.method === "string") onRequest(message);
  else onResponse(message);
}

const decoder = new TextDecoder();
let partial = "";
process.stdin.on("data", (chunk: Uint8Array) => {
  const lines = (partial + decoder.decode(chunk, { stream: true })).split("\n");
  partial = lines.pop() ?? "";
  for (const line of lines) onLine(line);
});
process.stdin.on("end", () => process.exit(0));
