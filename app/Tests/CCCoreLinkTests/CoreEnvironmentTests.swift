import CCCoreLink
import Foundation
import Testing

/// The one variable the core gets only as a path (CC-60): the socket of the person's SSH agent,
/// which the core gives to git's fetch of origin's main and to nothing else.
@Suite struct CoreEnvironmentTests {
    @Test func theAgentsSocketPassesThroughAsAnAbsolutePath() {
        let app = ["HOME": "/Users/someone", "SSH_AUTH_SOCK": "/private/tmp/com.apple.launchd.AbCdEf/Listeners"]
        #expect(CoreEnvironment.filtered(app) == [
            "PATH": "/usr/bin:/bin",
            "HOME": "/Users/someone",
            "SSH_AUTH_SOCK": "/private/tmp/com.apple.launchd.AbCdEf/Listeners",
        ])
    }

    @Test(arguments: [
        "", "relative/agent.sock", "~/agent.sock", "/tmp/agent\n.sock", "/tmp/agent\r.sock", "/tmp/agent\0.sock",
        "/" + String(repeating: "a", count: 1024),
    ])
    func anythingElseInItsPlaceIsLeftOut(_ value: String) {
        #expect(CoreEnvironment.filtered(["HOME": "/Users/someone", "SSH_AUTH_SOCK": value]) == [
            "PATH": "/usr/bin:/bin", "HOME": "/Users/someone",
        ])
    }

    @Test func noOtherOfTheAgentsVariablesPasses() {
        let app = [
            "SSH_AUTH_SOCK": "/tmp/agent.sock", "SSH_AGENT_PID": "42", "SSH_ASKPASS": "/tmp/ask", "GIT_SSH_COMMAND": "ssh -i /tmp/k",
            "GIT_ASKPASS": "/tmp/ask", "GIT_CONFIG_GLOBAL": "/tmp/gitconfig",
        ]
        #expect(CoreEnvironment.filtered(app) == ["PATH": "/usr/bin:/bin", "SSH_AUTH_SOCK": "/tmp/agent.sock"])
        #expect(CoreEnvironment.pathsPassedThrough == ["SSH_AUTH_SOCK"])
    }
}
