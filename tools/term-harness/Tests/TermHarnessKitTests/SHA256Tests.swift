import Foundation
import Testing

@testable import TermHarnessKit

/// The vectors of FIPS 180-4's examples and NIST's test suite.
@Suite struct SHA256Tests {
    @Test func empty() {
        #expect(SHA256.hex(of: Data()) == "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855")
    }

    @Test func abc() {
        #expect(SHA256.hex(of: Data("abc".utf8)) == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
    }

    @Test func twoBlocks() {
        let text = "abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq"
        #expect(SHA256.hex(of: Data(text.utf8)) == "248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1")
    }

    @Test func aMillionAs() {
        let data = Data(repeating: 0x61, count: 1_000_000)
        #expect(SHA256.hex(of: data) == "cdc76e5c9914fb9281a1c7e284d73e67f1809a48a497200e046d39ccc7112cd0")
    }

    @Test func dataAndBytesAgree() {
        let bytes = (0..<1000).map { UInt8(truncatingIfNeeded: $0 &* 31) }
        #expect(SHA256.hex(of: Data(bytes)) == SHA256.hex(of: bytes))
        var split = SHA256()
        split.update(Data(bytes[0..<333]))
        split.update(bytes[333...])
        #expect(split.finalize().map { String(format: "%02x", $0) }.joined() == SHA256.hex(of: bytes))
    }
}
