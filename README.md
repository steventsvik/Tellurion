<p align="center">
  <img src="images/readme/banner.png" alt="Tellurion: the macOS terminal built for coding agents" width="100%">
</p>

<p align="center">
  <a href="https://trendshift.io/repositories/282033"><img src="https://trendshift.io/api/badge/trendshift/repositories/282033/daily?language=Zig" alt="#1 Zig Repository Of The Day on Trendshift" width="250" height="55"></a>
  <a href="https://trendshift.io/repositories/282033"><img src="https://trendshift.io/api/badge/trendshift/repositories/282033/weekly?language=Zig" alt="#4 Zig Repository Of The Week on Trendshift" width="250" height="55"></a>
  <a href="https://trendshift.io/repositories/282033"><img src="https://trendshift.io/api/badge/trendshift/repositories/282033/monthly?language=Zig" alt="Zig Repository Of The Month on Trendshift" width="250" height="55"></a>
</p>

<p align="center">
  <a href="https://github.com/steventsvik/Tellurion/releases/latest"><img alt="Latest release" src="https://raw.githubusercontent.com/steventsvik/Tellurion/badges/release.svg"></a>
  <a href="https://github.com/steventsvik/Tellurion/stargazers"><img alt="GitHub stars" src="https://raw.githubusercontent.com/steventsvik/Tellurion/badges/stars.svg"></a>
  <a href="https://github.com/steventsvik/Tellurion/releases"><img alt="Total downloads" src="https://raw.githubusercontent.com/steventsvik/Tellurion/badges/downloads.svg"></a>
  <img alt="macOS 13+" src="https://raw.githubusercontent.com/steventsvik/Tellurion/badges/macos.svg">
  <img alt="Apple silicon" src="https://raw.githubusercontent.com/steventsvik/Tellurion/badges/arm64.svg">
  <a href="LICENSE"><img alt="License: MIT" src="https://raw.githubusercontent.com/steventsvik/Tellurion/badges/license.svg"></a>
  <a href="https://ghostty.org"><img alt="Based on Ghostty" src="https://raw.githubusercontent.com/steventsvik/Tellurion/badges/ghostty.svg"></a>
  <a href="https://github.com/steventsvik/Tellurion/actions/workflows/ci.yml"><img alt="CI" src="https://github.com/steventsvik/Tellurion/actions/workflows/ci.yml/badge.svg?branch=dev"></a>
</p>

<p align="center">
  <b><a href="https://github.com/steventsvik/Tellurion/releases/latest">Download</a></b> ·
  <b><a href="https://steventsvik.github.io/Tellurion/">Website</a></b> ·
  <b><a href="https://steventsvik.github.io/Tellurion/guide/">Guide</a></b> ·
  <a href="CHANGELOG.md">Changelog</a>
</p>

https://github.com/user-attachments/assets/554ad950-4dfc-410e-9ba8-ca028d778a12

<p align="center"><sub>Real app, demo projects, some clips sped up. <a href="https://steventsvik.github.io/Tellurion/#film">Watch it in full HD</a>.</sub></p>

**Tellurion is a macOS terminal for developers who run several AI coding agents,
like Claude Code, Codex, Gemini CLI and Copilot CLI, across several projects at once.** It's a
fork of [Ghostty](https://ghostty.org), the fast native terminal, that shows what every agent
is doing, live: the code it's writing, where it is in your project, and when it needs you.
Everything Ghostty does still works, and your Ghostty config works as-is.

## Install

```sh
curl -fsSL https://raw.githubusercontent.com/steventsvik/Tellurion/custom/install.sh | bash
```

Apple silicon, macOS 13 or newer. It checks the download against the release's checksums, puts
**Tellurion.app** in `/Applications` and opens it; the welcome window connects Claude Code and
Codex in one click. Updates arrive in the app. You can also
[install by hand](https://steventsvik.github.io/Tellurion/guide/#install) or [build from source](https://steventsvik.github.io/Tellurion/guide/#build-from-source).

## Top features

- **[Every agent at a glance](https://steventsvik.github.io/Tellurion/guide/#every-agent-at-a-glance).** A sidebar card for each agent shows
  its task and whether it's working, done or waiting on you, with **Allow** and **Deny** right there.
- **[An editor that follows the agent](https://steventsvik.github.io/Tellurion/guide/#a-code-editor-that-follows-the-agent).** It opens the
  files the agent reads and types in its edits as they happen, with a map of what it touched.
- **[Review and undo](https://steventsvik.github.io/Tellurion/guide/#review-changes).** Each turn lands in an inbox as a diff you can comment
  on, approve or commit. Not what you wanted? [Undo the turn](https://steventsvik.github.io/Tellurion/guide/#undo-an-agents-turn).
- **[Your terminal on your phone](https://steventsvik.github.io/Tellurion/guide/#your-terminal-on-your-phone).** Every tab, live, over your
  own Tailscale network, so you can answer an agent from anywhere.
- **[Security tests of your own app](https://steventsvik.github.io/Tellurion/guide/#security-test-your-own-app).** Test what you build with a
  model on your Mac, see the proof for each finding, and have an agent fix it.

There's much more in the **[guide](https://steventsvik.github.io/Tellurion/guide/)**: an orchestrator, standing agents and scheduled tasks,
GitHub and Linear issues, budgets and flight rules, local models, and
[every shortcut](https://steventsvik.github.io/Tellurion/guide/#keyboard-shortcuts).

## Privacy

Free and open source, with no account and no telemetry. Nothing leaves your Mac except what your
agents send and what a feature you turned on needs, plus a check for updates.
[What Tellurion reads, writes and sends](https://steventsvik.github.io/Tellurion/guide/#security-and-privacy).

## License

MIT, see [LICENSE](LICENSE), the same license as Ghostty ([LICENSE-GHOSTTY](LICENSE-GHOSTTY)).
Releases up to 2.1.0 were published under AGPL-3.0 and stay under it. Credits and trademark notes
are in [NOTICE.md](NOTICE.md), and [CONTRIBUTING.md](CONTRIBUTING.md) says how to help.

Tellurion, formerly GhosttyEXTREME, is an unofficial fork, not affiliated with or endorsed by the
Ghostty project.
