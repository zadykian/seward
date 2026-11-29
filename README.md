# seward

seward keeps ssh keys in the Secure Enclave of a Mac. It makes them from a command line, and
serves them to ssh and git as an ssh-agent, with no Touch ID and no password on each use.

seward is one Swift program on Apple's CryptoKit. A key of the `enclave` store, the default,
never leaves the Secure Enclave: its file holds a form that this Mac's Secure Enclave alone can
use. A key of the `file` store can: its file holds it whole, and a copy of the file signs anywhere.

## Status

In development. `seward keygen`, `list`, `remove`, `agent` and `--version` run:
[the issues](https://github.com/zadykian/seward/issues) hold the rest of the plan.

## Commands

| Command | What it does |
| --- | --- |
| `seward keygen NAME` | makes a key, and writes `~/.ssh/NAME` and `~/.ssh/NAME.pub` |
| `seward list` | lists the keys: name, type, fingerprint and store |
| `seward remove NAME` | deletes a key |
| `seward agent` | serves the keys to ssh on `~/.ssh/seward.sock` |

## Keys

A key's name is up to 251 letters, digits, `.`, `_` and `-`, so that `NAME.pub` fits in a file's
name. It starts with a letter or a digit, and ends in none of `.pub`, `.sock` and `.lock`. No
key takes the name of a file that ssh reads there, in upper or lower case: `config`,
`known_hosts`, `known_hosts2`, `authorized_keys`, `authorized_keys2`, `environment` and `rc`.
`keygen` writes the key as `~/.ssh/NAME`, 0600, and its public half as `~/.ssh/NAME.pub`, 0644.
It makes a missing `~/.ssh`, 0700, and prints the `.pub`'s line. It writes nothing and exits 1
where another user owns `~/.ssh`, or where its mode lets the group or others write there. They
could then replace a key, and `chmod go-w ~/.ssh` mends the mode.

`seward keygen --store enclave|file NAME` picks where the key lives:

- `enclave`, the default: the Secure Enclave makes the key, which works from the first unlock
  after the Mac starts, on this Mac alone. keygen exits 1 on a Mac with no Secure Enclave.
- `file`: a software key, which its file holds whole, for a Mac or a virtual machine with no
  Secure Enclave.

The key's file is a line `seward-key VERSION STORE`, then the key in base64. A release reads
every earlier version, and refuses a newer one by its number.

Where the key exists alone, keygen writes its `.pub` from it. It changes nothing and exits 1
where both exist, where `~/.ssh/NAME` is not seward's, or where the `.pub` exists alone. A `.pub`
alone that seward did not write is another tool's, whose key lives elsewhere: keygen says to move
it, and names `seward remove` for one of its own.

keygen writes each file as `~/.ssh/.seward-UUID` first, then links it in place. A run cut short
can leave one, which may hold the key. The next keygen that writes a file removes one over a
minute old, as a write in progress is younger. It leaves a link, a directory and a file of another
user, which seward did not write.

## Listing and removing keys

`seward list` prints a line for each key file of seward's in `~/.ssh`, known by the first line of
the file, with no header. A line holds the name, the type, the fingerprint as `ssh-keygen -l`
prints it, and the store, with a tab between. Any other file is skipped, and so is a file of
another user that seward may not read.

A file that does not load, as another Mac's, a damaged one or one of a newer format, has the store
`error` and `-` for its type and fingerprint. So has a file that cannot be read, and one over
64 KiB, which no key's file is. So has a key's file that another user owns, or whose mode grants
a bit to the group or to others. ssh refuses such a private key too, and `chmod 600` mends the mode.
Its reason goes to the errors' stream, and `list` exits 1 once it has listed every file.

`seward remove NAME` deletes whichever of `~/.ssh/NAME` and `~/.ssh/NAME.pub` exist, once you type
the name again. `--yes` skips the question. With no terminal and no `--yes`, the call is wrong and
exits 2. It exits 1 and deletes nothing where neither file exists, or where `~/.ssh/NAME` is not
seward's. Where the `.pub` exists alone, it deletes one that seward wrote, which holds keygen's
line with the name as its comment, and no other.

Deleting the file removes that copy alone: any other copy of the file, a backup's included, still
signs on this Mac. Revoke the key at GitHub and in `authorized_keys`.

## The agent

`seward agent` serves the keys to ssh until a signal stops it. It takes a lock on
`~/.ssh/seward.lock` first, then binds `~/.ssh/seward.sock`, 0600. It replaces a socket that
nobody answers on, as a stopped agent leaves. It exits 1 where another agent holds the lock or
answers on the socket, or where something other than a socket is at its path. So it does where
`~/.ssh` is not the user's alone to write to, as keygen refuses it. It reads the keys at
each request, so that a new key needs no restart. It serves no key whose file `list` marks
`error`, and its log says why. Where `~/.ssh` does not list, it answers ssh with a failure, and
never with an empty list of keys.

ssh takes a key from the agent by its `.pub`, in `~/.ssh/config`:

```text
Host github.com
    IdentityAgent ~/.ssh/seward.sock
    IdentitiesOnly yes
    IdentityFile ~/.ssh/NAME.pub
```

`ssh-keygen -Y sign -f ~/.ssh/NAME.pub` signs through the agent that `SSH_AUTH_SOCK` names. The
agent's lines go to standard error and to the unified log:

```sh
log show --predicate 'subsystem == "seward"'
```

The unified log holds every line. Standard error loses one that it cannot take at once, as a pipe
that nobody reads cannot, so that no signature waits for it. Started with standard input, output
or error closed, the agent opens `/dev/null` in its place, so that no connection takes its number.

## Build and test

seward is a Swift package for macOS 26 or later, on arm64, with no dependency. It needs Xcode 26.6
or a Swift toolchain of its version.

```sh
swift build          # builds .build/debug/seward
swift test           # runs the package's tests
```

## Checks

`make lint` runs every gate and fails on any finding, warnings included. `make test` runs the
tests. CI runs each as a job of its own, `lint` and `tests`, on a pinned macOS runner and Xcode.

```sh
make lint            # every gate; -k goes past a failure
make vale FILES=README.md   # one gate alone; the gates that check files take FILES
make test            # swift test, with warnings as errors
```

The gates are `swiftlint`, `compile`, `shell`, `vale`, `rumdl`, `actionlint`, `zizmor`,
`gitleaks` and `checks`. `.tools/run` downloads their tools into `.cache` and checks each against
its SHA-256. It needs a Mac on arm64, curl, tar, unzip and shasum.

A pull request also gets two more checks. The toolkit's `rules` comments on a commit, a size or a
description that breaks its rules. The `words` job checks the request for the words of a private
list.

## Hooks

The hooks in `.githooks` check each commit before git makes it. Enable them in a clone, and in its
worktrees, with the path of the checkout:

```sh
git config core.hooksPath "$PWD/.githooks"
```

Where `~/.config/ws/forbidden-words` exists, one word or phrase a line, they refuse a commit whose
added lines, file names or message hold one. They name the lines, never the word. Where gitleaks
is installed, they refuse a staged secret too.

## Releases

A tag `vX.Y.Z` on `main` publishes seward for a Mac on Apple silicon. mise's `github:` backend
installs it, checked against GitHub's SHA-256 of the file and its attestation:

```sh
mise use -g github:zadykian/seward
```

[release.md](.github/workflows/release.md) says how a release is cut.

## License

[MIT](LICENSE).
