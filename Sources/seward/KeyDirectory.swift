import Foundation

/// The keys' directory, `~/.ssh`, as a value, so that a test gives a directory of its own.
struct KeyDirectory {
    let path: String

    /// The key's file, which holds its private half.
    func keyPath(_ name: KeyName) -> String { "\(path)/\(name.value)" }

    /// The key's public half, as ssh reads it.
    func publicKeyPath(_ name: KeyName) -> String { "\(path)/\(name.value).pub" }

    /// Whether anything is at `path`, a link that leads nowhere included.
    static func exists(_ path: String) -> Bool {
        var info = stat()
        return lstat(path, &info) == 0
    }

    /// The contents of the key's file at `path` where it is seward's, or nil for anything else: a
    /// link, a directory or a pipe, which seward never follows or reads, or another tool's file,
    /// of which it reads no further than the tag. One over `KeyFile.maximumSize` is refused, and
    /// so is one that `user` does not own, or whose mode opens it to the group or to others, as
    /// ssh refuses a private key. A test gives a `user` of its own.
    static func keyFileContents(_ path: String, user: uid_t = geteuid()) throws -> Data? {
        try withRegularFile(path) { descriptor, info -> Data? in
            let limit = KeyFile.maximumSize + 1
            guard let contents = try sewardContents(of: descriptor, path: path, upTo: limit) else { return nil }
            guard info.st_uid == user else { throw KeyFileError.otherOwner }
            guard info.st_mode & 0o077 == 0 else { throw KeyFileError.exposed(mode: octal(info.st_mode)) }
            guard contents.count < limit else { throw KeyFileError.tooLarge }
            return contents
        }
    }

    /// Whether the `.pub` of `name` is a file that seward wrote: a regular file that holds its
    /// line for the name and nothing more. Another tool's `.pub` is not, whatever key it holds.
    func holdsSewardPublicKey(_ name: KeyName) throws -> Bool {
        let path = publicKeyPath(name)
        let contents = try Self.withRegularFile(path) { descriptor, _ -> Data? in
            try Self.bytes(of: descriptor, path: path, upTo: SSHPublicKey.longestLine)
        }
        guard let contents, let line = String(data: contents, encoding: .utf8) else { return false }
        return SSHPublicKey.isLine(line, comment: name.value)
    }

    /// A mode's permission bits as `ls` and `chmod` write them, such as 0644.
    static func octal(_ mode: mode_t) -> String {
        let digits = String(mode & 0o7777, radix: 8)
        return String(repeating: "0", count: max(0, 4 - digits.count)) + digits
    }

    /// Whether the regular file at `path` is seward's, by its tag: no byte past the tag's is read,
    /// so a file of any size answers.
    static func isSewardFile(_ path: String) throws -> Bool {
        let tag = try withRegularFile(path) { descriptor, _ -> Data? in
            try sewardContents(of: descriptor, path: path, upTo: KeyFile.tag.utf8.count + 1)
        }
        return tag != nil
    }

    /// Runs `body` on the regular file at `path`, opened to read, with what the system says of it,
    /// or returns nil for anything else, and for a file of another user that does not open.
    private static func withRegularFile<Value>(
        _ path: String, _ body: (Int32, stat) throws -> Value?
    ) throws -> Value? {
        var info = stat()
        guard lstat(path, &info) == 0 else { throw SystemError(path: path, code: errno) }
        guard info.st_mode & S_IFMT == S_IFREG else { return nil }
        // Opened by the descriptor, so that a link or a pipe swapped in since lstat is not followed or
        // waited on, and every failure is the system's, with its errno.
        let descriptor = open(path, O_RDONLY | O_NONBLOCK | O_NOFOLLOW | O_CLOEXEC)
        guard descriptor >= 0 else {
            let code = errno
            // Another user's file that this one may not read is another tool's: seward's are the
            // user's own.
            if code == EACCES && info.st_uid != geteuid() { return nil }
            throw SystemError(path: path, code: code)
        }
        defer { close(descriptor) }
        guard fstat(descriptor, &info) == 0 else { throw SystemError(path: path, code: errno) }
        guard info.st_mode & S_IFMT == S_IFREG else { return nil }
        return try body(descriptor, info)
    }

    /// What is left of `descriptor`, up to `limit` bytes, where it starts with seward's tag, or nil
    /// with nothing read past the tag's bytes: another tool's key never enters memory whole.
    static func sewardContents(of descriptor: Int32, path: String, upTo limit: Int) throws -> Data? {
        let head = try bytes(of: descriptor, path: path, upTo: min(limit, KeyFile.tag.utf8.count + 1))
        guard KeyFile.isSeward(head) else { return nil }
        return head + (try bytes(of: descriptor, path: path, upTo: limit - head.count))
    }

