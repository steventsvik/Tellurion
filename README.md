<p align="center">
  <img src="images/readme/banner.png" alt="Tellurion: the macOS terminal built for coding agents" width="100%">
</p>

<h2 align="center">Run a team of coding agents without losing track of any of them</h2>

<p align="center">
  Tellurion is a free macOS terminal that shows what Claude Code, Codex and your other agents are doing, live,<br>
  and tells you the moment one needs you. Your agents, your plans, your Mac.
</p>

<h3 align="center"><a href="https://github.com/steventsvik/Tellurion/releases/latest">Download for macOS</a> &nbsp;·&nbsp; <a href="https://steventsvik.github.io/Tellurion/">Website</a> &nbsp;·&nbsp; <a href="https://steventsvik.github.io/Tellurion/guide/">Guide</a></h3>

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

https://github.com/user-attachments/assets/554ad950-4dfc-410e-9ba8-ca028d778a12

<p align="center"><sub>Real app, demo projects, some clips sped up. <a href="https://steventsvik.github.io/Tellurion/#film">Watch it in full HD</a>.</sub></p>

<p align="center">
  <a href="https://trendshift.io/repositories/282033"><img src="https://trendshift.io/api/badge/trendshift/repositories/282033/daily?language=Zig" alt="#1 Zig Repository Of The Day on Trendshift" width="250" height="55"></a>
  <a href="https://trendshift.io/repositories/282033"><img src="https://trendshift.io/api/badge/trendshift/repositories/282033/weekly?language=Zig" alt="#4 Zig Repository Of The Week on Trendshift" width="250" height="55"></a>
  <a href="https://trendshift.io/repositories/282033"><img src="https://trendshift.io/api/badge/trendshift/repositories/282033/monthly?language=Zig" alt="Zig Repository Of The Month on Trendshift" width="250" height="55"></a>
</p>

## Install

```sh
curl -fsSL https://raw.githubusercontent.com/steventsvik/Tellurion/custom/install.sh | bash
```

Then run `claude`, `codex` or any other agent in a tab, the way you already do. The welcome window
connects Claude Code and Codex in one click.

<sub>Apple silicon, macOS 13 or newer. Signed, notarized and checked against the release's checksums. <a href="https://steventsvik.github.io/Tellurion/guide/#install">Install by hand</a> · <a href="https://steventsvik.github.io/Tellurion/guide/#build-from-source">Build from source</a></sub>

## What you get

<table>
<tr>
<td width="40%" valign="middle">

### Know who needs you

Every agent in every project on one screen: what it's doing, for how long, and whether it's waiting on you. **Allow** or **Deny** from the sidebar, a notification or your phone.

