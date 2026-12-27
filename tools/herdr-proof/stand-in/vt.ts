// A small terminal emulator for the stand-in harness (CC-8): enough of VT100 and xterm to
// hold what `hc attach` paints and what the replays draw, and to say what the screen
// shows. It keeps no colours and no scrollback. It is not the terminal proof's view,
// whose screen is the one the owner's run measures; it lets the scripts be tested here.

type Cell = string; // "" is the second half of a wide character.

const WIDE: Array<[number, number]> = [
  [0x1100, 0x115f], [0x231a, 0x231b], [0x2329, 0x232a], [0x23e9, 0x23ec], [0x23f0, 0x23f0], [0x23f3, 0x23f3],
  [0x25fd, 0x25fe], [0x2614, 0x2615], [0x2648, 0x2653], [0x267f, 0x267f], [0x2693, 0x2693], [0x26a1, 0x26a1],
  [0x26aa, 0x26ab], [0x26bd, 0x26be], [0x26c4, 0x26c5], [0x26ce, 0x26ce], [0x26d4, 0x26d4], [0x26ea, 0x26ea],
  [0x26f2, 0x26f3], [0x26f5, 0x26f5], [0x26fa, 0x26fa], [0x26fd, 0x26fd], [0x2705, 0x2705], [0x270a, 0x270b],
  [0x2728, 0x2728], [0x274c, 0x274c], [0x274e, 0x274e], [0x2753, 0x2755], [0x2757, 0x2757], [0x2795, 0x2797],
  [0x27b0, 0x27b0], [0x27bf, 0x27bf], [0x2b1b, 0x2b1c], [0x2b50, 0x2b50], [0x2b55, 0x2b55], [0x2e80, 0x303e],
  [0x3041, 0x33ff], [0x3400, 0x4dbf], [0x4e00, 0x9fff], [0xa000, 0xa4cf], [0xac00, 0xd7a3], [0xf900, 0xfaff],
  [0xfe30, 0xfe4f], [0xff00, 0xff60], [0xffe0, 0xffe6], [0x1f300, 0x1f64f], [0x1f680, 0x1f6ff], [0x1f900, 0x1f9ff],
  [0x20000, 0x3fffd],
];
const ZERO: Array<[number, number]> = [
  [0x0300, 0x036f], [0x200b, 0x200f], [0x20d0, 0x20ff], [0xfe00, 0xfe0f], [0xfe20, 0xfe2f], [0x1f3fb, 0x1f3ff],
];

function within(cp: number, ranges: Array<[number, number]>): boolean {
  return ranges.some(([from, to]) => cp >= from && cp <= to);
}

export function width(cp: number): number {
  if (within(cp, ZERO)) return 0;
  return within(cp, WIDE) ? 2 : 1;
}

export class Screen {
  readonly cols: number;
  readonly rows: number;
  private main: Cell[][];
  private alt: Cell[][];
  private lines: Cell[][];
  private onAlt = false;
  row = 0;
  col = 0;
  cursorVisible = true;
  title = "";
  private wrapNext = false;
  private top = 0;
  private bottom: number;
  private saved = { row: 0, col: 0 };
  private savedMain = { row: 0, col: 0 };
  private state: "ground" | "esc" | "csi" | "osc" | "string" | "charset" = "ground";
  private seq = "";
  private decoder = new TextDecoder("utf-8", { fatal: false });
  /** Answers the program asked for, for the harness to write back: DA1 only. */
  replies: string[] = [];

  constructor(cols: number, rows: number) {
    this.cols = cols;
    this.rows = rows;
    this.bottom = rows - 1;
    this.main = this.blank();
    this.alt = this.blank();
    this.lines = this.main;
  }

  private blank(): Cell[][] {
    return Array.from({ length: this.rows }, () => this.blankRow());
  }

  private blankRow(): Cell[] {
    return Array.from({ length: this.cols }, () => " ");
  }

  write(bytes: Uint8Array | string): void {
    const text = typeof bytes === "string" ? bytes : this.decoder.decode(bytes, { stream: true });
    for (const char of text) this.feed(char);
  }

  private feed(char: string): void {
    const code = char.codePointAt(0)!;
    if (code === 0x18 || code === 0x1a) {
      this.state = "ground";
      return;
    }
    switch (this.state) {
      case "ground":
        return this.ground(char, code);
      case "esc":
        return this.escape(char);
      case "csi":
        this.seq += char;
        if (code >= 0x40 && code <= 0x7e) {
          this.state = "ground";
          this.csi(this.seq);
        }
        return;
      case "osc":
        if (code === 0x07) return this.osc();
        if (this.seq.endsWith("\x1b") && char === "\\") {
          this.seq = this.seq.slice(0, -1);
          return this.osc();
        }
        this.seq += char;
        return;
      case "string":
        if (this.seq.endsWith("\x1b") && char === "\\") this.state = "ground";
        else this.seq = char === "\x1b" ? "\x1b" : "";
        return;
      case "charset":
        this.state = "ground";
        return;
    }
  }

