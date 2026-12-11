import Foundation
import Testing
@testable import CCCoreLink

private func bytes(_ text: String) -> Data { Data(text.utf8) }

@Suite struct LineFramerTests {
    @Test func aMessageSplitAcrossTwoReadsComesOutWhole() throws {
        var framer = LineFramer()
        #expect(try framer.append(bytes(#"{"id":1,"res"#)).isEmpty)
        #expect(framer.remainder == bytes(#"{"id":1,"res"#))
        let lines = try framer.append(bytes(#"ult":true}"# + "\n"))
        #expect(lines == [bytes(#"{"id":1,"result":true}"#)])
        #expect(framer.remainder.isEmpty)
    }

    @Test func twoMessagesInOneReadComeOutInOrder() throws {
        var framer = LineFramer()
        let lines = try framer.append(bytes("{\"id\":1}\n{\"id\":2}\n{\"id\""))
        #expect(lines == [bytes(#"{"id":1}"#), bytes(#"{"id":2}"#)])
        #expect(framer.remainder == bytes(#"{"id""#))
    }

    @Test func blankLinesAreSkippedAndCarriageReturnsDropped() throws {
        var framer = LineFramer()
        let lines = try framer.append(bytes("\n\r\n{\"id\":1}\r\n\n"))
        #expect(lines == [bytes(#"{"id":1}"#)])
    }

    @Test func aLineLongerThanTheLimitIsRefused() throws {
        var framer = LineFramer(maxLineLength: 8)
        #expect(try framer.append(bytes("12345678\n")) == [bytes("12345678")])
        #expect(throws: LineFramer.LineTooLong(limit: 8)) { try framer.append(bytes("123456789")) }

        var complete = LineFramer(maxLineLength: 8)
        #expect(throws: LineFramer.LineTooLong(limit: 8)) { try complete.append(bytes("123456789\n")) }
    }

    @Test func aLineAtTheLimitIsAcceptedWhenItsCarriageReturnAndNewlineArriveApart() throws {
        var framer = LineFramer(maxLineLength: 8)
        #expect(try framer.append(bytes("12345678\r")).isEmpty)
        #expect(try framer.append(bytes("\n")) == [bytes("12345678")])
    }
}

@Suite struct MessageTests {
    @Test func helloIsOneCompactLineThatNamesTheAppsProtocol() throws {
        let line = try CoreMessages.encode(CoreRequest<Hello>(id: 1, params: Hello.Params(), timeoutMs: 5000))
        #expect(String(decoding: line, as: UTF8.self) == #"{"id":1,"method":"hello","params":{"protocol":1},"timeout_ms":5000}"# + "\n")
    }

    @Test func theCoreGetsOnlyTheAllowlistedEnvironment() {
        let app = [
            "PATH": "/opt/somewhere/bin:/usr/bin",
            "HOME": "/Users/someone",
            "TMPDIR": "/var/folders/xy/T/",
            "LANG": "en_US.UTF-8",
            "BUN_BE_BUN": "1",
            "BUN_OPTIONS": "--preload=/tmp/x.js",
            "BUN_INSTALL": "/Users/someone/.bun",
            "NODE_OPTIONS": "--require /tmp/x.js",
            "DYLD_INSERT_LIBRARIES": "/tmp/x.dylib",
            "CC_CORE_BIN": "/tmp/cc-core",
        ]
        #expect(CoreEnvironment.filtered(app) == [
            "PATH": "/usr/bin:/bin",
            "HOME": "/Users/someone",
            "TMPDIR": "/var/folders/xy/T/",
            "LANG": "en_US.UTF-8",
        ])
    }
}
