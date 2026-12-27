// The two replays the proof's sessions hold (CC-8): what a coding agent's interface
// writes to its terminal under each of Claude Code's renderers, drawn here from scratch,
// so that no agent runs in a session. The fullscreen renderer draws on the alternate
// screen and repaints it in place, in synchronized frames; the classic one, with
// CLAUDE_CODE_DISABLE_ALTERNATE_SCREEN=1, writes its transcript to the main screen, where
// it scrolls into history, and redraws only the few lines at the bottom. Both use the
// colours, box drawing and wide characters such an interface does.
//
// Each replay has two parts. The first plays when the session starts. The second plays
// only once the proof has detached, and leaves the markers missed-01 to missed-45 behind
// it: where they end up after a reattach (on the screen, in history only, or nowhere)
// shows what a reattach does not replay.

export const COLS = 120;
export const ROWS = 40;
export const MISSED = 45;
export const RENDERERS = ["fullscreen", "classic"] as const;
export type Renderer = (typeof RENDERERS)[number];

/** Text the screen shows once each part has played. */
export const PART_ONE_DRAWN = "part one drawn";
export const PART_TWO_DRAWN = "part two drawn";

const ESC = "\x1b";
const csi = (body: string) => `${ESC}[${body}`;
const at = (row: number, col: number) => csi(`${row};${col}H`);
const title = (text: string) => `${ESC}]0;${text}\x07`;
const sgr = (codes: string) => csi(`${codes}m`);
const reset = sgr("0");
const ORANGE = "38;2;215;119;87";
const GREEN = "38;2;78;186;101";
const GREY = "38;2;153;153;153";
const ADDED = "48;2;34;68;34";
const REMOVED = "48;2;82;34;34";

export function marker(n: number): string {
  return `missed-${String(n).padStart(2, "0")}`;
}

function earlier(n: number): string {
  return `earlier-${String(n).padStart(2, "0")}`;
}

