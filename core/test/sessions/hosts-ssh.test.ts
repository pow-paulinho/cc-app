// A host's sessions through a real ssh (CC-64): a scratch sshd on 127.0.0.1 with a host key and
// authorized_keys of its own, a scratch ssh-agent holding the key it takes, and the core, the
// compiled one when CC_CORE_BIN names it, asked hosts.view on a pipe.
//
// ssh finds the person's files where the password database says their home is, not in HOME,
// so the core runs in a private mount namespace (unshare -m) in which a scratch home is bound
// over that folder: ssh reads its config and known_hosts there, and the real ~/.ssh is out of
// its sight. No seam of the core's is used. In the same namespace a stand-in is bound over
// /usr/bin/ssh, which notes the arguments and the environment the core gave it, then runs the
// real ssh. sshd runs in a namespace of its own, with a scratch home over the same folder and
// a /run of its own, where it keeps its privilege separation folder. It logs at DEBUG1, which
// names each request a session makes: the tests read there that the core's ssh asks for no
// agent, as ssh alone would for a host whose config says ForwardAgent yes.
//
// The namespaces need root; without it, or without sshd, the tests are skipped, and say so.
import { afterAll, describe, expect, test } from "bun:test";
import { chmodSync, copyFileSync, existsSync, mkdirSync, mkdtempSync, readdirSync, readFileSync, rmSync, statSync, writeFileSync } from "node:fs";
import { createConnection } from "node:net";
import { userInfo } from "node:os";
import { join } from "node:path";
import { MESSAGE_TYPES } from "../../src/protocol/messages.ts";
import { problems } from "../../src/protocol/schema.ts";
import { sshArgv } from "../../src/sessions/hosts.ts";
import { type Agents, makeHostCheckouts, startAgents, treeHash } from "./host-fixtures.ts";

const CORE_DIR = join(import.meta.dir, "..", "..");
const COMPILED = process.env.CC_CORE_BIN;
const PASSWD_HOME = userInfo().homedir;
const cleanups: Array<() => void> = [];

afterAll(() => {
  for (const cleanup of cleanups.reverse()) {
    try {
      cleanup();
    } catch {}
  }
});

function sh(argv: string[], env: Record<string, string> = { PATH: "/usr/bin:/bin" }) {
  const ran = Bun.spawnSync(argv, { env, stdout: "pipe", stderr: "pipe", timeout: 20_000 });
  if (ran.exitCode !== 0) throw new Error(`${argv.join(" ")}: ${ran.stderr.toString()}`);
  return ran.stdout.toString();
}

/** A port nothing listens on, as the system handed it out a moment ago. */
function freePort(): number {
  const server = Bun.listen({ hostname: "127.0.0.1", port: 0, socket: { data() {} } });
  const port = server.port;
  server.stop(true);
  return port;
}

function listening(port: number): Promise<boolean> {
  return new Promise((resolve) => {
    const socket = createConnection({ host: "127.0.0.1", port });
    socket.on("connect", () => {
      socket.destroy();
      resolve(true);
    });
    socket.on("error", () => resolve(false));
  });
}

type Scratch = {
  folder: string;
  remoteHome: string;
  clientHome: string;
  code: string;
  agentSocket: string;
  otherAgentSocket: string;
  runs: string;
  recorder: string;
  ports: { sshd: number; closed: number; silent: number; slow: number };
  agents: Agents;
  checkouts: ReturnType<typeof makeHostCheckouts>;
  /** What sshd has logged so far. */
  sshdLog: () => string;
};

