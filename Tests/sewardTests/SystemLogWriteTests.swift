import Foundation
import Testing

@testable import seward

@Suite struct SystemLogWriteTests {
    /// A pipe, as a service's standard error is, with its ends closed after `body`.
    private func withPipe(_ body: (_ reading: Int32, _ writing: Int32) throws -> Void) throws {
        var ends: [Int32] = [0, 0]
        try #require(pipe(&ends) == 0)
        defer {
            close(ends[0])
            close(ends[1])
        }
        try body(ends[0], ends[1])
    }

    /// Sets or clears O_NONBLOCK on `descriptor`.
    private func setNonBlocking(_ descriptor: Int32, _ isOn: Bool) throws {
        let flags = fcntl(descriptor, F_GETFL)
        try #require(fcntl(descriptor, F_SETFL, isOn ? flags | O_NONBLOCK : flags & ~O_NONBLOCK) == 0)
    }

    /// What is in the pipe now, read through its end `reading`.
    private func drain(_ reading: Int32) throws -> Data {
        try setNonBlocking(reading, true)
        var contents = Data()
        var buffer = [UInt8](repeating: 0, count: 65_536)
        while true {
            let count = read(reading, &buffer, buffer.count)
            guard count > 0 else { return contents }
            contents.append(contentsOf: buffer[0..<count])
        }
    }

    // A write that waits would hold the test until its limit: the agent's requests wait as long.
    @Test(.timeLimit(.minutes(1)))
    func aLineIsDroppedWhereThePipeIsFullAndWrittenOnceItIsRead() throws {
        try withPipe { reading, writing in
            let line = Data("seward: signed with the key work\n".utf8)
            try setNonBlocking(writing, true)
            let block = [UInt8](repeating: UInt8(ascii: "."), count: 4096)
            while write(writing, block, block.count) > 0 {}
            while write(writing, block, 1) > 0 {}
            try setNonBlocking(writing, false)
            #expect(!SystemLog.writeIfReady(line, to: writing))
            #expect(try !drain(reading).isEmpty)
            #expect(SystemLog.writeIfReady(line, to: writing))
            #expect(try drain(reading) == line)
        }
    }

    @Test func aLineLongerThanAPipeTakesWholeIsCutToThatWithItsLineEnd() throws {
        try withPipe { reading, writing in
            let long = Data(String(repeating: "k", count: 3 * Int(PIPE_BUF)).utf8)
            #expect(SystemLog.writeIfReady(long, to: writing))
            let written = try drain(reading)
            #expect(written.count == Int(PIPE_BUF))
            #expect(written == long.prefix(Int(PIPE_BUF) - 1) + Data("\n".utf8))
        }
    }

    @Test func aDescriptorThatIsNotOpenLosesTheLine() {
        // Past the process's limit, so that no test running beside this one has it open.
        #expect(!SystemLog.writeIfReady(Data("seward: lost\n".utf8), to: getdtablesize()))
    }
}