/** Cells a string takes: CJK and emoji take two. */
export function cells(text: string): number {
  let n = 0;
  for (const char of text.replace(/\x1b\[[0-9;?]*[A-Za-z]/g, "")) {
    const cp = char.codePointAt(0)!;
    n += (cp >= 0x3000 && cp <= 0x9fff) || (cp >= 0xff00 && cp <= 0xff60) || cp === 0x2705 ? 2 : 1;
  }
  return n;
}

function padTo(text: string, width: number): string {
  return text + " ".repeat(Math.max(0, width - cells(text)));
}

function boxTop(width: number): string {
  return `╭${"─".repeat(width - 2)}╮`;
}

function boxBottom(width: number): string {
  return `╰${"─".repeat(width - 2)}╯`;
}

function boxLine(text: string, width: number): string {
  return `│ ${padTo(text, width - 4)} │`;
}

/** One line of the transcript, coloured as a tool call, an addition or a removal. */
function transcriptLine(name: string, index: number): string {
  switch (index % 4) {
    case 0:
      return `${sgr(GREEN)}⏺${reset} ${name} Read(app/Sources/CCForMac/Menu.swift)`;
    case 1:
      return `  ⎿  ${sgr(GREY)}${name} Read 120 lines${reset}`;
    case 2:
      return `${sgr(ADDED)}  + ${name} let title = "メニュー" ✅${reset}`;
    default:
      return `${sgr(REMOVED)}  - ${name} let title = "Menu"${reset}`;
  }
}

function spinner(seconds: number): string {
  return `${sgr(ORANGE)}✻${reset} Working… (${seconds}s · esc to interrupt)`;
}

const HEADER = "✻ A replay of a session · %s renderer · 日本語 ✅";
const inputBox = (width: number) => [boxTop(width), boxLine(`> ${sgr(GREY)}Try "show the board"${reset}`, width), boxBottom(width)];
const status = (drawn: string) => `  ${sgr(GREY)}⏵⏵ accept edits on · ${drawn}${reset}`;

// The fullscreen renderer's rows: header 1-3, transcript 5-30, spinner 33, input 35-37,
// status 39, and the cursor in the input box.
const TRANSCRIPT_TOP = 5;
const TRANSCRIPT_ROWS = 26;
const SPINNER_ROW = 33;
const INPUT_ROW = 35;
const STATUS_ROW = 39;
const CURSOR = at(36, 5);

function fullscreenTranscript(names: string[]): string {
  const shown = names.slice(-TRANSCRIPT_ROWS);
  let out = "";
  for (let i = 0; i < TRANSCRIPT_ROWS; i++) {
    out += at(TRANSCRIPT_TOP + i, 1) + csi("2K");
    const name = shown[i];
    if (name) out += transcriptLine(name, names.indexOf(name));
  }
  return out;
}

function fullscreen(): { one: string; two: string } {
  const header = HEADER.replace("%s", "fullscreen");
  const names = Array.from({ length: TRANSCRIPT_ROWS }, (_, i) => earlier(i + 1));
  const frame = (seconds: number) =>
    csi("?2026h") +
    at(SPINNER_ROW, 1) +
    csi("2K") +
    spinner(seconds) +
    CURSOR +
    csi("?2026l");
  let one =
    title("✳ replay: fullscreen") +
    csi("?1049h") +
    csi("?25l") +
    csi("?2004h") +
    csi("?1004h") +
    csi("?1000h") +
    csi("?1006h") +
    csi("?2026h") +
    csi("H") +
    csi("2J") +
    at(1, 1) +
    boxTop(COLS) +
    at(2, 1) +
    boxLine(header, COLS) +
    at(3, 1) +
    boxBottom(COLS) +
    fullscreenTranscript(names) +
    inputBox(COLS)
      .map((line, i) => at(INPUT_ROW + i, 1) + line)
      .join("") +
    at(STATUS_ROW, 1) +
    status(PART_ONE_DRAWN) +
    at(SPINNER_ROW, 1) +
    spinner(1) +
    CURSOR +
    csi("?25h") +
    csi("?2026l");
  one += frame(2) + frame(3);

  // While detached: the transcript scrolls by a line a step, repainted in place, the
  // spinner counts, then a bell, a notification and a new title, none of which leave
  // anything on the screen.
  let two = "";
  for (let n = 1; n <= MISSED; n++) {
    names.push(marker(n));
    two += csi("?2026h") + fullscreenTranscript(names) + at(SPINNER_ROW, 1) + csi("2K") + spinner(3 + n) + CURSOR + csi("?2026l");
  }
  two +=
    "\x07" +
    `${ESC}]9;replay: waiting for your input\x07` +
    title("✳ replay: fullscreen, waiting") +
    csi("?2026h") +
    at(SPINNER_ROW, 1) +
    csi("2K") +
    `${sgr(GREEN)}⏺${reset} Waiting for input` +
    at(STATUS_ROW, 1) +
    csi("2K") +
    status(PART_TWO_DRAWN) +
    CURSOR +
    csi("?2026l");
  return { one, two };
}

function classic(): { one: string; two: string } {
  const header = HEADER.replace("%s", "classic");
  // The live area under the transcript: spinner, a blank line, the input box, status.
  const live = (top: string, drawn: string) => [top, "", ...inputBox(COLS), status(drawn)].join("\r\n");
  const redraw = (top: string, drawn: string) => `\r${csi("5A")}${csi("J")}${live(top, drawn)}`;
  let one =
    title("✳ replay: classic") +
    csi("?2004h") +
    csi("?1004h") +
    csi("?25l") +
    [boxTop(COLS), boxLine(header, COLS), boxBottom(COLS), ""].join("\r\n") +
    "\r\n";
  for (let n = 1; n <= 50; n++) one += `${transcriptLine(earlier(n), n - 1)}\r\n`;
  one += live(spinner(1), PART_ONE_DRAWN);
  one += redraw(spinner(2), PART_ONE_DRAWN) + redraw(spinner(3), PART_ONE_DRAWN);

  // While detached: the live area goes, the transcript grows by a line a step and
  // scrolls the first of them into history, the live area comes back and counts.
  let two = `\r${csi("5A")}${csi("J")}`;
  for (let n = 1; n <= MISSED; n++) two += `${transcriptLine(marker(n), n - 1)}\r\n`;
  two += live(spinner(4), PART_ONE_DRAWN);
  for (let s = 5; s <= 8; s++) two += redraw(spinner(s), PART_ONE_DRAWN);
  two +=
    "\x07" +
    `${ESC}]9;replay: waiting for your input\x07` +
    title("✳ replay: classic, waiting") +
    redraw(`${sgr(GREEN)}⏺${reset} Waiting for input`, PART_TWO_DRAWN);
  return { one, two };
}

export function replay(renderer: Renderer): { one: string; two: string } {
  return renderer === "fullscreen" ? fullscreen() : classic();
}

/**
 * Where each marker should be once the second part has played, from how each renderer
 * draws: on the screen, in history only, or gone.
 */
export function expectedMarkers(renderer: Renderer): Record<string, "screen" | "history" | "lost"> {
  const out: Record<string, "screen" | "history" | "lost"> = {};
  for (let n = 1; n <= MISSED; n++) {
    if (renderer === "fullscreen") out[marker(n)] = n > MISSED - TRANSCRIPT_ROWS ? "screen" : "lost";
    // The classic screen holds the last 34 transcript lines above the six of the live area.
    else out[marker(n)] = n > MISSED - (ROWS - 6) ? "screen" : "history";
  }
  return out;
}
