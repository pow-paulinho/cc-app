// Reads the SVG the logos and the Hugeicons bodies are made of: paths and circles,
// filled or stroked, in groups that pass their paint down. Anything else (a transform,
// a style, a gradient, a <use>) is an error, so nothing is drawn other than the file says.

import { type RGBA, parseColor } from "./css.ts";

export type Node = { name: string; attributes: Map<string, string>; children: Node[]; text: string };

export class SVGError extends Error {}

const ENTITIES: Record<string, string> = { amp: "&", lt: "<", gt: ">", quot: '"', apos: "'" };

function decode(text: string): string {
  return text.replace(/&(#x[0-9a-fA-F]+|#\d+|[a-z]+);/g, (whole, entity: string) => {
    if (entity.startsWith("#x")) return String.fromCodePoint(parseInt(entity.slice(2), 16));
    if (entity.startsWith("#")) return String.fromCodePoint(parseInt(entity.slice(1), 10));
    const known = ENTITIES[entity];
    if (known === undefined) throw new SVGError(`unknown entity ${whole}`);
    return known;
  });
}

/** Parses XML made of elements, attributes and text: no doctype, CDATA or processing beyond <?xml?>. */
export function parseXML(source: string): Node {
  const root: Node = { name: "#document", attributes: new Map(), children: [], text: "" };
  const stack: Node[] = [root];
  let at = 0;
  const tag = /<(\/?)([A-Za-z][\w:-]*)((?:\s+[\w:-]+\s*=\s*(?:"[^"]*"|'[^']*'))*)\s*(\/?)>/y;
  const attribute = /([\w:-]+)\s*=\s*(?:"([^"]*)"|'([^']*)')/g;
  while (at < source.length) {
    const next = source.indexOf("<", at);
    const text = source.slice(at, next === -1 ? source.length : next);
    if (text.trim() !== "") stack.at(-1)!.text += decode(text);
    if (next === -1) break;
    // The XML declaration and comments are skipped whole; one that never closes is an error.
    const skipped = source.startsWith("<?xml", next) ? ["<?xml", "?>"] : source.startsWith("<!--", next) ? ["<!--", "-->"] : null;
    if (skipped) {
      const [open, close] = skipped as [string, string];
      const end = source.indexOf(close, next + open.length);
      if (end === -1) throw new SVGError(`${open} is never closed`);
      at = end + close.length;
      continue;
    }
    tag.lastIndex = next;
    const match = tag.exec(source);
    if (!match) throw new SVGError(`cannot read the markup at "${source.slice(next, next + 40)}"`);
    const [, closing, name, attributeText, selfClosing] = match as unknown as [string, string, string, string, string];
    if (closing) {
      const open = stack.pop();
      if (!open || open.name !== name) throw new SVGError(`</${name}> closes <${open?.name}>`);
    } else {
      const node: Node = { name, attributes: new Map(), children: [], text: "" };
      for (const [, key, double, single] of attributeText.matchAll(attribute)) {
        if (node.attributes.has(key!)) throw new SVGError(`<${name}> repeats ${key}`);
        node.attributes.set(key!, decode(double ?? single ?? ""));
      }
      stack.at(-1)!.children.push(node);
      if (!selfClosing) stack.push(node);
    }
    at = tag.lastIndex;
  }
  if (stack.length !== 1) throw new SVGError(`<${stack.at(-1)!.name}> is never closed`);
  return root;
}

export type Paint = { kind: "currentColor" } | { kind: "color"; color: RGBA };
export type Stroke = { paint: Paint; width: number; lineCap: "butt" | "round" | "square"; lineJoin: "miter" | "round" | "bevel" };
export type Geometry = { kind: "path"; d: string } | { kind: "circle"; cx: number; cy: number; r: number };
export type Element = { geometry: Geometry; fill: Paint | null; stroke: Stroke | null };
export type Art = { width: number; height: number; title: string | null; elements: Element[] };

type Inherited = {
  fill: string;
  fillOpacity: number;
  stroke: string;
  strokeOpacity: number;
  strokeWidth: number;
  lineCap: Stroke["lineCap"];
  lineJoin: Stroke["lineJoin"];
};

/** SVG's initial values: a black fill and no stroke. */
const INITIAL: Inherited = {
  fill: "#000000",
  fillOpacity: 1,
  stroke: "none",
  strokeOpacity: 1,
  strokeWidth: 1,
  lineCap: "butt",
  lineJoin: "miter",
};

const PAINT_ATTRIBUTES = new Set([
  "fill",
  "fill-opacity",
  "stroke",
  "stroke-opacity",
  "stroke-width",
  "stroke-linecap",
  "stroke-linejoin",
]);
const OWN_ATTRIBUTES: Record<string, Set<string>> = {
  svg: new Set(["width", "height", "viewBox", "xmlns", "role"]),
  g: new Set(),
  path: new Set(["d"]),
  circle: new Set(["cx", "cy", "r"]),
};

function number(node: Node, key: string): number {
  const text = node.attributes.get(key);
  const value = Number(text);
  if (text === undefined || text.trim() === "" || !Number.isFinite(value)) {
    throw new SVGError(`<${node.name}> needs a number in ${key}, not ${JSON.stringify(text)}`);
  }
  return value;
}

function opacity(node: Node, key: string): number {
  const value = number(node, key);
  if (value < 0 || value > 1) throw new SVGError(`<${node.name}> ${key} must lie in 0...1`);
  return value;
}

function inherit(node: Node, from: Inherited): Inherited {
  const state = { ...from };
  const get = (key: string) => node.attributes.get(key);
  if (get("fill") !== undefined) state.fill = get("fill")!;
  if (get("fill-opacity") !== undefined) state.fillOpacity = opacity(node, "fill-opacity");
  if (get("stroke") !== undefined) state.stroke = get("stroke")!;
  if (get("stroke-opacity") !== undefined) state.strokeOpacity = opacity(node, "stroke-opacity");
  if (get("stroke-width") !== undefined) state.strokeWidth = number(node, "stroke-width");
  const cap = get("stroke-linecap");
  if (cap !== undefined) {
    if (cap !== "butt" && cap !== "round" && cap !== "square") throw new SVGError(`stroke-linecap "${cap}"`);
    state.lineCap = cap;
  }
  const join = get("stroke-linejoin");
  if (join !== undefined) {
    if (join !== "miter" && join !== "round" && join !== "bevel") throw new SVGError(`stroke-linejoin "${join}"`);
    state.lineJoin = join;
  }
  return state;
}

function paint(text: string, alpha: number): Paint | null {
  if (text === "none") return null;
  if (text === "currentColor") {
    if (alpha !== 1) throw new SVGError("generate.ts does not draw currentColor at an opacity");
    return { kind: "currentColor" };
  }
  const color = parseColor(text);
  if (!color) throw new SVGError(`generate.ts cannot paint with "${text}"`);
  return { kind: "color", color: { ...color, alpha: color.alpha * alpha } };
}

function walk(node: Node, state: Inherited, out: Element[]): void {
  for (const child of node.children) {
    if (child.name === "title") continue;
    const own = OWN_ATTRIBUTES[child.name];
    if (!own || child.name === "svg") throw new SVGError(`generate.ts does not draw <${child.name}>`);
    for (const key of child.attributes.keys()) {
      if (!own.has(key) && !PAINT_ATTRIBUTES.has(key)) throw new SVGError(`generate.ts does not read ${key} on <${child.name}>`);
    }
    if (child.text.trim() !== "") throw new SVGError(`<${child.name}> holds text`);
    const next = inherit(child, state);
    if (child.name === "g") {
      walk(child, next, out);
      continue;
    }
    if (child.children.length > 0) throw new SVGError(`<${child.name}> has children`);
    let geometry: Geometry;
    if (child.name === "path") {
      const d = child.attributes.get("d");
      if (!d || !/^[MmLlHhVvCcSsQqTtAaZz0-9eE.,+\-\s]+$/.test(d)) throw new SVGError(`<path> has no usable d`);
      geometry = { kind: "path", d };
    } else {
      geometry = { kind: "circle", cx: number(child, "cx"), cy: number(child, "cy"), r: number(child, "r") };
    }
    const strokePaint = paint(next.stroke, next.strokeOpacity);
    out.push({
      geometry,
      fill: paint(next.fill, next.fillOpacity),
      stroke: strokePaint
        ? { paint: strokePaint, width: next.strokeWidth, lineCap: next.lineCap, lineJoin: next.lineJoin }
        : null,
    });
  }
}

/** A whole SVG file: its viewBox must start at 0 0 and match its width and height. */
export function readSVGFile(source: string): Art {
  const document = parseXML(source);
  const [svg, ...others] = document.children;
  if (!svg || svg.name !== "svg" || others.length > 0) throw new SVGError("the file is not one <svg>");
  for (const key of svg.attributes.keys()) {
    if (!OWN_ATTRIBUTES.svg!.has(key) && !PAINT_ATTRIBUTES.has(key)) throw new SVGError(`generate.ts does not read ${key} on <svg>`);
  }
  const viewBox = (svg.attributes.get("viewBox") ?? "").trim().split(/[\s,]+/).map(Number);
  if (viewBox.length !== 4 || viewBox[0] !== 0 || viewBox[1] !== 0 || viewBox.some((n) => !Number.isFinite(n))) {
    throw new SVGError("the viewBox must be 0 0 <width> <height>");
  }
  const [, , width, height] = viewBox as [number, number, number, number];
  if (svg.attributes.has("width") && number(svg, "width") !== width) throw new SVGError("width differs from the viewBox");
  if (svg.attributes.has("height") && number(svg, "height") !== height) throw new SVGError("height differs from the viewBox");
  const titles = svg.children.filter((child) => child.name === "title");
  if (titles.length > 1) throw new SVGError("more than one <title>");
  const elements: Element[] = [];
  walk(svg, inherit(svg, INITIAL), elements);
  return { width, height, title: titles[0]?.text.trim() ?? null, elements };
}

/** An Iconify icon: its body is what goes inside <svg viewBox="0 0 width height">. */
export function readIconBody(body: string, width: number, height: number): Art {
  const document = parseXML(body);
  const elements: Element[] = [];
  walk(document, INITIAL, elements);
  return { width, height, title: null, elements };
}
