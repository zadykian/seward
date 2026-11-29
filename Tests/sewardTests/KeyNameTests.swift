import Testing

@testable import seward

@Suite struct KeyNameTests {
    @Test(arguments: [
        "work", "Work-2", "a", "7", "id_ecdsa", "git.signing", "x.pubkey", "a.b-c_d", "config.d", "rc2",
        String(repeating: "a", count: 251),
    ])
    func theRuleTakesLettersDigitsDotsUnderscoresAndHyphens(name: String) {
        #expect(KeyName(name)?.value == name)
    }

    @Test(arguments: [
        "",
        ".hidden",
        "-flag",
        "_under",
        "two words",
        "a/b",
        "../up",
        "tab\tname",
        "ключ",
        "café",
        "work.pub",
        "seward.sock",
        "seward.lock",
        "WORK.PUB",
        "agent.Sock",
        "config",
        "known_hosts",
        "known_hosts2",
        "authorized_keys",
        "authorized_keys2",
        "environment",
        "rc",
        "Config",
        "KNOWN_HOSTS",
        String(repeating: "a", count: 252),
    ])
    func theRuleRefusesAnyOtherName(name: String) {
        #expect(KeyName(name) == nil)
    }
}
