// A small schema language for the protocol's messages, strict by design: an object
// accepts only the fields its schema names, so a field one side adds and the other
// does not know fails the fixture tests on both sides instead of passing unseen.

export type Schema =
  | { t: "string"; pattern?: RegExp; max?: number; values?: readonly string[] }
  | { t: "int"; min?: number; max?: number }
  | { t: "bool" }
  | { t: "literal"; value: string | number | boolean }
  | { t: "array"; items: Schema; max?: number }
  | { t: "object"; fields: Record<string, Schema>; optional?: readonly string[] }
  | { t: "any_of"; options: Schema[] };

export const str = (options: { pattern?: RegExp; max?: number; values?: readonly string[] } = {}): Schema => ({
  t: "string",
  ...options,
});
export const int = (options: { min?: number; max?: number } = {}): Schema => ({ t: "int", ...options });
export const bool = (): Schema => ({ t: "bool" });
export const literal = (value: string | number | boolean): Schema => ({ t: "literal", value });
export const array = (items: Schema, max?: number): Schema => ({ t: "array", items, max });
export const object = (fields: Record<string, Schema>, optional: readonly string[] = []): Schema => ({
  t: "object",
  fields,
  optional,
});
export const anyOf = (...options: Schema[]): Schema => ({ t: "any_of", options });

const isObject = (value: unknown): value is Record<string, unknown> =>
  typeof value === "object" && value !== null && !Array.isArray(value);

/** `text` cut to at most `max` UTF-16 code units, never between the two halves of a surrogate pair. */
export function cut(text: string, max: number): string {
  if (text.length <= max) return text;
  const head = text.slice(0, max);
  return /[\uD800-\uDBFF]$/.test(head) ? head.slice(0, -1) : head;
}

/** Every way `value` breaks `schema`, each naming where; empty when it fits. */
export function problems(schema: Schema, value: unknown, at = "$"): string[] {
  switch (schema.t) {
    case "string": {
      if (typeof value !== "string") return [`${at} is not a string`];
      if (schema.max !== undefined && value.length > schema.max) return [`${at} is longer than ${schema.max}`];
      if (schema.values && !schema.values.includes(value)) return [`${at} is not one of ${schema.values.join(", ")}`];
      if (schema.pattern && !schema.pattern.test(value)) return [`${at} is not in the expected form`];
      return [];
    }
    case "int": {
      if (typeof value !== "number" || !Number.isInteger(value)) return [`${at} is not an integer`];
      if (schema.min !== undefined && value < schema.min) return [`${at} is below ${schema.min}`];
      if (schema.max !== undefined && value > schema.max) return [`${at} is above ${schema.max}`];
      return [];
    }
    case "bool":
      return typeof value === "boolean" ? [] : [`${at} is not true or false`];
    case "literal":
      return value === schema.value ? [] : [`${at} is not ${JSON.stringify(schema.value)}`];
    case "array": {
      if (!Array.isArray(value)) return [`${at} is not an array`];
      if (schema.max !== undefined && value.length > schema.max) return [`${at} has more than ${schema.max} items`];
      return value.flatMap((item, index) => problems(schema.items, item, `${at}[${index}]`));
    }
    case "object": {
      if (!isObject(value)) return [`${at} is not an object`];
      const found: string[] = [];
      // Own fields only: `in` would also find constructor, toString or __proto__ on the
      // prototype, and let a field of that name through as a known one.
      for (const key of Object.keys(value)) {
        if (!Object.hasOwn(schema.fields, key)) found.push(`${at}.${key} is not a field this protocol knows`);
      }
      for (const [key, field] of Object.entries(schema.fields)) {
        if (!Object.hasOwn(value, key) || value[key] === undefined) {
          if (!schema.optional?.includes(key)) found.push(`${at}.${key} is missing`);
          continue;
        }
        // One at a time: spreading a long list into push() overflows the stack.
        for (const problem of problems(field, value[key], `${at}.${key}`)) found.push(problem);
      }
      return found;
    }
    case "any_of": {
      const each = schema.options.map((option) => problems(option, value, at));
      return each.some((list) => list.length === 0) ? [] : (each.sort((a, b) => a.length - b.length)[0] ?? []);
    }
  }
}

/**
 * The value rebuilt from what the schema knows, fields in the schema's order. A
 * value that fits encodes to the same JSON as it came in, up to the order of keys.
 */
export function rebuild(schema: Schema, value: unknown): unknown {
  if (schema.t === "array" && Array.isArray(value)) return value.map((item) => rebuild(schema.items, item));
  if (schema.t === "object" && isObject(value)) {
    const out: Record<string, unknown> = {};
    for (const [key, field] of Object.entries(schema.fields)) {
      if (Object.hasOwn(value, key) && value[key] !== undefined) out[key] = rebuild(field, value[key]);
    }
    return out;
  }
  if (schema.t === "any_of") {
    const fits = schema.options.find((option) => problems(option, value).length === 0);
    return fits ? rebuild(fits, value) : value;
  }
  return value;
}