[Mission Control →](https://steventsvik.github.io/Tellurion/guide/#mission-control)

</td>
<td width="60%">
  <a href="https://steventsvik.github.io/Tellurion/guide/#mission-control"><img src="images/readme/mission-control.webp" alt="Mission Control: Claude Code and Codex agents in several projects, each with its task, last action and terminal" width="100%"></a>
</td>
</tr>
<tr>
<td width="40%" valign="middle">

### Watch the code being written

The editor opens what your agent reads and types in its edits as they happen, while a live map shows where it is in your project and what it touched.

[The editor and code map →](https://steventsvik.github.io/Tellurion/guide/#a-code-editor-that-follows-the-agent)

</td>
<td width="60%">
  <a href="https://steventsvik.github.io/Tellurion/guide/#a-code-editor-that-follows-the-agent"><img src="images/readme/main-window.webp" alt="Tellurion with a live Claude Code agent: the sidebar, the terminal, the editor typing in the agent's edit, and the code map tracing its path" width="100%"></a>
</td>
</tr>
<tr>
<td width="40%" valign="middle">

### Review it, or take it back

Each agent's changes in a git repository land in one inbox. Comment on a line and it goes back to the agent, or commit and open the pull request. Don't like a turn? Undo it.

[Review and undo →](https://steventsvik.github.io/Tellurion/guide/#review-changes)

</td>
<td width="60%">
  <a href="https://steventsvik.github.io/Tellurion/guide/#review-changes"><img src="images/readme/review.webp" alt="Review Changes: turns from several agents, with one agent's changes shown as a diff" width="100%"></a>
</td>
</tr>
<tr>
<td width="40%" valign="middle">

### From issue to agent in one click

Your GitHub and Linear issues, with **Start Task** beside each. An agent gets to work on its own branch, and **Fix Checks** puts one on a failing pull request.

[The Inbox →](https://steventsvik.github.io/Tellurion/guide/#inbox)

</td>
<td width="60%">
  <a href="https://steventsvik.github.io/Tellurion/guide/#inbox"><img src="images/readme/inbox.webp" alt="The Inbox with demo issues: Start Task and Review buttons beside each" width="100%"></a>
</td>
</tr>
<tr>
<td width="40%" valign="middle">

### Attack your app before someone else does

Run a security test on what you build, with a model on your own Mac. See the request and evidence behind each finding, then have an agent fix it and add a regression test.

[Security tests →](https://steventsvik.github.io/Tellurion/guide/#security-test-your-own-app)

</td>
<td width="60%">
  <a href="https://steventsvik.github.io/Tellurion/guide/#security-test-your-own-app"><img src="images/readme/finding.webp" alt="A finding in a demo store: the orders endpoint returns another customer's order, with the request and evidence" width="100%"></a>
</td>
</tr>
</table>

**And when you want more:**

- **[Your terminal on your phone](https://steventsvik.github.io/Tellurion/guide/#your-terminal-on-your-phone):** every tab, live, over your own Tailscale network.
- **[Teams](https://steventsvik.github.io/Tellurion/guide/#orchestrator):** give a manager one command and it splits the work between its agents. Save a team, and open it again when you need it.
- **[Boards](https://steventsvik.github.io/Tellurion/guide/#board):** every terminal as a tile on a canvas, arranged in one click.
- **[Standing agents](https://steventsvik.github.io/Tellurion/guide/#standing-agents) and [scheduled tasks](https://steventsvik.github.io/Tellurion/guide/#scheduled-tasks):** agents with a job, started by the clock or by GitHub.
- **[Budgets](https://steventsvik.github.io/Tellurion/guide/#budgets) and [flight rules](https://steventsvik.github.io/Tellurion/guide/#flight-rules):** cap what an agent may spend, and write down what it may never do.
- **[Local models](https://steventsvik.github.io/Tellurion/guide/#local-models):** chat with a model on your Mac, or run Codex on one, offline.

[See everything in the guide →](https://steventsvik.github.io/Tellurion/guide/)

## Works with the agents you already use

**Claude Code · Codex · Gemini CLI · GitHub Copilot CLI · Cursor CLI · OpenCode · Droid · Amp · Goose ·
Qwen Code · Kimi · Kiro · Antigravity · Mistral Vibe**

They run unchanged, on your own accounts. Any other command-line tool runs too: underneath,
this is [Ghostty](https://ghostty.org), the fast native terminal, and your Ghostty config works as-is.

## Private, light and open source

- **No account, no telemetry, no server of ours.** Nothing leaves your Mac except what your agents and
  the features you turn on send, and a check for updates. [Exactly what it touches](https://steventsvik.github.io/Tellurion/guide/#security-and-privacy).
- **About 1–3% CPU with six agents working,** measured on an Apple silicon MacBook. It's a native app, and what you can't see pauses.
- **Free, under the MIT license.** [See how it compares](https://steventsvik.github.io/Tellurion/#compare),
  read the [changelog](CHANGELOG.md), or [contribute](CONTRIBUTING.md).

## License

MIT, see [LICENSE](LICENSE), the same license as Ghostty ([LICENSE-GHOSTTY](LICENSE-GHOSTTY)).
Releases up to 2.1.0 were published under AGPL-3.0 and stay under it. Credits and trademark notes
are in [NOTICE.md](NOTICE.md).

Tellurion, formerly GhosttyEXTREME, is an unofficial fork, not affiliated with or endorsed by the
Ghostty project.