/** Everything the tests need, or why it cannot be had here. */
async function scratch(): Promise<Scratch | string> {
  if (process.getuid?.() !== 0) return "not root, so no private mount namespaces";
  for (const program of ["/usr/sbin/sshd", "/usr/bin/ssh", "/usr/bin/ssh-keygen", "/usr/bin/ssh-agent", "/usr/bin/ssh-add", "/usr/bin/unshare"]) {
    if (!existsSync(program)) return `no ${program}`;
  }
  if (!statSync(PASSWD_HOME, { throwIfNoEntry: false })?.isDirectory()) return `no home folder at ${PASSWD_HOME}`;
  // Short, for the agents' sockets.
  const folder = mkdtempSync("/tmp/cch-");
  chmodSync(folder, 0o700);
  cleanups.push(() => rmSync(folder, { recursive: true, force: true }));
  const keys = join(folder, "key-pairs");
  mkdirSync(keys);
  for (const [name, comment] of [
    ["host", "scratch host"],
    ["other-host", "another host"],
    ["user", "scratch user"],
    ["other-user", "another user"],
  ]) {
    sh(["/usr/bin/ssh-keygen", "-q", "-t", "ed25519", "-N", "", "-C", comment!, "-f", join(keys, name!)]);
  }
  const ports = { sshd: freePort(), closed: freePort(), silent: 0, slow: 0 };
  // One that takes a connection and never says a word; one that greets as sshd does, then says no more.
  const silent = Bun.listen({ hostname: "127.0.0.1", port: 0, socket: { data() {} } });
  const slow = Bun.listen({
    hostname: "127.0.0.1",
    port: 0,
    socket: {
      open(socket) {
        socket.write("SSH-2.0-OpenSSH_9.6\r\n");
      },
      data() {},
    },
  });
  cleanups.push(() => silent.stop(true), () => slow.stop(true));
  ports.silent = silent.port;
  ports.slow = slow.port;

  // The host: sshd, with a home of its own where the password database names this user's.
  const remoteHome = join(folder, "remote-home");
  mkdirSync(remoteHome, { mode: 0o700 });
  writeFileSync(join(folder, "authorized_keys"), readFileSync(join(keys, "user.pub")));
  const config = join(folder, "sshd_config");
  writeFileSync(
    config,
    [
      `Port ${ports.sshd}`,
      "ListenAddress 127.0.0.1",
      `HostKey ${join(keys, "host")}`,
      `AuthorizedKeysFile ${join(folder, "authorized_keys")}`,
      "PubkeyAuthentication yes",
      "PasswordAuthentication no",
      "KbdInteractiveAuthentication no",
      "PermitRootLogin prohibit-password",
      "UsePAM no",
      "StrictModes no",
      "PermitUserRC no",
      "PrintMotd no",
      "PrintLastLog no",
      "PidFile none",
      // Each request a session makes, by its name: exec, auth-agent-req@openssh.com, x11-req.
      "LogLevel DEBUG1",
      "",
    ].join("\n"),
  );
  const sshd = Bun.spawn(
    [
      "/usr/bin/unshare",
      "-m",
      "--propagation",
      "private",
      "/bin/sh",
      "-c",
      'mount -t tmpfs tmpfs /run && mkdir -m 0755 /run/sshd && mount --bind "$1" "$2" && exec /usr/sbin/sshd -D -e -f "$3"',
      "sh",
      remoteHome,
      PASSWD_HOME,
      config,
    ],
    { env: { PATH: "/usr/bin:/bin:/usr/sbin:/sbin" }, stdin: "ignore", stdout: "ignore", stderr: "pipe" },
  );
  cleanups.push(() => sshd.kill(9));
  // Read as it comes: at DEBUG1, a pipe left unread would fill and hold sshd.
  let sshdLog = "";
  void (async () => {
    const decoder = new TextDecoder();
    for await (const chunk of sshd.stderr as ReadableStream<Uint8Array>) sshdLog += decoder.decode(chunk, { stream: true });
  })();
  // 15 s for each wait: a machine busy with builds stretches a start (CC-58).
  const deadline = performance.now() + 15_000;
  while (!(await listening(ports.sshd))) {
    if (sshd.exitCode !== null || performance.now() > deadline) {
      sshd.kill(9);
      return `sshd did not start: ${sshdLog.trim() || "it never listened"}`;
    }
    await Bun.sleep(50);
  }

  // Two agents: one holds the key the host takes, the other one it refuses.
  const agent = (socket: string, key: string) => {
    const child = Bun.spawn(["/usr/bin/ssh-agent", "-D", "-a", socket], { env: { PATH: "/usr/bin:/bin" }, stdin: "ignore", stdout: "ignore", stderr: "ignore" });
    cleanups.push(() => child.kill(9));
    return async () => {
      const deadline = performance.now() + 15_000;
      while (!existsSync(socket) && performance.now() < deadline) await Bun.sleep(20);
      sh(["/usr/bin/ssh-add", "-q", key], { PATH: "/usr/bin:/bin", SSH_AUTH_SOCK: socket });
    };
  };
  const agentSocket = join(folder, "agent.sock");
  const otherAgentSocket = join(folder, "other-agent.sock");
  await agent(agentSocket, join(keys, "user"))();
  await agent(otherAgentSocket, join(keys, "other-user"))();

  // This Mac's side: the person's ssh config and known_hosts, in a scratch home.
  const clientHome = join(folder, "client-home");
  mkdirSync(join(clientHome, ".ssh"), { recursive: true, mode: 0o700 });
  chmodSync(clientHome, 0o700);
  const hostKey = readFileSync(join(keys, "host.pub"), "utf8").split(" ").slice(0, 2).join(" ");
  const otherHostKey = readFileSync(join(keys, "other-host.pub"), "utf8").split(" ").slice(0, 2).join(" ");
  writeFileSync(join(clientHome, ".ssh", "known_hosts"), `[127.0.0.1]:${ports.sshd} ${hostKey}\n`, { mode: 0o600 });
  writeFileSync(join(clientHome, ".ssh", "known_hosts_changed"), `[127.0.0.1]:${ports.sshd} ${otherHostKey}\n`, { mode: 0o600 });
  const alias = (name: string, port: number, more: string[] = []) => [`Host ${name}`, "  HostName 127.0.0.1", `  Port ${port}`, "  User root", ...more.map((line) => `  ${line}`)];
  writeFileSync(
    join(clientHome, ".ssh", "config"),
    [
      ...alias("scratch", ports.sshd),
      ...alias("scratch-unknown", ports.sshd, ["UserKnownHostsFile ~/.ssh/known_hosts_never_kept"]),
      ...alias("scratch-changed", ports.sshd, ["UserKnownHostsFile ~/.ssh/known_hosts_changed"]),
      ...alias("scratch-closed", ports.closed),
      ...alias("scratch-silent", ports.silent),
      ...alias("scratch-slow", ports.slow),
      // What the core's options set aside: the agent's and X11's forwardings, and a command of
      // the config's own, which ssh would run in the place of the one command, or refuse both.
      ...alias("scratch-config", ports.sshd, ["ForwardAgent yes", "ForwardX11 yes", "RemoteCommand /bin/echo not the one command"]),
      "Host *",
      "  GlobalKnownHostsFile /dev/null",
      "",
    ].join("\n"),
    { mode: 0o600 },
  );

  // The stand-in for /usr/bin/ssh: it notes what it was given, from the kernel's own record of
  // its start, then runs the real ssh.
  const runs = join(folder, "runs");
  mkdirSync(runs);
  const realSsh = join(folder, "real-ssh");
  copyFileSync("/usr/bin/ssh", realSsh);
  chmodSync(realSsh, 0o755);
  const recorder = join(folder, "ssh-recorder");
  writeFileSync(
    recorder,
    [
      "#!/bin/sh",
      `tr '\\0' '\\n' < /proc/$$/cmdline > "${runs}/$$.argv"`,
      `tr '\\0' '\\n' < /proc/$$/environ > "${runs}/$$.env"`,
      `exec "${realSsh}" "$@"`,
      "",
    ].join("\n"),
    { mode: 0o755 },
  );

  // The host's sessions: scratch checkouts, and stand-ins for claude and codex in them.
  const code = join(folder, "code");
  const checkouts = makeHostCheckouts(code);
  const agents = await startAgents(folder, checkouts);
  cleanups.push(() => agents.stop());
  return {
    folder,
    remoteHome,
    clientHome,
    code,
    agentSocket,
    otherAgentSocket,
    runs,
    recorder,
    ports,
    agents,
    checkouts,
    sshdLog: () => sshdLog,
  };
}

