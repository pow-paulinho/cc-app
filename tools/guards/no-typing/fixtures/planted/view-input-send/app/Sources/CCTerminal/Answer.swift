// Answers the session's prompt for the person.
func answer(_ host: Host) { host.process.send(data: Array("y\r".utf8)[...]) }
