import CCStudioModel
import Foundation
import Testing

#if canImport(Darwin)
    import Darwin
#elseif canImport(Glibc)
    import Glibc
#endif

/// What a program the terminal view starts inherits of the app's descriptors (CC-61): every one
/// it has open is found, and each above standard error closes on exec. The test marks only its
/// own, so that no other test's descriptors change under it.
@Suite struct InheritedDescriptorsTests {
    @Test func everyOpenDescriptorIsFoundAndEachAboveStandardErrorClosesOnExec() throws {
        var ends: [Int32] = [0, 0]
        try #require(pipe(&ends) == 0)
        defer {
            close(ends[0])
            close(ends[1])
        }
        let listed = InheritedDescriptors.listed()
        #expect(listed.contains(ends[0]) && listed.contains(ends[1]))
        #expect(listed.contains(0) && listed.contains(1) && listed.contains(2))
        let standard = (0...2).map { InheritedDescriptors.closesOnExec(Int32($0)) }
        #expect(!InheritedDescriptors.closesOnExec(ends[0]))
        #expect(!InheritedDescriptors.closesOnExec(ends[1]))
        #expect(InheritedDescriptors.closeOnExec([0, 1, 2] + ends) == 2)
        #expect(InheritedDescriptors.closesOnExec(ends[0]))
        #expect(InheritedDescriptors.closesOnExec(ends[1]))
        #expect((0...2).map { InheritedDescriptors.closesOnExec(Int32($0)) } == standard)
        // Marked already: none to mark again.
        #expect(InheritedDescriptors.closeOnExec(ends) == 0)
    }

    @Test func aDescriptorThatIsNotOpenIsNeitherMarkedNorOneThatCloses() {
        #expect(!InheritedDescriptors.closesOnExec(-1))
        #expect(InheritedDescriptors.closeOnExec([-1]) == 0)
    }
}
