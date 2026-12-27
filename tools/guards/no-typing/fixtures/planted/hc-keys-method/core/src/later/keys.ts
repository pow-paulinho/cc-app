socket.write(JSON.stringify({ jsonrpc: "2.0", id: 4, method: "terminal.keys", params: { terminal: "t1", keys: ["enter"] } }) + "\n");
