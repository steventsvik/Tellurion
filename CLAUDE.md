# Working on Tellurion

Tellurion is a fork of Ghostty for macOS, built for watching coding agents
work. Most of what's ours is Swift in `macos/Sources/Features/` plus the editor's web
code in `macos/EditorWeb/`. `AGENTS.md` and `macos/AGENTS.md` are upstream Ghostty's
files; where they disagree with this one, follow this one.

## Branches and releases

People watch this repo. Keep `custom` (the default branch) release-quality.

- Commit to `dev`, or to a feature branch off `dev`. `custom` only changes through a pull
  request (`gh pr create --base custom --head dev`, then `gh pr merge --merge`); GitHub
  rejects direct pushes, force-pushes and deletion there, and force-pushes or deletion of
  `dev` and of release tags.
- 2.0 is built on `next`, a long-lived branch off `dev`: its work goes in feature branches
  with pull requests into `next`, and `dev` is merged into `next` regularly. `dev` and
  `custom` stay free for 1.9.x fixes; `next` reaches `custom` only when 2.0 is ready.
- Never rewrite pushed history (there are forks).
- Add every user-visible change to the **Unreleased** section of `CHANGELOG.md` in the
  same commit, written for users.
- Releases only go through `./release.sh check <version>` and then
  `./release.sh draft <version>`. Drafts are reviewed and published by the maintainer;
  never publish a release.
- No "Co-Authored-By" trailers or mentions of AI in commits, code or docs.

## Build and check

```sh
# The core library, only when files outside macos/ changed:
ZIG_GLOBAL_CACHE_DIR=/private/tmp/gx-zig-global ZIG_LOCAL_CACHE_DIR=/private/tmp/gx-zig-local \
  /opt/homebrew/opt/zig/bin/zig build -Doptimize=ReleaseFast -Dxcframework-target=native -Demit-macos-app=false

# The app:
cd macos && xcodebuild -project Ghostty.xcodeproj -scheme Ghostty -configuration ReleaseLocal \
  SYMROOT="$PWD/build" ARCHS=arm64 ONLY_ACTIVE_ARCH=YES build

cd macos && swiftlint lint --quiet          # must report 0 errors
node --check macos/EditorWeb/*.js            # editor scripts
```

New Swift files are picked up automatically (synchronized folders); no project edits needed.

The scripts and CI take the app's `xcodebuild` arguments from `build-args.sh`, and CI and the
daily repeat run the unit tests through `ci-unit-tests.sh`; change a flag there, not in each
caller. `release.sh` keeps its own build line on purpose.

Before pushing, `./check.sh` checks only what you changed: keys and personal paths, the
ratchets, SwiftLint on your Swift files, your scripts' syntax, and the script tests if `agent-hooks/` changed. `--tests`
adds the unit test suites for the files you changed, `--build` the app build.

`./pictures.sh [name]` draws single components to `macos/build/pictures/` in the unit-test
host, in seconds and without a window. Use it to look at a view in a state that's slow to
reach in the running app; add components in `Tests/Component Pictures/`.

## Testing without disturbing the maintainer

The maintainer runs Tellurion all day with live agent sessions.

- Never quit, restart or replace `/Applications/Tellurion.app` (named `GhosttyEXTREME.app`
  until its first quit after updating to 1.5.9) while it's running.
  Installing happens only after they say they've quit it.
- Test with a copy: change its bundle id to `com.steventsvik.ghostty-extreme.test` and
  ad-hoc sign it. Launch it with a clean environment:
  `env -i HOME=$HOME USER=$USER PATH=/usr/bin:/bin:/usr/sbin:/sbin /usr/bin/open -na <copy>`.
- Anything that brings a window to the front, clicks, or records the screen needs the
  maintainer's go-ahead first; they may be using the Mac. Screenshots and recordings
  capture a single window (`screencapture -l <window id>`), never the whole screen.