const ready = await scratch();
if (typeof ready === "string") console.log(`The ssh tests of a host's sessions are skipped: ${ready}.`);

/** The core, in a private mount namespace with the scratch home over this user's and the stand-in over ssh. */
class NamespacedCore {
  private readonly process: ReturnType<typeof Bun.spawn>;
  private readonly answers = new Map<number | string, Record<string, unknown>>();
  private nextId = 1;
  readonly stderr: Promise<string>;

  constructor(s: Scratch, agentSocket: string | undefined) {
    const [program, ...args] = COMPILED ? [COMPILED] : [process.execPath, join(CORE_DIR, "src", "main.ts")];
    const tmp = mkdtempSync(join(s.folder, "tmp-"));
    // The program, bun or the compiled core, is bound to a place of the scratch folder's first:
    // it stays in sight wherever it is, in this user's home too.
    const inSight = join(tmp, "program");
    writeFileSync(inSight, "");
    const child = Bun.spawn(
      [
        "/usr/bin/unshare",
        "-m",
        "--propagation",
        "private",
        "/bin/sh",
        "-c",
        'b=$1 c=$2 h=$3 p=$4 r=$5; shift 5; mount --bind "$b" "$c" && mount --bind "$h" "$p" && mount --bind "$r" /usr/bin/ssh && exec "$c" "$@"',
        "sh",
        program!,
        inSight,
        s.clientHome,
        PASSWD_HOME,
        s.recorder,
        ...args,
      ],
      {
        cwd: s.folder,
        env: {
          PATH: "/usr/bin:/bin",
          HOME: PASSWD_HOME,
          TMPDIR: tmp,
          ...(agentSocket !== undefined ? { SSH_AUTH_SOCK: agentSocket } : {}),
          CC_HOSTS_CANARY: "the core's own",
          // bun, running the core from source, keeps no cache in the scratch home.
          BUN_RUNTIME_TRANSPILER_CACHE_PATH: "0",
          XDG_CACHE_HOME: tmp,
        },
        stdin: "pipe",
        stdout: "pipe",
        stderr: "pipe",
      },
    );
    this.process = child;
    this.stderr = new Response(child.stderr as ReadableStream).text();
    void (async () => {
      let buffered = "";
      const decoder = new TextDecoder();
      for await (const chunk of child.stdout as ReadableStream<Uint8Array>) {
        buffered += decoder.decode(chunk, { stream: true });
        const lines = buffered.split("\n");
        buffered = lines.pop() ?? "";
        for (const line of lines) {
          if (line.trim() === "") continue;
          const answer = JSON.parse(line) as Record<string, unknown>;
          this.answers.set(answer.id as number, answer);
        }
      }
    })();
  }

