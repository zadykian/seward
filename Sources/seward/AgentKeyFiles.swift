import Foundation

/// The keys of seward's files in the keys' directory, as the agent reads them at each request.
enum AgentKeyFiles {
    /// The keys of seward's files in `directory`, by name, each as `load` makes it. A file that is
    /// not seward's is passed over. One of seward's that does not read or load is skipped, and the
    /// log says why, so that the rest still reach ssh. A missing directory holds no key, and one
    /// that is there and does not list throws: the agent then knows of no key, and of none missing.
    static func keys(
        in directory: KeyDirectory, log: any AgentLog, load: (KeyName, KeyFile) throws -> AgentKey
    ) throws -> [AgentKey] {
        var info = stat()
        if lstat(directory.path, &info) != 0 && errno == ENOENT { return [] }
        let entries: [String]
        do {
            entries = try FileManager.default.contentsOfDirectory(atPath: directory.path)
        } catch {
            throw AgentKeysError(path: directory.path, reason: error.localizedDescription)
        }
        var keys: [AgentKey] = []
        for name in entries.sorted().compactMap(KeyName.init) {
            let path = directory.keyPath(name)
            let file: KeyFile
            do {
                guard let contents = try contentsIfSeward(path) else { continue }
                file = try KeyFile.decode(contents)
            } catch {
                log.record(.skipped(path: path, reason: "\(error)"))
                continue
            }
            do {
                keys.append(try load(name, file))
            } catch {
                log.record(.skipped(path: path, reason: "its key does not load on this Mac: \(error)"))
            }
        }
        return keys
    }

    /// The contents of the file at `path` where it is seward's, or nil for any other file, or for
    /// a link, a directory or a pipe. It reads through one descriptor, which follows no link and
    /// waits on no pipe, so that a file swapped after the check never blocks the agent.
    private static func contentsIfSeward(_ path: String) throws -> Data? {
        do {
            return try KeyDirectory.keyFileContents(path)
        } catch let error as SystemError {
            // Gone, or a link now, since the directory was listed.
            if error.code == ENOENT || error.code == ELOOP { return nil }
            throw AgentKeyFileError.unopened(error.code)
        }
    }
}

/// Why the agent has no keys to answer with: their directory is there and does not list.
struct AgentKeysError: Error, Equatable, CustomStringConvertible {
    let path: String
    let reason: String

    var description: String { "the keys' directory \(path) does not list: \(reason)" }
}

/// Why a key's file does not read, for the log's line of its path.
enum AgentKeyFileError: Error, Equatable, CustomStringConvertible {
    case unopened(Int32)

    var description: String {
        switch self {
        case .unopened(let code): "it does not read: \(String(cString: strerror(code)))"
        }
    }
}
