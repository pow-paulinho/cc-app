// Runs a shell in the view.
func shell(_ process: LocalProcess) { process.startProcess(executable: "/bin/zsh", args: ["-l"]) }
