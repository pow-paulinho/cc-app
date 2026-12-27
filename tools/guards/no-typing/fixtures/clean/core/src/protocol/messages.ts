// CC's own method: the app asks its core which attach its terminal view runs.
export const params = { "terminal.attach": object({ terminal: terminalAddress }) };
export const request = { id: 41, method: "terminal.attach", params: { terminal: "t4" } };