    /// Up to `limit` bytes of `descriptor`, fewer at its end.
    private static func bytes(of descriptor: Int32, path: String, upTo limit: Int) throws -> Data {
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while data.count < limit {
            let count = read(descriptor, &buffer, min(buffer.count, limit - data.count))
            if count < 0 && errno == EINTR { continue }
            guard count >= 0 else { throw SystemError(path: path, code: errno) }
            if count == 0 { break }
            data.append(contentsOf: buffer[0..<count])
        }
        return data
    }

    /// Makes the directory, 0700, where it is missing, and leaves one that exists as it is.
    func create() throws {
        if mkdir(path, 0o700) == 0 {
            // The umask may have taken bits off the mode.
            guard chmod(path, 0o700) == 0 else { throw SystemError(path: path, code: errno) }
        } else if errno != EEXIST {
            throw SystemError(path: path, code: errno)
        }
    }

    /// Throws where the directory exists and is not `user`'s alone to write to: whoever else
    /// writes there replaces a key's file, the lock or the socket, whatever their own modes are.
    /// A missing one passes, as `create` makes it. A test gives a `user` of its own.
    func requireOwn(user: uid_t = geteuid()) throws {
        var info = stat()
        guard stat(path, &info) == 0 else {
            if errno == ENOENT { return }
            throw SystemError(path: path, code: errno)
        }
        guard info.st_uid == user else { throw KeyDirectoryError.otherOwner(path) }
        guard info.st_mode & 0o022 == 0 else {
            throw KeyDirectoryError.writable(path, mode: Self.octal(info.st_mode))
        }
    }

    /// The start of a file's name that `writeNew` writes before it links it: no key's name starts so.
    static let temporaryPrefix = ".seward-"

    /// Removes the files that a write cut short left: `.seward-UUID`, a regular file of this user's,
    /// past `age` seconds old, as a write in progress is younger. One that does not go stays.
    func removeLeftovers(olderThan age: TimeInterval = 60) {
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: path) else { return }
        for name in names where name.hasPrefix(Self.temporaryPrefix) {
            guard UUID(uuidString: String(name.dropFirst(Self.temporaryPrefix.count))) != nil,
                let attributes = try? FileManager.default.attributesOfItem(atPath: "\(path)/\(name)"),
                attributes[.type] as? FileAttributeType == .typeRegular,
                (attributes[.ownerAccountID] as? NSNumber)?.uint32Value == geteuid(),
                let modified = attributes[.modificationDate] as? Date,
                -modified.timeIntervalSinceNow > age
            else { continue }
            unlink("\(path)/\(name)")
        }
    }

    /// Writes a new file at `target`, whole or not at all, and never over a file there. It writes
    /// a file of a name that no key takes, then links it as `target`, which fails where one exists.
    func writeNew(_ contents: Data, to target: String, mode: mode_t) throws {
        let temporary = "\(path)/\(Self.temporaryPrefix)\(UUID().uuidString)"
        let descriptor = open(temporary, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard descriptor >= 0 else { throw SystemError(path: temporary, code: errno) }
        defer { unlink(temporary) }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: false)
        defer { try? handle.close() }
        try handle.write(contentsOf: contents)
        guard fchmod(descriptor, mode) == 0 else { throw SystemError(path: temporary, code: errno) }
        try handle.synchronize()
        guard link(temporary, target) == 0 else { throw SystemError(path: target, code: errno) }
    }
}

/// Why seward writes no file to the keys' directory and serves none from it.
enum KeyDirectoryError: Error, Equatable, CustomStringConvertible {
    case otherOwner(String)
    /// The directory's mode, in octal, lets the group or others write to it.
    case writable(String, mode: String)

    var description: String {
        switch self {
        case .otherOwner(let path):
            "\(path) is another user's: seward keeps its keys and its socket in a directory of this user's"
        case let .writable(path, mode):
            "\(path): its mode, \(mode), lets other users replace a key or the socket there: `chmod go-w` it"
        }
    }
}

/// A call of the system that failed, with the path it was for and its reason.
struct SystemError: Error, Equatable, CustomStringConvertible {
    let path: String
    let code: Int32

    var description: String { "\(path): \(String(cString: strerror(code)))" }
}