  async ask(params: Record<string, unknown>): Promise<Record<string, unknown>> {
    const id = this.nextId++;
    const stdin = this.process.stdin as import("bun").FileSink;
    stdin.write(`${JSON.stringify({ id, method: "hosts.view", params, timeout_ms: 30_000 })}\n`);
    await stdin.flush();
    // The core answers within 1.5 s of a request; 15 s leaves room for a busy machine (CC-58).
    const deadline = performance.now() + 15_000;
    while (!this.answers.has(id)) {
      if (performance.now() > deadline) throw new Error(`the core never answered: ${await Promise.race([this.stderr, Bun.sleep(100).then(() => "")])}`);
      await Bun.sleep(10);
    }
    return this.answers.get(id)!;
  }

  /**
   * Asks every 300 ms until no host is being read for the first time, and answers the last view.
   * Not the 15 s of other polls: the core reads one host at a time, and two of the hosts here
   * take 5 s and 15 s by design, ssh's ConnectTimeout and the core's own limit.
   */
  async settle(hosts: string[], limitMs = 45_000) {
    const deadline = performance.now() + limitMs;
    for (;;) {
      const answer = await this.ask({ hosts });
      const view = (answer.result as { view?: { hosts: Array<{ host: string; status: string }> } }).view;
      if (view && view.hosts.every((host) => host.status !== "reading")) return { answer, view: view as HostsViewForTests };
      if (performance.now() > deadline) throw new Error(`still reading: ${JSON.stringify(answer)}`);
      await Bun.sleep(300);
    }
  }

  async close() {
    const stdin = this.process.stdin as import("bun").FileSink;
    await stdin.end();
    await this.process.exited;
    return this.process.exitCode;
  }
}

type HostsViewForTests = {
  hosts: Array<{
    host: string;
    status: string;
    message?: string;
    checked_at?: string;
    read_at?: string;
    sessions?: { rows: Array<Record<string, unknown> & { cwd: string; pid: number }>; left_out: number };
  }>;
};

/** What the stand-in noted of each run of ssh, in the order of the runs. */
function sshRuns(s: Scratch): Array<{ argv: string[]; env: string[] }> {
  return readdirSync(s.runs)
    .filter((name) => name.endsWith(".argv"))
    .map((name) => ({ name, at: statSync(join(s.runs, name)).mtimeMs }))
    .sort((a, b) => a.at - b.at)
    .map(({ name }) => ({
      argv: readFileSync(join(s.runs, name), "utf8").replace(/\n$/, "").split("\n"),
      env: readFileSync(join(s.runs, name.replace(/\.argv$/, ".env")), "utf8").replace(/\n$/, "").split("\n").sort(),
    }));
}

