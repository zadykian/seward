import Foundation
import Testing

@testable import seward

@Suite struct KeyDirectoryTests {
    @Test func aMissingDirectoryIsMadeWithModeSevenHundred() throws {
        try withTemporaryDirectory { root throws in
            let keys = KeyDirectory(path: root + "/.ssh")
            try keys.create()
            #expect(permissions(of: keys.path) == 0o700)
            try keys.create()
            #expect(permissions(of: keys.path) == 0o700)
        }
    }

    @Test func aDirectoryInPlaceKeepsItsMode() throws {
        try withTemporaryDirectory { root throws in
            #expect(chmod(root, 0o755) == 0)
            try KeyDirectory(path: root).create()
            #expect(permissions(of: root) == 0o755)
        }
    }

    @Test(arguments: [0o775, 0o757, 0o1777] as [mode_t])
    func aDirectoryThatOthersMayWriteToIsRefused(mode: mode_t) throws {
        try withTemporaryDirectory { root throws in
            let keys = KeyDirectory(path: root)
            for own in [0o700, 0o755, 0o750] as [mode_t] {
                #expect(chmod(root, own) == 0)
                try keys.requireOwn()
            }
            #expect(chmod(root, mode) == 0)
            #expect(throws: KeyDirectoryError.writable(root, mode: KeyDirectory.octal(mode))) {
                try keys.requireOwn()
            }
            #expect(KeyDirectory.octal(0o775) == "0775" && KeyDirectory.octal(0o1777) == "1777")
        }
    }

    @Test func aDirectoryOfAnotherUserIsRefusedAndAMissingOnePasses() throws {
        try withTemporaryDirectory { root throws in
            #expect(throws: KeyDirectoryError.otherOwner(root)) {
                try KeyDirectory(path: root).requireOwn(user: geteuid() + 1)
            }
            try KeyDirectory(path: root + "/.ssh").requireOwn(user: geteuid() + 1)
        }
    }

    @Test(arguments: [0o600, 0o644] as [mode_t])
    func aNewFileHoldsItsContentsWithItsModeAndNothingElseIsLeft(mode: mode_t) throws {
        try withTemporaryDirectory { root throws in
            let keys = KeyDirectory(path: root)
            try keys.writeNew(Data("contents\n".utf8), to: root + "/work", mode: mode)
            #expect(try String(contentsOfFile: root + "/work", encoding: .utf8) == "contents\n")
            #expect(permissions(of: root + "/work") == mode)
            #expect(try names(in: root) == ["work"])
        }
    }

    @Test func aFileInPlaceStaysAndNothingElseIsLeft() throws {
        try withTemporaryDirectory { root throws in
            let keys = KeyDirectory(path: root)
            try Data("before\n".utf8).write(to: URL(fileURLWithPath: root + "/work"))
            #expect(throws: SystemError(path: root + "/work", code: EEXIST)) {
                try keys.writeNew(Data("after\n".utf8), to: root + "/work", mode: 0o600)
            }
            #expect(try String(contentsOfFile: root + "/work", encoding: .utf8) == "before\n")
            #expect(try names(in: root) == ["work"])
        }
    }

    @Test func aWritesStaleLeftoverGoesAndNothingElseDoes() throws {
        try withTemporaryDirectory { root throws in
            let leftovers = (0..<4).map { _ in KeyDirectory.temporaryPrefix + UUID().uuidString }
            let (stale, fresh, folder, link) = (leftovers[0], leftovers[1], leftovers[2], leftovers[3])
            for name in [stale, fresh, ".seward-notes", "work"] { try write("contents\n", to: root + "/" + name) }
            #expect(mkdir(root + "/" + folder, 0o700) == 0 && symlink(root + "/work", root + "/" + link) == 0)
            for name in [stale, folder, link, ".seward-notes", "work"] {
                #expect(backdate(root + "/" + name, by: 120))
            }
            KeyDirectory(path: root).removeLeftovers()
            #expect(try names(in: root) == [fresh, folder, link, ".seward-notes", "work"].sorted())
        }
    }

    @Test func aLinkThatLeadsNowhereExistsAndStays() throws {
        try withTemporaryDirectory { root throws in
            #expect(symlink(root + "/nowhere", root + "/work") == 0)
            #expect(KeyDirectory.exists(root + "/work"))
            #expect(!KeyDirectory.exists(root + "/nowhere"))
            #expect(throws: SystemError(path: root + "/work", code: EEXIST)) {
                try KeyDirectory(path: root).writeNew(Data(), to: root + "/work", mode: 0o600)
            }
            #expect(!KeyDirectory.exists(root + "/nowhere"))
        }
    }

    @Test func aFileOfSewardsIsReadAndAnythingElseIsNot() throws {
        try withTemporaryDirectory { root throws in
            let contents = Data("seward-key 1 file\nAAAA\n".utf8)
            try write(contents, to: root + "/work")
            #expect(try KeyDirectory.keyFileContents(root + "/work") == contents)
            #expect(try KeyDirectory.isSewardFile(root + "/work"))
            try write("-----BEGIN OPENSSH PRIVATE KEY-----\n", to: root + "/home")
            #expect(try KeyDirectory.keyFileContents(root + "/home") == nil)
            #expect(try KeyDirectory.isSewardFile(root + "/home") == false)
            #expect(mkdir(root + "/folder", 0o700) == 0)
            #expect(try KeyDirectory.keyFileContents(root + "/folder") == nil)
            #expect(symlink(root + "/work", root + "/link") == 0 && symlink(root + "/none", root + "/broken") == 0)
            #expect(try KeyDirectory.keyFileContents(root + "/link") == nil)
            #expect(try KeyDirectory.keyFileContents(root + "/broken") == nil)
            #expect(throws: SystemError(path: root + "/none", code: ENOENT)) {
                try KeyDirectory.keyFileContents(root + "/none")
            }
        }
    }

    @Test(arguments: [0o644, 0o640, 0o604, 0o620, 0o601] as [mode_t])
    func aKeysFileThatItsModeOpensToOthersIsRefused(mode: mode_t) throws {
        try withTemporaryDirectory { root throws in
            try write("seward-key 1 file\nAAAA\n", to: root + "/work", mode: mode)
            #expect(throws: KeyFileError.exposed(mode: "0" + String(mode, radix: 8))) {
                try KeyDirectory.keyFileContents(root + "/work")
            }
            // remove still knows it as seward's, and another tool's file of the mode is no key.
            #expect(try KeyDirectory.isSewardFile(root + "/work"))
            try write("another tool's key\n", to: root + "/home", mode: mode)
            #expect(try KeyDirectory.keyFileContents(root + "/home") == nil)
        }
    }

    @Test func aKeysFileOfAnotherUserIsRefused() throws {
        try withTemporaryDirectory { root throws in
            try write("seward-key 1 file\nAAAA\n", to: root + "/work")
            #expect(throws: KeyFileError.otherOwner) {
                try KeyDirectory.keyFileContents(root + "/work", user: geteuid() + 1)
            }
            try write("another tool's key\n", to: root + "/home")
            #expect(try KeyDirectory.keyFileContents(root + "/home", user: geteuid() + 1) == nil)
        }
    }

    @Test func aKeysFileIsReadUpToTheBoundAndRefusedPastIt() throws {
        try withTemporaryDirectory { root throws in
            let header = "seward-key 1 file\n"
            let atBound = header + String(repeating: "k", count: KeyFile.maximumSize - header.count)
            try write(atBound, to: root + "/work")
            #expect(try KeyDirectory.keyFileContents(root + "/work") == Data(atBound.utf8))
            try write(atBound + "k", to: root + "/work")
            #expect(throws: KeyFileError.tooLarge) { try KeyDirectory.keyFileContents(root + "/work") }
            // remove reads the tag alone, so a file of any size is still seward's to it.
            #expect(try KeyDirectory.isSewardFile(root + "/work"))
        }
    }

    @Test func anotherToolsFileIsReadNoFurtherThanTheTagsBytes() throws {
        let other = Data("-----BEGIN OPENSSH PRIVATE KEY-----\n".utf8)
        let seward = Data("seward-key 1 file\nAAAA\n".utf8)
        for (contents, expected) in [(other, nil), (seward, seward)] as [(Data, Data?)] {
            var ends: [Int32] = [0, 0]
            #expect(pipe(&ends) == 0)
            defer { close(ends[0]) }
            #expect(write(ends[1], [UInt8](contents), contents.count) == contents.count)
            close(ends[1])
            #expect(try KeyDirectory.sewardContents(of: ends[0], path: "pipe", upTo: .max) == expected)
            // A pipe gives what is left: the bytes past the tag's stay unread in it.
            let left = try FileHandle(fileDescriptor: ends[0], closeOnDealloc: false).readToEnd() ?? Data()
            #expect(left == (expected == nil ? contents.dropFirst(KeyFile.tag.utf8.count + 1) : Data()))
        }
    }

    @Test(.enabled(if: geteuid() != 0, "root reads every file"))
    func anotherUsersFileThatDoesNotOpenIsNoKeyOfSewards() throws {
        // root's alone to read on every Mac, as a key that `sudo ssh-keygen` left in `~/.ssh` is.
        let path = "/etc/master.passwd"
        #expect(try KeyDirectory.keyFileContents(path) == nil)
        #expect(try KeyDirectory.isSewardFile(path) == false)
    }

    @Test(.enabled(if: geteuid() != 0, "root reads every file"))
    func aFileThatCannotBeReadThrowsItsReason() throws {
        try withTemporaryDirectory { root throws in
            try Data("contents\n".utf8).write(to: URL(fileURLWithPath: root + "/work"))
            #expect(chmod(root + "/work", 0) == 0)
            #expect(throws: SystemError(path: root + "/work", code: EACCES)) {
                try KeyDirectory.keyFileContents(root + "/work")
            }
        }
    }
}