- Test-only switches: `TELLURION_TEST_TABS=N`, `TELLURION_DEMO=<script>`
  (see `DemoDirector.swift`), `TELLURION_TEST_BOARD=<script>` (see `BoardTest.swift`),
  `TELLURION_TEST_BENCH=<script>` (what the board costs, see `BoardBench.swift`),
  `TELLURION_TEST_LOG=<file>`, `TELLURION_TEST_VENICE=<url>` (a mock in place of Venice),
  `TELLURION_TEST_LINEAR=<url>` (a mock in place of Linear, asked without a key),
  `TELLURION_TEST_ARTEX=<url>` (a stand-in for ARTEX's API: the Pentest window asks it with a fixed session and never runs Docker),
  `TELLURION_TEST_SIMCTL=<program>` (run in place of `xcrun` by the Simulator pane),
  `TELLURION_TEST_CHAT=<program>` (run in place of the agent's own program for a chat in the window),
  `TELLURION_TEST_HEALTH=critical|stall` (the health monitor sees critical memory, or one main-thread stall),
  `TELLURION_PHONE_DEV=1` (phone access on this Mac only, without Tailscale; `TELLURION_PHONE_DEV_PORT=<port>` moves it off the installed app's port, and `TELLURION_PHONE_DEV_KIND=glasses` makes `TELLURION_PHONE_DEV_CODE` a code for glasses),
  `TELLURION_TEST_DRAW_HIDDEN=1` (terminals keep drawing, and the sidebar keeps refreshing, in a window nobody can see) and
  `TELLURION_DEMO_BACKGROUND=1` (the copy stays behind the user's work: see the next point). They're read through `TestHooks.swift` and exist only
  in builds made with the `TELLURION_TEST_HOOKS` flag: Debug, and ReleaseLocal as built
  above. `release.sh` builds without it and checks that the shipped app has none of them.
- The one way to run a test copy while the maintainer uses the Mac: a Debug or ReleaseLocal build
  with a bundle id that starts with `com.steventsvik.ghostty-extreme.` and ends in `.test`,
  ad-hoc signed, with its program started directly. Not `open`, the Finder or Xcode's Run, which
  bring an app to the front before it can say no:

  ```sh
  lsappinfo info -only pid "$(lsappinfo front)"   # before, during and after: never the copy's
  env -i HOME=$HOME USER=$USER PATH=/usr/bin:/bin:/usr/sbin:/sbin TELLURION_TEST_HOME=<empty folder> \
    TELLURION_DEMO_BACKGROUND=1 TELLURION_TEST_DRAW_HIDDEN=1 TELLURION_TEST_LOG=<file> TELLURION_DEMO=<script> \
    <copy>.app/Contents/MacOS/ghostty --window-save-state=never & echo $!
  ```

  With `TELLURION_DEMO_BACKGROUND=1` (`StayBehind.swift`) nothing brings the copy forward or gives
  it the keyboard, and its windows are clear and let the pointer through, so look at it with the
  scripts' `shot`, `snap` and `snapshot`, not with a picture of the screen. It has no key window
  (the board script's `keys` does nothing), no full screen, and a modal question is cancelled. If
  the front app is ever the copy, kill it by its pid and report it. The app's unit tests take the
  switch as `TEST_RUNNER_TELLURION_DEMO_BACKGROUND=1`; UI tests always take the screen.
- Always set `TELLURION_TEST_HOME=<empty folder>` on a test copy: it moves
  `~/.ghostty-extreme` (boards, prompts, hooks) there. It works in every build, the release
  included. Without it, or with one that leads to the real folder, the app refuses to host its
  tests, and a Debug or ReleaseLocal build refuses to start if its bundle id goes on from the
  installed app's (as a test copy's must), if a test switch is set, or outside an Applications
  folder (`DataHome.swift`, exit code 78). A release build is only refused for hosting tests: a
  test copy made from one needs the variable all the more. `zig build test`, `zig build run`, the
  Xcode scheme and the test plan set one (an optimized `zig build run` still shares the installed
  app's preferences). Find the app's files through `AgentTools.root`, never by joining the home
  folder and the name. Setting `HOME` alone does nothing,
  since an app's `NSHomeDirectory()` ignores it, and the copy would then write into the
  maintainer's boards. The copy's preferences are its own bundle id's domain:
  `defaults write com.steventsvik.ghostty-extreme.test ExtremeEdition board` picks its edition.

## Performance rules

The sidebar and chrome are in every tab's window, so small costs multiply.

- No SwiftUI `repeatForever` animations and no continuous `TimelineView`s in the
  chrome: each one re-lays out the whole window every frame. Endless motion uses Core
  Animation (`TellurionMotion.swift`, `TellurionFilm.swift`), capped at `Motion.chromeRate`.
- Gate any remaining timeline on `@Environment(\.tellurionMotion)` (false while the
  window or tab is off screen).
- Glows get a `shadowPath`. Hidden pages and windows do no work.
- Measure before and after: `ps -M -p <pid>` (main thread), `/usr/bin/sample`, `footprint`.
- `python3 ratchets.py` (in CI) holds the line on the first rule, on shadows without a path
  and on Swift files over 800 lines: the cases that exist are listed per file in
  `ratchets-baseline.json`, a new one fails, and a fixed one must be taken out with
  `--update`. Don't raise a count to get past it; `--accept` is for a case you can defend
  in the commit message.

## Security

- Agent and localhost events are terminal escape sequences signed with a per-launch
  token (`EventToken.swift`). Any new event must be verified the same way.
- What agents ask of the app with the `tellurion` command (`AgentControl.swift`) is a fixed
  list: start a task or session in their own project, list and read that project's sessions,
  leave a note, ask the user to pick an answer, (a standing agent's run or chat only) add a line
  to its own memory, and (a standing agent's chat only) propose an automation of its own, which
  does nothing until the user approves it in the app (`AutomationProposal.swift`). Never add a
  request that answers a permission prompt, changes flight rules or budgets, schedules or switches
  on anything by itself, or reaches outside the caller's project.
- A scheduled task's prompt is the user's own: written by them, or proposed by an agent and
  approved by them with the exact text in front of them. Text from GitHub (an issue's title, a commit
  message) is added as one flattened line marked as information, issue tasks need a label,
  and whatever goes to `gh` is checked first (`ScheduledGitHub`). Keep all three.
- The Linear key lives in the Keychain and is sent only to `api.linear.app`, to read the
  issues assigned to the user. Never log it, write it to a file, or hand it to an agent.
- A project's `.tellurion/worktree.json` comes with the repository and may be hostile: its
  paths never leave the repository, and its `setup` command runs only after the user allowed
  that exact command (`ProjectSetupApprovals`). Never run it, or anything else from the file, unasked.
- The editor's web view only loads its own `ghostty-editor://` pages.
- Board web tiles may load any http(s) site, sandboxed (`BoardWebTile.swift`): their own website
  data store, no script message handlers, downloads refused, new windows kept in the tile,
  camera and microphone denied. Keep it that way; never add a bridge into the app there.
- The Backend view runs providers' own CLIs, read-only, and never reads credentials or
  env values (names only).
- Never commit paths into the maintainer's home folder, tokens or personal data;
  `release.sh` checks for these, and GitHub push protection is on.
