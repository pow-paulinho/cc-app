// The attach the terminal view runs, which the core names and never runs: herdr-core attach.
export function attachCommand(hc: string, terminal: string) {
  return { program: hc, argv: [hc, "attach", "--", terminal] };
}
