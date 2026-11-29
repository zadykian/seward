/// A key's name, which names its files in the keys' directory: `NAME` and `NAME.pub`.
struct KeyName: Hashable, CustomStringConvertible {
    /// The rule, as a wrong call says it.
    static let rule = """
        a key's name is up to \(longest) letters, digits, '.', '_' and '-', starts with a letter or \
        a digit, ends in none of .pub, .sock and .lock, and is no file of ssh's own: \
        \(reservedNames.joined(separator: ", "))
        """

    /// The longest name whose `.pub` fits in a file's name, 255 bytes on macOS.
    private static let longest = 251

    /// The ends of the agent's files and of a public key's, in any case, as macOS's file system
    /// ignores it by default.
    private static let reservedEnds = [".pub", ".sock", ".lock"]

    /// The files that ssh and sshd read in the keys' directory, in any case too: a key's file of
    /// such a name would stop ssh at its first line, or be written over.
    private static let reservedNames = [
        "config", "known_hosts", "known_hosts2", "authorized_keys", "authorized_keys2", "environment", "rc",
    ]

    let value: String

    var description: String { value }

    /// The name, or nil where the rule refuses it.
    init?(_ value: String) {
        let scalars = value.unicodeScalars
        let lowered = value.lowercased()
        guard let first = scalars.first, Self.isLetterOrDigit(first), scalars.count <= Self.longest,
            scalars.allSatisfy({ Self.isLetterOrDigit($0) || "._-".unicodeScalars.contains($0) }),
            !Self.reservedEnds.contains(where: { lowered.hasSuffix($0) }), !Self.reservedNames.contains(lowered)
        else { return nil }
        self.value = value
    }

    private static func isLetterOrDigit(_ scalar: Unicode.Scalar) -> Bool {
        ("a"..."z").contains(scalar) || ("A"..."Z").contains(scalar) || ("0"..."9").contains(scalar)
    }
}
