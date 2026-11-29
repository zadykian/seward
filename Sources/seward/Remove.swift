import Foundation

/// `seward remove [--yes] NAME`: deletes whichever of the key's file and its `.pub` exist, once
/// the person types the name again.
enum Remove {
    /// Runs the call. `arguments` leaves out `remove`.
    static func run(_ arguments: [String], context: Context) -> Outcome {
        switch RemoveCall.parse(arguments) {
        case .failure(let wrong):
            return Outcome(status: .usage, errors: "seward: \(wrong.reason)\n" + Cli.usage)
        case .success(let call):
            // With no terminal and no --yes nobody can answer: a script says so.
            guard call.confirmed || context.prompt.isInteractive else {
                let reason = "remove asks on a terminal: where there is none, add --yes"
                return Outcome(status: .usage, errors: "seward: \(reason)\n" + Cli.usage)
            }
            do {
                return Outcome(status: .success, output: try remove(call, context: context))
            } catch {
                return Outcome(status: .failure, errors: "seward: \(error)\n")
            }
        }
    }

    /// Throws unless what `name` has is seward's to delete: the key's file by its tag alone, with
    /// the `.pub` beside it, or a `.pub` with no key's file by the line that keygen writes.
    private static func requireSeward(_ name: KeyName, hasKey: Bool, keys: KeyDirectory) throws {
        if hasKey {
            guard try KeyDirectory.isSewardFile(keys.keyPath(name)) else {
                throw RemoveError.notSeward(keys.keyPath(name))
            }
        } else {
            guard try keys.holdsSewardPublicKey(name) else {
                throw RemoveError.publicKeyNotSeward(keys.publicKeyPath(name))
            }
        }
    }

    /// Deletes the files and returns a line for each. A file that is not seward's is never deleted.
    private static func remove(_ call: RemoveCall, context: Context) throws -> String {
        let keyPath = context.keys.keyPath(call.name)
        let publicKeyPath = context.keys.publicKeyPath(call.name)
        let hasKey = KeyDirectory.exists(keyPath)
        let hasPublicKey = KeyDirectory.exists(publicKeyPath)
        guard hasKey || hasPublicKey else { throw RemoveError.missing(call.name) }
        try requireSeward(call.name, hasKey: hasKey, keys: context.keys)
        // The `.pub` goes first, so that a run cut short leaves the key alone, which keygen mends.
        let paths = (hasPublicKey ? [publicKeyPath] : []) + (hasKey ? [keyPath] : [])
        if !call.confirmed {
            let question = """
                Delete \(paths.joined(separator: " and "))?
                This removes this copy alone: any other copy of the key's file, a backup's included, \
                still signs on this Mac. Revoke the key at GitHub and in authorized_keys too.
                Type the name again to delete:\u{20}
                """
            let answer = context.prompt.ask(question)?.trimmingCharacters(in: .whitespacesAndNewlines)
            guard answer == call.name.value else { throw RemoveError.notConfirmed }
            // The file may have been replaced while the person typed.
            try requireSeward(call.name, hasKey: hasKey, keys: context.keys)
        }
        var output = ""
        for path in paths {
            guard unlink(path) == 0 || errno == ENOENT else { throw SystemError(path: path, code: errno) }
            output += "removed \(path)\n"
        }
        return output
    }
}

/// Why remove deleted nothing.
enum RemoveError: Error, Equatable, CustomStringConvertible {
    case missing(KeyName)
    case notSeward(String)
    case publicKeyNotSeward(String)
    case notConfirmed

    var description: String {
        switch self {
        case .missing(let name): "no key is named \(name): neither its file nor its .pub exists"
        case .notSeward(let path): "\(path) is not a key of seward's: it stays, and so does its .pub"
        case .publicKeyNotSeward(let path):
            "\(path) has no key's file beside it and is not a .pub that seward wrote: it stays"
        case .notConfirmed: "the name was not typed again: nothing is deleted"
        }
    }
}