  private ground(char: string, code: number): void {
    if (code === 0x1b) {
      this.state = "esc";
      return;
    }
    if (code < 0x20 || code === 0x7f) return this.control(code);
    this.print(char, code);
  }

  private control(code: number): void {
    switch (code) {
      case 0x08:
        this.wrapNext = false;
        if (this.col > 0) this.col--;
        return;
      case 0x09:
        this.col = Math.min(this.cols - 1, (Math.floor(this.col / 8) + 1) * 8);
        return;
      case 0x0a:
      case 0x0b:
      case 0x0c:
        this.wrapNext = false;
        return this.lineFeed();
      case 0x0d:
        this.wrapNext = false;
        this.col = 0;
        return;
    }
  }

  private print(char: string, code: number): void {
    const w = width(code);
    if (w === 0) return;
    if (this.wrapNext || this.col + w > this.cols) {
      this.col = 0;
      this.lineFeed();
      this.wrapNext = false;
    }
    const line = this.lines[this.row];
    if (line[this.col] === "" && this.col > 0) line[this.col - 1] = " ";
    line[this.col] = char;
    if (w === 2) line[this.col + 1] = "";
    else if (this.col + 1 < this.cols && line[this.col + 1] === "") line[this.col + 1] = " ";
    this.col += w;
    if (this.col >= this.cols) {
      this.col = this.cols - 1;
      this.wrapNext = true;
    }
  }

  private lineFeed(): void {
    if (this.row === this.bottom) this.scrollUp(1);
    else if (this.row < this.rows - 1) this.row++;
  }

  private scrollUp(n: number): void {
    for (let i = 0; i < n; i++) {
      this.lines.splice(this.top, 1);
      this.lines.splice(this.bottom, 0, this.blankRow());
    }
  }

  private scrollDown(n: number): void {
    for (let i = 0; i < n; i++) {
      this.lines.splice(this.bottom, 1);
      this.lines.splice(this.top, 0, this.blankRow());
    }
  }

  private escape(char: string): void {
    this.state = "ground";
    switch (char) {
      case "[":
        this.state = "csi";
        this.seq = "";
        return;
      case "]":
        this.state = "osc";
        this.seq = "";
        return;
      case "P":
      case "_":
      case "^":
      case "X":
        this.state = "string";
        this.seq = "";
        return;
      case "(":
      case ")":
      case "*":
      case "+":
        this.state = "charset";
        return;
      case "7":
        this.saved = { row: this.row, col: this.col };
        return;
      case "8":
        this.row = this.saved.row;
        this.col = this.saved.col;
        this.wrapNext = false;
        return;
      case "D":
        return this.lineFeed();
      case "E":
        this.col = 0;
        return this.lineFeed();
      case "M":
        if (this.row === this.top) this.scrollDown(1);
        else if (this.row > 0) this.row--;
        return;
      case "c":
        this.main = this.blank();
        this.alt = this.blank();
        this.lines = this.main;
        this.onAlt = false;
        this.row = this.col = 0;
        this.top = 0;
        this.bottom = this.rows - 1;
        return;
    }
  }

  private osc(): void {
    this.state = "ground";
    const [kind, ...rest] = this.seq.split(";");
    if (kind === "0" || kind === "2") this.title = rest.join(";");
    this.seq = "";
  }

