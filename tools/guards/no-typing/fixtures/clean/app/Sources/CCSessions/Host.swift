import Foundation

// A session holds a shell: an absolute program, or none at all, which is the machine's shell.
let shell = #"{"jsonrpc":"2.0","id":2,"method":"terminal.run","params":{"argv":["/bin/zsh","-l"],"no_parent":true}}"#
let plain: [String: Any] = ["method": "terminal.run", "params": ["no_parent": true]]
let split = """
{"jsonrpc": "2.0", "id": 3, "method": "terminal.run",
 "params": {"argv": ["/bin/sh"], "keep": true}}
"""
// Watching only: the core drops anything an observer sends.
let watch = #"{"jsonrpc":"2.0","id":4,"method":"terminal.attach","params":{"terminal":"t1","observe":true,"cols":80,"rows":24}}"#
let executable = Bundle.main.url(forAuxiliaryExecutable: "herdr-core")
let start = ["run", "--bg", "--no-parent", "--name", "s1", "--", "/bin/zsh", "-l"]
let read = ["read", "t1", "--lines", "100"]
let look = ["attach", "--observe", "t1"]