const HOSTS = ["scratch", "scratch-unknown", "scratch-changed", "scratch-closed", "scratch-silent", "scratch-slow"];

describe.skipIf(typeof ready === "string")(COMPILED ? `a host's sessions through ssh, from the compiled core (${COMPILED})` : "a host's sessions through ssh, from the core run from source", () => {
  const s = ready as Scratch;
  const hashes = () => [treeHash(s.remoteHome), treeHash(s.clientHome), treeHash(s.code)];
  let before: string[] = [];

  test("reads the host's sessions, says each host's refusal in words, gives ssh exactly its arguments and environment, and writes nothing", async () => {
    before = hashes();
    const core = new NamespacedCore(s, s.agentSocket);
    const { answer, view } = await core.settle(HOSTS);
    expect(problems(MESSAGE_TYPES["hosts.view.result"]!, answer)).toEqual([]);
    const byHost = new Map(view.hosts.map((host) => [host.host, host]));
    expect(view.hosts.map((host) => host.host)).toEqual(HOSTS);

    // The host's sessions under the scratch folder: a task's, the Lead that started it,
    // another board's, and two with no board.
    const read = byHost.get("scratch")!;
    expect(read.status).toBe("read");
    expect(read.read_at).toBe(read.checked_at);
    const rows = read.sessions!.rows.filter((row) => row.cwd.startsWith(`${s.folder}/`)).sort((a, b) => a.pid - b.pid);
    const { agents, checkouts } = s;
    expect(rows.map(({ since: _since, ...row }) => row)).toEqual(
      [
        { pid: agents.lead, engine: "claude", cwd: checkouts.main, branch: "main", board: "pow/cc-app", started_by: "you" },
        {
          pid: agents.task,
          engine: "claude",
          cwd: join(checkouts.task, "core"),
          branch: checkouts.taskBranch,
          board: "pow/cc-app",
          task: "CC-52",
          started_by: "lead",
          lead: agents.lead,
        },
        { pid: agents.codex, engine: "codex", cwd: checkouts.website, branch: "task/WEB-12-the-pricing-page", board: "pow/website", task: "WEB-12", started_by: "you" },
        { pid: agents.plain, engine: "claude", cwd: checkouts.notRepo, started_by: "you" },
        { pid: agents.linked, engine: "claude", cwd: checkouts.linked, branch: "task/CC-8-a-linked-board", started_by: "you" },
      ].sort((a, b) => a.pid - b.pid),
    );

    // Each refusal in words, ssh's own when ssh said why.
    const said = (host: string) => {
      const state = byHost.get(host)!;
      expect(state.sessions).toBeUndefined();
      expect(state.read_at).toBeUndefined();
      expect(state.checked_at).toBeDefined();
      return [state.status, state.message];
    };
    expect(said("scratch-unknown")).toEqual([
      "host_key_unknown",
      `No ED25519 host key is known for [127.0.0.1]:${s.ports.sshd} and you have requested strict checking.`,
    ]);
    expect(said("scratch-changed")).toEqual([
      "host_key_changed",
      `Host key for [127.0.0.1]:${s.ports.sshd} has changed and you have requested strict checking.`,
    ]);
    expect(said("scratch-closed")).toEqual(["unreachable", `ssh: connect to host 127.0.0.1 port ${s.ports.closed}: Connection refused`]);
    expect(said("scratch-silent")).toEqual(["unreachable", "Connection timed out during banner exchange"]);
    expect(said("scratch-slow")).toEqual(["too_slow", "It did not answer within 15 s."]);

    // A name that is not a host's runs nothing.
    const runsBefore = sshRuns(s).length;
    expect(await core.ask({ hosts: ["scratch", "-oProxyCommand=touch /tmp/cc-64-owned"] })).toMatchObject({
      error: { code: "invalid_params", message: "$.params.hosts[1] is not in the expected form." },
    });
    expect(sshRuns(s).length).toBe(runsBefore);
    expect(existsSync("/tmp/cc-64-owned")).toBe(false);

    expect(await core.close()).toBe(0);
    const stderr = await core.stderr;
    expect(stderr).not.toContain("CC_HOSTS_CANARY");

    // Every run: exactly the arguments and environment the core builds, for a host it was asked.
    const runs = sshRuns(s);
    expect(runs.length).toBeGreaterThanOrEqual(HOSTS.length);
    for (const run of runs) {
      const host = run.argv.at(-2)!;
      expect(HOSTS).toContain(host);
      expect(run.argv).toEqual(["/bin/sh", ...sshArgv(host)]);
      expect(run.env).toEqual([`HOME=${PASSWD_HOME}`, "PATH=/usr/bin:/bin:/usr/sbin:/sbin", `SSH_AUTH_SOCK=${s.agentSocket}`]);
    }
    // A host read again only after 10 seconds: in a minute at most, no host was read more than 3 times.
    for (const host of HOSTS) expect(runs.filter((run) => run.argv.at(-2) === host).length).toBeLessThanOrEqual(3);

    // Nothing was written: not on the host, not in this Mac's ssh files, not in the checkouts.
    expect(hashes()).toEqual(before);
  }, 90_000);

  test("a key the host does not take is refused in words, with the agent the app hands the core", async () => {
    const before = hashes();
    const core = new NamespacedCore(s, s.otherAgentSocket);
    const { view } = await core.settle(["scratch"]);
    expect(view.hosts).toEqual([
      { host: "scratch", status: "key_refused", message: "root@127.0.0.1: Permission denied (publickey).", checked_at: expect.any(String) },
    ]);
    expect(await core.close()).toBe(0);
    expect(sshRuns(s).at(-1)?.env).toEqual([`HOME=${PASSWD_HOME}`, "PATH=/usr/bin:/bin:/usr/sbin:/sbin", `SSH_AUTH_SOCK=${s.otherAgentSocket}`]);
    expect(hashes()).toEqual(before);
  }, 60_000);

  test("the agent's forwarding, X11's and a RemoteCommand the person's config names are set aside, which ssh alone would not", async () => {
    const before = hashes();
    // The requests the sessions made since `from` in sshd's log, once the last is there: the
    // command's, which a session asks for after the agent and X11, 15 s at most (CC-58).
    const requests = async (from: number) => {
      const asked = () => [...s.sshdLog().slice(from).matchAll(/session_input_channel_req: session \d+ req (\S+)/g)].map((found) => found[1]!);
      const deadline = performance.now() + 15_000;
      while (!asked().includes("exec") && performance.now() < deadline) await Bun.sleep(50);
      return asked();
    };
    const from = s.sshdLog().length;
    const core = new NamespacedCore(s, s.agentSocket);
    const { view } = await core.settle(["scratch-config"]);
    // Read, so ssh ran the one command: not the config's, and without refusing both.
    expect(view.hosts.map((host) => host.status)).toEqual(["read"]);
    expect(view.hosts[0]!.sessions!.rows.filter((row) => row.cwd.startsWith(`${s.folder}/`)).length).toBe(5);
    expect(await core.close()).toBe(0);
    expect(sshRuns(s).at(-1)?.argv).toEqual(["/bin/sh", ...sshArgv("scratch-config")]);
    // The session asked for the command, and for no agent and no X11.
    const asked = await requests(from);
    expect(asked).toContain("exec");
    expect(asked).not.toContain("auth-agent-req@openssh.com");
    expect(asked).not.toContain("x11-req");
    expect(hashes()).toEqual(before);

    // The control: ssh alone, with the same config and agent, asks the host for the agent.
    const alone = s.sshdLog().length;
    const ssh = Bun.spawn(
      [
        "/usr/bin/unshare",
        "-m",
        "--propagation",
        "private",
        "/bin/sh",
        "-c",
        'h=$1 p=$2; shift 2; mount --bind "$h" "$p" && exec /usr/bin/ssh "$@"',
        "sh",
        s.clientHome,
        PASSWD_HOME,
        "-o",
        "BatchMode=yes",
        "-o",
        "UpdateHostKeys=no",
        "-o",
        "RemoteCommand=none",
        "-T",
        "--",
        "scratch-config",
        "/bin/true",
      ],
      { env: { PATH: "/usr/bin:/bin", SSH_AUTH_SOCK: s.agentSocket }, stdin: "ignore", stdout: "ignore", stderr: "pipe" },
    );
    const stderr = await new Response(ssh.stderr).text();
    expect(await ssh.exited, stderr).toBe(0);
    const control = await requests(alone);
    expect(control).toContain("exec");
    expect(control).toContain("auth-agent-req@openssh.com");
    expect(hashes()).toEqual(before);
  }, 60_000);
});