  private csi(seq: string): void {
    const final = seq[seq.length - 1];
    let body = seq.slice(0, -1);
    const prefix = /^[?<>=]/.test(body) ? body[0] : "";
    if (prefix) body = body.slice(1);
    const intermediates = body.match(/[ -/]+$/)?.[0] ?? "";
    if (intermediates) body = body.slice(0, -intermediates.length);
    const params = body.split(";").map((p) => (p === "" ? NaN : Number.parseInt(p.split(":")[0], 10)));
    const p = (i: number, fallback: number) => (Number.isNaN(params[i] ?? NaN) || params[i] === 0 ? fallback : params[i]);
    if (intermediates) return;
    if (prefix === "?") {
      if (final === "h" || final === "l") for (const mode of params) this.mode(mode, final === "h");
      return;
    }
    if (prefix) return;
    this.wrapNext = false;
    switch (final) {
      case "A":
        this.row = Math.max(this.row >= this.top ? this.top : 0, this.row - p(0, 1));
        return;
      case "B":
        this.row = Math.min(this.row <= this.bottom ? this.bottom : this.rows - 1, this.row + p(0, 1));
        return;
      case "C":
        this.col = Math.min(this.cols - 1, this.col + p(0, 1));
        return;
      case "D":
        this.col = Math.max(0, this.col - p(0, 1));
        return;
      case "E":
        this.row = Math.min(this.rows - 1, this.row + p(0, 1));
        this.col = 0;
        return;
      case "F":
        this.row = Math.max(0, this.row - p(0, 1));
        this.col = 0;
        return;
      case "G":
      case "`":
        this.col = Math.min(this.cols - 1, p(0, 1) - 1);
        return;
      case "d":
        this.row = Math.min(this.rows - 1, p(0, 1) - 1);
        return;
      case "H":
      case "f":
        this.row = Math.min(this.rows - 1, p(0, 1) - 1);
        this.col = Math.min(this.cols - 1, p(1, 1) - 1);
        return;
      case "J":
        return this.eraseDisplay(Number.isNaN(params[0]) ? 0 : params[0]);
      case "K":
        return this.eraseLine(Number.isNaN(params[0]) ? 0 : params[0]);
      case "X":
        for (let i = 0; i < p(0, 1) && this.col + i < this.cols; i++) this.lines[this.row][this.col + i] = " ";
        return;
      case "P": {
        const line = this.lines[this.row];
        line.splice(this.col, p(0, 1));
        while (line.length < this.cols) line.push(" ");
        return;
      }
      case "@": {
        const line = this.lines[this.row];
        line.splice(this.col, 0, ...Array.from({ length: p(0, 1) }, () => " "));
        line.length = this.cols;
        return;
      }
      case "L":
        if (this.row >= this.top && this.row <= this.bottom) {
          for (let i = 0; i < p(0, 1); i++) {
            this.lines.splice(this.bottom, 1);
            this.lines.splice(this.row, 0, this.blankRow());
          }
        }
        return;
      case "M":
        if (this.row >= this.top && this.row <= this.bottom) {
          for (let i = 0; i < p(0, 1); i++) {
            this.lines.splice(this.row, 1);
            this.lines.splice(this.bottom, 0, this.blankRow());
          }
        }
        return;
      case "S":
        return this.scrollUp(p(0, 1));
      case "T":
        return this.scrollDown(p(0, 1));
      case "r":
        this.top = p(0, 1) - 1;
        this.bottom = Math.min(this.rows, p(1, this.rows)) - 1;
        if (this.top >= this.bottom) {
          this.top = 0;
          this.bottom = this.rows - 1;
        }
        this.row = 0;
        this.col = 0;
        return;
      case "s":
        this.saved = { row: this.row, col: this.col };
        return;
      case "u":
        this.row = this.saved.row;
        this.col = this.saved.col;
        return;
      case "c":
        this.replies.push("\x1b[?62;22c");
        return;
    }
  }

  private mode(mode: number, on: boolean): void {
    if (mode === 25) this.cursorVisible = on;
    if (mode === 1049 || mode === 1047 || mode === 47) {
      if (on === this.onAlt) return;
      if (on) {
        if (mode === 1049) this.savedMain = { row: this.row, col: this.col };
        this.alt = this.blank();
        this.lines = this.alt;
        this.onAlt = true;
      } else {
        this.lines = this.main;
        this.onAlt = false;
        if (mode === 1049) {
          this.row = this.savedMain.row;
          this.col = this.savedMain.col;
        }
      }
    }
  }

  private eraseDisplay(how: number): void {
    if (how === 0) {
      this.eraseLine(0);
      for (let r = this.row + 1; r < this.rows; r++) this.lines[r] = this.blankRow();
    } else if (how === 1) {
      this.eraseLine(1);
      for (let r = 0; r < this.row; r++) this.lines[r] = this.blankRow();
    } else if (how === 2 || how === 3) {
      for (let r = 0; r < this.rows; r++) this.lines[r] = this.blankRow();
    }
  }

  private eraseLine(how: number): void {
    const line = this.lines[this.row];
    const [from, to] = how === 0 ? [this.col, this.cols] : how === 1 ? [0, this.col + 1] : [0, this.cols];
    for (let c = from; c < to; c++) line[c] = " ";
  }

  /** The cursor's column counted from 0: the width when it waits at the end of a full row. */
  cursorColumn(): number {
    return this.wrapNext ? this.cols : this.col;
  }

  /** The visible screen, one line a row with trailing spaces dropped. */
  text(): string[] {
    return this.lines.map((line) => line.join("").replace(/ +$/, ""));
  }

  blankScreen(): boolean {
    return this.text().every((line) => line === "");
  }
}
