# Contributing

Issues and pull requests for Tellurion's own features (vertical tabs,
agent status, code editor, agent tools, sessions) are welcome here.

Bugs that also happen in official Ghostty belong upstream: check
[ghostty-org/ghostty](https://github.com/ghostty-org/ghostty) and follow its
contributing guide. Please don't report Tellurion issues to the Ghostty
project.

## Making a change

1. Branch off `dev` and open the pull request into `dev`. `custom` is the released code and
   changes only when a release is made.
2. Build it: the steps are in the [guide](https://steventsvik.github.io/Tellurion/guide/#build-from-source).
3. Add a line under **Unreleased** in [CHANGELOG.md](CHANGELOG.md) when users will notice it.
4. Run `./check.sh` before you push. It checks only what you changed: that no key, token or
   path in your home folder is in it, the ratchets, SwiftLint, script syntax and the script
   tests. `./check.sh --tests` also runs the unit tests for the files you changed.

Never put a real key in a test: put a made-up one together from pieces, as the tests do, so
no scan takes it for a real one. Security problems go through [SECURITY.md](SECURITY.md), not
a public issue.

## Where things are

| Folder | What's in it |
| --- | --- |
| `macos/Sources/Features/` | Tellurion's features, a folder each (some, like Splits and Terminal, began in Ghostty) |
| `macos/Tests/` | Unit tests, in folders named for the features |
| `macos/EditorWeb/`, `macos/PhoneWeb/` | The code editor's web page, and the phone and glasses pages |
| `agent-hooks/` | The scripts agents run: status hooks, flight rules, the `tellurion` command |
| `docs/` | The website, and the guide (`docs/guide/index.html`), where features are documented |
| `src/`, `include/`, `pkg/` | Ghostty's core, kept close to upstream |

[CLAUDE.md](CLAUDE.md) has the performance and security rules every change follows, and
[macos/STYLEGUIDE.md](macos/STYLEGUIDE.md) how the interface should look. Ghostty's own
developer notes are in [HACKING.md](HACKING.md).
