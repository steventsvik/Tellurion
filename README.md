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
  <a href="#watch-your-agents-work-live">Live agents</a> ·
  <a href="#features">Features</a> ·
  <a href="#how-it-compares">Compare</a> ·
  <a href="#install">Install</a> ·
  <a href="#keyboard-shortcuts">Shortcuts</a> ·
  <a href="#security-and-privacy">Security</a> ·
  <a href="#boards">Boards</a>
</p>

https://github.com/user-attachments/assets/554ad950-4dfc-410e-9ba8-ca028d778a12

<p align="center"><sub>Real app, demo projects, some clips sped up. <a href="https://steventsvik.github.io/Tellurion/#film">Watch it in full HD</a>.</sub></p>

<p align="center">
  <b>Lately:</b> <a href="#security-test-your-own-app">security tests of your own app</a> with a model on your Mac,
  <a href="#standing-agents">standing agents</a> you can chat with, an <a href="#inbox">Inbox</a> for GitHub and Linear, and
  <a href="#scheduled-tasks">scheduled tasks</a>. <a href="CHANGELOG.md">Everything that changed</a>.
</p>

**Tellurion is a macOS terminal for developers who run several AI coding agents,
like Claude Code, Codex, Gemini CLI and Copilot CLI, across several projects at once.** It's a fork of
[Ghostty](https://ghostty.org), the fast native terminal, that shows what every agent is
doing, live: the code it's writing as it writes it, where it is in your project, what part
of your backend it touches, and when it needs you. Agents share what they learn about each
project, hand work to each other, and leave their changes in a review inbox you can undo
from. Answer them from your phone, chat with models that run on your own Mac, and
security test the apps you build before someone else does.

Everything Ghostty does still works, and your Ghostty config works as-is. This fork tracks
official Ghostty releases and adds its features on top.

There's also a [board layout](#boards) if you'd rather see every terminal on one canvas.

> **Tellurion was called GhosttyEXTREME.** Same app, same features; if you have
> GhosttyEXTREME installed, Check for Updates… brings you to Tellurion.

> [!NOTE]
> Unofficial fork. Not affiliated with or endorsed by the Ghostty project.

```sh
curl -fsSL https://raw.githubusercontent.com/steventsvik/Tellurion/custom/install.sh | bash
```

<sub>Apple silicon, macOS 13 or newer. Free and open source (MIT). No account, no telemetry.</sub>

<br>

## Watch your agents work, live

Run Claude Code, Codex, Gemini CLI, Copilot CLI or another agent in a tab, the way you
already do. Tellurion follows each one as it works.

<p align="center">
  <img src="images/readme/main-window.webp" alt="Tellurion with a live Claude Code agent: the agent sidebar, the terminal, the code editor typing in the agent's edit, and the code map tracing its path" width="100%">
</p>

| As the agent… | …you see |
|---|---|
| **starts a task** | Its card in the sidebar shows the task, a working spinner and a timer, and the corners of its terminal breathe. A snapshot of your project is saved, so the turn can be undone. |
| **reads a file** | The editor opens that file at the lines it read, and the file lights up cyan on the code map. |
| **edits a file** | The change types itself into the editor with the lines highlighted, the file turns orange on the map, and the turn's diff count goes up. |
| **thinks or replies** | The agent panel shows its thinking, messages and every tool call as a timeline, sub-agents included. |
| **touches your backend** | The Worker, database or bucket that code belongs to lights up in the Backend view. |
| **starts a dev server** | The server moves into its own tab and keeps running after the agent is done. |
| **needs you** | Its card turns amber with **Allow** and **Deny** buttons and jumps to the top of the command palette and Mission Control. You get a notification you can answer from, and a Dock badge. |
| **finishes** | Its changes land in Review with the full diff. Not what you wanted? **Undo last turn** puts your files back. |

Nine agents report live status: **Claude Code** and **Codex**, plus **GitHub Copilot CLI,
Droid, Gemini CLI, Antigravity (agy), Kiro CLI, Cursor CLI and OpenCode**. The welcome window
connects Claude Code and Codex in one click, and **Check Setup** offers **Connect** for each
of the others it finds on your Mac. Each hook only observes: it never approves, blocks or
changes anything, and any settings file it touches is backed up first (symlinked dotfiles
stay symlinks). Copilot, Droid, Gemini and OpenCode also report permission prompts; Kiro,
Antigravity and Cursor show Working and Done.

Amp, Goose, Hermes, Aider, Crush, Qwen Code, Kimi and Mistral Vibe are recognized by name
and logo when you start them.

<br>

## Features

<table>
<tr>
<td width="33%" valign="top"><b><a href="#security-test-your-own-app">Security tests</a></b><br><sub>Attack your own app, get proof, have an agent fix it</sub></td>
<td width="33%" valign="top"><b><a href="#standing-agents">Standing agents</a></b><br><sub>Agents with a name, a purpose, a memory and a chat</sub></td>
<td width="33%" valign="top"><b><a href="#inbox">Inbox</a></b><br><sub>GitHub and Linear issues, one click from an agent</sub></td>
</tr>
<tr>
<td valign="top"><b><a href="#scheduled-tasks">Scheduled tasks</a></b><br><sub>Start an agent by the clock, or from GitHub</sub></td>
<td valign="top"><b><a href="#agents-that-work-together">Agents together</a></b><br><sub>They start tasks, message each other and ask you</sub></td>
<td valign="top"><b><a href="#journal">Journal</a></b><br><sub>One record of everything that happened</sub></td>
</tr>
<tr>
<td width="33%" valign="top"><b><a href="#every-agent-at-a-glance">Agent sidebar</a></b><br><sub>Live status for every agent in every tab</sub></td>
<td width="33%" valign="top"><b><a href="#mission-control">Mission Control</a></b><br><sub>Every agent in every window on one screen</sub></td>
<td width="33%" valign="top"><b><a href="#a-code-editor-that-follows-the-agent">Code editor</a></b><br><sub>Opens what the agent reads and animates its edits</sub></td>
</tr>
<tr>
<td valign="top"><b><a href="#your-terminal-on-your-phone">Phone</a></b><br><sub>Every tab on your phone, answer agents from anywhere</sub></td>
<td valign="top"><b><a href="#local-models">Local models</a></b><br><sub>Chat with a model on your own Mac, offline</sub></td>
<td valign="top"><b><a href="#layout">Layout</a></b><br><sub>Drag the window's panels where you want them</sub></td>
</tr>
<tr>
<td valign="top"><b><a href="#code-map">Code map</a></b><br><sub>Your project as a map of what the agent touched</sub></td>
<td valign="top"><b><a href="#project-memory">Project memory</a></b><br><sub>What Claude Code and Codex know, shared between them</sub></td>
<td valign="top"><b><a href="#hand-off">Hand off</a></b><br><sub>Pass a pane's work to Claude or Codex, with the diff</sub></td>
</tr>
<tr>
<td valign="top"><b><a href="#review-changes">Review changes</a></b><br><sub>An inbox for each agent's diff, with line comments</sub></td>
<td valign="top"><b><a href="#undo-an-agents-turn">Undo a turn</a></b><br><sub>A snapshot before every turn, restored in one click</sub></td>
<td valign="top"><b><a href="#review-loops">Review loops</a></b><br><sub>One agent reviews another, round after round</sub></td>
</tr>
<tr>
<td valign="top"><b><a href="#see-your-backend">Backend view</a></b><br><sub>Cloudflare, Supabase, Vercel and more, with live status</sub></td>
<td valign="top"><b><a href="#database">Database view</a></b><br><sub>Tables, columns and relations from your schema</sub></td>
<td valign="top"><b><a href="#visual-fix">Visual Fix</a></b><br><sub>Click an element in your app, say what to change</sub></td>
</tr>
<tr>
<td valign="top"><b><a href="#localhost-sessions">Localhost sessions</a></b><br><sub>Dev servers that outlive the agent that started them</sub></td>
<td valign="top"><b><a href="#ports">Ports</a></b><br><sub>What's listening, and who holds a busy port</sub></td>
<td valign="top"><b><a href="#git-panel">Git panel</a></b><br><sub>Pull request and checks, plus jj, GitButler and Graphite</sub></td>
</tr>
<tr>
<td valign="top"><b><a href="#isolated-sessions">Isolated sessions</a></b><br><sub>Throwaway Docker containers with only your project</sub></td>
<td valign="top"><b><a href="#agent-races">Agent races</a></b><br><sub>Several agents, one task, keep the best result</sub></td>
<td valign="top"><b><a href="#background-processes">Background processes</a></b><br><sub>Find and close what's been left running</sub></td>
</tr>
<tr>
<td valign="top"><b><a href="#command-history">Command history</a></b><br><sub>Every command as a block, with one-click fixes</sub></td>
<td valign="top"><b><a href="#agent-activity">Agent activity</a></b><br><sub>Time, prompts, changes and tokens per day and project</sub></td>
<td valign="top"><b><a href="#setup-settings-and-updates">Setup and settings</a></b><br><sub>One-click setup, Check Setup, signed updates</sub></td>
</tr>
<tr>
<td valign="top"><b><a href="#environment">Environment</a></b><br><sub>Tool versions, containers and local models</sub></td>
<td valign="top"><b><a href="#skills">Skills</a></b><br><sub>Every agent's skills, kept up to date, and what's trending</sub></td>
<td valign="top"><b><a href="#design">Design</a></b><br><sub>Twenty templates, your own colors, and a logo you draw</sub></td>
</tr>
<tr>
<td valign="top"><b><a href="#orchestrator">Orchestrator</a></b><br><sub>One lead agent runs a project's agents for you</sub></td>
<td valign="top"><b><a href="#flight-rules">Flight rules</a></b><br><sub>Your own rules for what any agent may do</sub></td>
<td valign="top"><b><a href="#night-shift">Night shift</a></b><br><sub>A list of tasks, worked through while you're away</sub></td>
</tr>
<tr>
<td valign="top"><b><a href="#budgets">Budgets</a></b><br><sub>A spending cap per agent, paused when it's reached</sub></td>
<td valign="top"><b><a href="#conflict-radar">Conflict radar</a></b><br><sub>Know when two agents change the same file</sub></td>
<td valign="top"><b><a href="#done-means-verified">Verified</a></b><br><sub>Your project's check runs when an agent says it's done</sub></td>
</tr>
<tr>
<td valign="top"><b><a href="#search-sessions">Search sessions</a></b><br><sub>Find any past conversation and pick it up again</sub></td>
<td valign="top"><b><a href="#glasses">Glasses</a></b><br><sub>Your agents on smart glasses, answered by voice</sub></td>
<td valign="top"><b><a href="#model-lab">Model lab</a></b><br><sub>Teach an open model your own examples, or train one from nothing, on your Mac</sub></td>
</tr>
<tr>
<td valign="top"><b><a href="#boards">Boards</a></b><br><sub>Prefer a canvas? Every terminal as a tile instead</sub></td>
<td valign="top"></td>
<td valign="top"></td>
</tr>
</table>

<br>

### Security test your own app

<p align="center">
  <img src="images/readme/finding.webp" alt="A finding in a demo store: the orders endpoint returns another customer's order, with the request and evidence, and Confirm, Dismiss and Retest" width="90%">
</p>

The Pentest page runs [ARTEX](https://github.com/BaaRai/ARTEX), an open-source platform whose planner
and workers test a target and report what they find. Only test what you own or have written permission to test.

- **You set the scope:** the target, what else is in scope and what isn't. ARTEX may reach that and nothing else, and a scope it refuses stops the launch.
- **A model on your Mac, or on Venice.** Pick one to plan and another to do the work. With local models in Ollama that can call tools, a test costs nothing. ARTEX never gets your Venice key.
- **Behind a login:** up to four test accounts, and it checks whether one can read what belongs to another.
- **Your rules go with the test:** what's forbidden, the request rate, documents about the target, and a recorded browser session (HAR) to start from. Rules guide the model; the scope is what's enforced.
- **Proof, not guesses:** each finding comes with the request and response behind it. **Confirm**, **Dismiss** or **Retest** it.
- **Then fix it.** Export what you confirmed as Markdown, have Claude Code or Codex read the report and fix it with a regression test, and approve the change in [Review](#review-changes). Tellurion never sends a report anywhere.
- **Off until you turn it on** in **Settings → Features**. It needs Docker, and the first start builds ARTEX's images, which takes a while.

<p align="center">
  <img src="images/readme/fix-approve.webp" alt="Review Changes: both files of the fix approved, with the new regression tests" width="90%">
</p>

### Standing agents

<p align="center">
  <img src="images/readme/standing-agents.webp" alt="The Agents page: Scout, which watches CI and keeps tests green, with Chat, Run Now and its schedule" width="90%">
</p>

- **An agent with a job:** a name, a purpose in your words, a schedule, and a memory of its earlier runs. Purpose and memory are plain files you can edit.
- **Chat with it in the window:** write to it, attach files, and open any turn to see each file it read and command it ran. You choose how much it may do.
- **Start from a template:** code reviewer, bug investigator, security checker, CI watcher, issue triager, dependency keeper and more.
- **It proposes, you approve:** ask for something on a schedule and it shows when it would run and exactly what it would be told.
- **Bring the ones you have:** Claude Code subagents, OpenCode agents and Hermes.

### Scheduled tasks

Start an agent with a prompt you wrote: at a time of day on the weekdays you choose, every few hours, when a GitHub issue gets a label you name, or when a GitHub Actions run fails on a branch. Each run is an ordinary session in its own tab, by default on its own branch, under your flight rules and budgets. Tasks run while Tellurion is open.

### Inbox

<p align="center">
  <img src="images/readme/inbox.webp" alt="The Inbox with demo issues: Start Task and Review buttons beside each" width="80%">
</p>

- **Three lists:** **Needs you** (issues assigned to you, reviews asked of you), **Mine** (your pull requests and their checks) and **All open**.
- **Start Task** puts an agent on an issue, on a branch and worktree named for it. **Review** has one read a pull request and tell you what it found, without posting. **Fix Checks** has one repair a failing pull request, and stops before pushing.
- **GitHub and Linear:** GitHub is read through your own `gh`. The Linear key stays in your Keychain and goes only to Linear.

### Agents that work together

From a Tellurion terminal, an agent can start another (`tellurion task create`), read or message a session (`tellurion session`), leave you a note, and ask you a question with answers to pick (`tellurion ask`). You allow it per project. Agents stay inside their own project, can't answer a permission prompt, and can't change your rules or budgets.

### Journal

One record across every project of what each agent was asked and when it finished, what standing agents did, and the notes and answers in between. Read it by day, search it, or brief an agent from it. It's written on your Mac, by no model, into plain files.

### Every agent, at a glance

<p align="center">
  <img src="images/readme/allow.png" alt="The sidebar with three projects: Claude Code waiting for permission to run its tests, with Allow and Deny on its card, while Claude Code and Codex work in the other two" width="80%">
</p>

A vertical sidebar (⌃⌘S) lists every tab with its folder, git branch and uncommitted
changes. Tabs can be pinned, colored and renamed, and hovering one shows a card with more
detail.

- **Live status:** working, waiting for permission, waiting for input, done or failed. Each
  card shows the task, how long the agent has been at it and its last action.
- **Answer without switching:** **Allow** and **Deny** right on the card, in Mission Control
  and in the notification. Keys are only sent when the agent's prompt is actually on screen.
- **Project groups:** tabs whose agents share a repository are grouped together, with a live
  summary ("2 working · 1 waiting") and a warning when two agents edit the same file.
- **Agents act out their mood.** Their sprite reads, types, runs commands and thinks, hops
  when it needs you and sparkles when it's done. The sigil glows amber while one waits and
  flares gold when one finishes.
- **Alerts:** when an agent waits on you in a pane you aren't looking at, you get a
  notification (click it to jump there) and a count on the Dock icon.
- **Usage meters** for your Claude and ChatGPT plans (5-hour and weekly windows), with
  graphs. Click the panel to switch between percentages and when each limit resets.

<p align="center">
  <img src="images/readme/sidebar.png" alt="The sidebar: three projects with their agents, a live localhost card for acme-shop, the Visual Fix request it just finished, and the usage meters for Claude and ChatGPT" width="40%">
</p>

### Mission Control

<p align="center">
  <img src="images/readme/mission-control.webp" alt="Mission Control: Codex and two Claude Code agents in three projects, each with its task, last action and terminal" width="100%">
</p>

⌃⌘M shows every agent (or every pane) in every window as a live card: status, task, last
action, time in that state and the last lines of its terminal. Agents waiting on you come
first. Click a card to jump to it, or hand its work off from there.

The **command palette** (⌘P) puts waiting agents at the top too, so you can answer one in
two keystrokes. It also starts new sessions and opens every tool.

<br>

### Orchestrator

One command for a project's agents, from the sidebar. Your own Claude Code (or Codex) splits the work, sends each agent its part, reads what they answer and hands out the next steps until the command is done, its turn limit is reached, or you stop it.

- **In the sidebar:** the Orchestrator section shows the goal and where it's at ("Turn 3 of 12 · 2 working", or who is waiting on you) and takes a command. The window button, or ⌃⌘O, opens it in full: the wired agents, everything it said and did, and its settings.
- **It starts with the agents you have:** every agent already running in the project is wired to it, and agents that start later join by themselves. Wired panes wear a small link.
- **Wire anything else by hand:** **Wire…** lists every other pane by project (plain terminals, agents elsewhere), or use **Wire to orchestrator** in a pane's ⋮ menu. An agent you unwire stays out until you wire it back.
- **New agents open as tabs** in the project's folder, with a short name (Ada, Otto…), and you stay in the tab you're in.
- **It only messages agents.** A wired terminal with no agent is never typed into, and permission prompts still come to you. When an agent's project check fails, the orchestrator hears about it and can send it back to fix it.
- **It survives a quit:** each command is written down as it's worked on. After quitting, an update or a crash the orchestrator comes back with its log, and **Carry On** picks the run up where it stopped, with the lead agent told where every agent stands now. After an update's restart it carries on by itself.
- **Plan first:** with **Show me the plan first** on in its controls, a command starts with a plan you can edit: reword, reassign, reorder, remove or add steps. Nothing is sent to an agent until you approve it.
- **Timeline:** a run turn by turn: what was decided, who was sent what, how long the lead agent thought, what that cost, and what each agent used on the work. Earlier runs are kept for a month to read back.
- **Controls:** the button with the engine's name at the top of its window sets what it thinks with (Claude Code or Codex), on which model, and which agents it may start by itself: only Anthropic's, only OpenAI's, both, others you have installed, or none. Anything else it tries to start is refused. On a board the same choices are in the card's menu.
- One orchestrator per project. On a [board](#orchestrator-1) it's a card you wire terminals to instead.

### Your terminal on your phone

Open your Mac's address in your phone's browser and you get every terminal tab, grouped by
project, with agents that need you at the top.

- **Live and in color:** tap a tab to see its screen and type to it, with a key row (Esc,
  Tab, Ctrl, arrows, Ctrl-C) and **1 / 2 / 3 / Esc** buttons while an agent asks for
  permission. Typing arrives as keystrokes, so vim, shells and agents behave as on the Mac.
- **Feels like an app:** add it to your Home Screen; tabs slide in and out, swipe back to the
  list, and a banner says when another agent needs you.
- **Private by design:** it runs over your own Tailscale network, nothing goes through a
  server of ours, and Funnel is never turned on. Each phone pairs once with a QR code or a
  one-time code, and only devices on your own Tailscale account can connect.
- **Setting it up:** the Phone window walks through each Tailscale step with one button per
  step. A small phone in the corner of the terminal shows whether phone access is live.

<br>

### Glasses

With phone access on, Tellurion also runs on Even G2 glasses: your Mac's window through the lens.

- **Browse like the sidebar.** Your projects and their tabs down the left, grouped by project, with a short look at the chosen one on the right. Tap a project to fold it.
- **A tab takes the whole display.** Tap a tab and its terminal fills the lens, cleaned up for reading: what the agent said and did, without its input box and status bars. Swipe to read back; double-tap always goes back.
- **Answer where it's asked.** A permission prompt shows in the tab it belongs to, with the command: tap to allow, double-tap to deny, swipe to leave it for later.
- **An orchestrator screen per project:** status, goal, the team and what each agent is doing, its latest word and log, with Stop, Carry on, Wire all and Clear a tap away. Hold to give it a command.
- **Tools, in the Mac's order.** Mission Control, Review (send feedback by voice), Checks (run now), Budgets, Localhost, Ports, Usage, Activity, Conflicts, Worktrees and session search by voice have a page on the glasses; the rest open on your Mac for when you sit down.
- **Hold to talk from anywhere.** What you say is turned into text on your Mac and shown back to you. Nothing is sent, and nothing on the Mac is changed, without a confirming tap.
- **Pair them in Phone → Glasses.** Scan the QR from the Even app (Even Hub → Scan QR) to try it. To keep it on the glasses' menu, build the app for your Mac's address with the command shown there and upload it to your own Even Hub account as a beta build; the glasses then ask to pair, and your Mac shows the same four digits to approve.
- **Private.** Everything goes over your own Tailscale network to your own Mac, and nothing the glasses hear leaves it. When your Mac is asleep or offline the glasses say so and reconnect by themselves. Turn it off in **Settings → Features → Glasses**.

### A code editor that follows the agent

Each tab has its own VS Code–style editor (Monaco, ⌃⌘E) on that tab's folder, in your
terminal theme.

- **Follow mode:** the editor opens each file the agent reads and animates its edits in as
  they happen. It follows even while closed, so opening it mid-task shows where the agent
  is right away.
- **Agent panel:** a timeline of the session: prompts, thinking, messages, tool calls and
  results, sub-agents included. With several sub-agents, the editor splits into a pane for
  each.
- **AI POV:** replay a session as if you were at the agent's keyboard: files opening, code
  being typed, commands running.

#### Code map

<p align="center">
  <img src="images/readme/code-map.png" alt="The code map: the project as a star map, with the agent's path and a file's blast radius" width="100%">
</p>

Your project as a star map. Folders are tinted by what they are: frontend, API, database,
tests, config. Files light up as the agent reads (cyan) and edits (orange) them.

- **Zoom levels:** **Overview** shows the project's areas and how much the agent did in
  each. **Files** shows every file. **Symbols** shows the functions and classes inside, with
  the ones changed this turn lit.
- **Details for anything you click:** what the agent did there, this turn's diff, the
  file's symbols, what imports it, and the backend pieces it uses.
- **Blast radius:** what imports the file is drawn on the map, with a warning when no
  test covers the change.

<br>

### Project memory

<p align="center">
  <img src="images/readme/memory.png" alt="The Project Memory window: Claude Code's saved notes for the project, Codex's memories and the instruction files" width="100%">
</p>

⌃⌘Y shows what Claude Code and Codex remember about the current project, in one window.

- **Claude Code's notes** can be read, edited and deleted. Deleting one removes it from
  `MEMORY.md` too.
- **Codex's memories** for the project are shown read-only, because Codex rewrites them
  itself.
- **Instruction files** (`CLAUDE.md`, `CLAUDE.local.md`, `AGENTS.md`) that the agents load
  every session can be edited in place. It never overwrites a file an agent changed while
  you were editing.

#### Shared between agents

<p align="center">
  <img src="images/readme/shared-memory.png" alt="A brand-new Codex session answering how to deploy and test the project from Claude Code's saved notes" width="100%">
</p>

A new Codex session starts with what Claude Code has learned about the project, and a new
Claude Code session with what Codex has learned, labelled as notes that may be out of date.
Above, a fresh Codex session answers "how do I deploy and test this project?" from Claude's
notes without opening a file. Nothing leaves your Mac, and you can turn it off in Settings.

<br>

### Hand off

<p align="center">
  <img src="images/readme/handoff.png" alt="The Hand Off window: what to do, who to send it to, what to include, and the message" width="100%">
</p>

Pass a pane's work to another Claude Code or Codex session: a new one in a split beside it,
or one that's already running.

- **What it carries:** the task, the recent conversation, exactly what the first agent
  changed (a diff since its first prompt), failed commands, and what the first agent
  remembers about the project. You can read and edit the message first.
- **What to do:** **Continue** picks up where the last agent stopped, **Review** checks the
  work without editing anything, and **Second opinion** weighs in on the approach.
- **Failed commands** can go straight to the agent already working on the project.

### Review loops

Pair an agent with a reviewer (⋮ → Start a review loop…). Each time the writer finishes a
turn, the reviewer gets its changes and answers APPROVED or CHANGES NEEDED, and its
findings go back to the writer, until it approves or a round limit. Every message waits for
your Send unless you turn on Send automatically, and nothing is ever typed into an agent
mid-turn or over your own typing.

### Done means verified

- **Give a project its check:** `npm test`, `swift build`, `make lint`, whatever proves the work. When an agent finishes a turn that changed files, Tellurion runs it in the project's root and the agent's card says **Checking…**, **Verified** or **Check failed** beside Done, in the sidebar and in Mission Control.
- **Only what you saved runs.** The command is set in the Checks window and kept in Tellurion's own folder; nothing in a repository can set or change it. Tellurion suggests commands it finds (package.json scripts, Makefile targets, Cargo, Swift packages, Go, pytest) as one-click fills, and nothing runs until you save.
- **Click a failed check for its log,** then **Send to agent** to queue the command, how it ended and its last 80 lines for the agent's next turn, or **Run again**.
- **Send failures back automatically** (per project, off by default) does that for you, at most three times in a row; your next prompt starts the count again.
- Open it from the tools panel, the command palette (**Checks**) or a card's menu (**Project check…**).

### Conflict radar

- **Two agents, one file:** when two agents change the same file in the same folder, both get an amber line on their sidebar card, in Mission Control and on their board tile: "2 files also edited by Otto".
- **See which files:** click the line for the list; click a file to open it. One notification the first time two agents meet on a file, and no repeats.
- **Tell Both Agents** sends each a one-line heads-up naming the files and the other agent, typed in once they're between turns. Only when you click it.
- **Knows what's apart:** agents in separate worktrees never conflict, and a file stops counting once it's committed or nobody has touched it for half an hour.
- **It only watches.** Nothing is blocked.

### Budgets

Give an agent session a cap, and Tellurion stops it there.

- **A cap per session:** dollars, tokens, or both. Dollars are what the session's usage would cost at API prices, the same API value the Activity window shows; on a subscription plan you aren't billed them.
- **Three places to set one:** a default for every new session, a default per project, and **Budget…** on an agent's own card, which wins over both.
- **A meter on the card:** "$1.20 of $5" in the sidebar, Mission Control and a board tile's title bar, with a note once it passes 80%.
- **At the cap** the agent is paused, frozen mid-turn like a board's Pause all, never killed, or Tellurion just tells you, if you'd rather. **Add $5** or **+50%** lets it carry on; **Remove budget** takes the cap off.
- **Venice and local models:** Venice sessions use Venice's own prices; a model on this Mac costs nothing, so only a token cap counts there.

### Flight rules

Your own rules for what an agent may do, written once and applied to Claude Code and Codex alike (the tools panel, or the command palette).

- **Written in plain words:** "Never push", "Never touch migrations", "Ask before publishing", "Allow npm test". Tellurion shows what it made of each one, the commands and files it will match, and you can correct that.
- **Three things a rule can do:** **Stop** the tool and tell the agent why, have the agent **ask first**, or **allow** it so the permission prompt never appears. The strictest rule that fits wins.
- **A Stop is hard to slip past:** it's found anywhere in a chain of commands, behind `sudo`, inside `sh -c`, `xargs` and `$(...)`, and a rule about a folder also stops a command that would change it.
- **An Allow is narrow:** it covers a command only when every part of it is something you allowed, with nothing substituted or sent to a file. `npm test && rm -rf ~` still asks.
- **Everywhere or one project:** a rule can be limited to a project folder. Rules live in Tellurion's own folder; nothing inside a repository can add or loosen one.
- **What the rules did:** the window lists each time a rule stopped, asked or allowed something, with the command and the agent.
- **What it isn't:** a sandbox. It catches an agent doing the wrong thing by habit; a command inside a script the agent writes and runs isn't seen. Codex can't be made to ask where it wouldn't by itself, and other agents don't let anything decide for them, so they aren't covered.

### Search sessions

One search box across every Claude Code and Codex session on this Mac (View → Search Sessions, or the command palette). It reads the session history the agents already keep; nothing is indexed and nothing leaves your Mac.

- **Find the line:** where an agent decided something, which session touched a file, what that command was. Results are grouped by session, newest first, with the matching lines marked **You**, **Agent**, **Ran** or **Edited**.
- **Narrow it down:** by agent, by project, by the last 7 or 30 days, and by what to search: prompts, agent messages, commands, edited files. Tool output is off until you turn it on.
- **A small search language:** words must all be on the same line, `"quoted words"` stay together, `-word` leaves lines out, and `file:Queue.swift` keeps to edits and commands on that file. All lowercase ignores case; one capital makes it exact.
- **Then act on it:** **Resume** the session in a new tab, reveal its transcript in Finder, or copy a snippet.

### Review changes

<p align="center">
  <img src="images/readme/review.webp" alt="Review Changes: turns from Codex and Claude Code in two projects, with Codex's new route shown as a diff" width="100%">
</p>

When an agent finishes working in a git repository, its changes land in an inbox (⌃⌘I).

- **Read the diff** file by file, and approve or undo each file.
- **Comment on lines** and send the comments back as the agent's next prompt.
- **Finish up:** commit, or open a pull request.

### Undo an agent's turn

<p align="center">
  <img src="images/readme/undo.png" alt="The restore dialog listing the file an undo will change, with Cancel and Restore" width="100%">
</p>

Every agent turn starts with a snapshot of your project. **Undo last turn** (or an earlier
one) from the tab's ⋮ menu, or **Restore to before this** on any of your prompts in the
agent timeline. It lists every file it will change and asks first, and your current files
are saved too, so the undo can be undone, and the review inbox updates to match. Snapshots are git objects only: no commits,
branches or stash entries, and your staged changes stay as they are. Folders that aren't
repositories work too.

In a [jj](https://jj-vcs.github.io/jj/) repository, the snapshot also remembers jj's own
state, so if the agent ran jj commands during the turn, **Restore with jj** puts jj's
history back along with the files.

<br>

### See your backend

<p align="center">
  <img src="images/readme/backend.png" alt="The Backend tab: frontend, compute, data and services, with live deploy status" width="100%">
</p>

The **Backend** tab in the code editor's agent panel shows what your project runs on,
worked out from its own files (`package.json`, `wrangler.jsonc`, `supabase/`, `.vercel/`,
Prisma, env variable names). It works offline and without logins.

- **Architecture:** frontend → compute → data → services, with a line only where your
  code really connects two pieces.
  - **Cloudflare Workers** show their environments, domains, cron schedules and every
    binding: D1, Hyperdrive, KV, R2, Queues, Durable Objects, service bindings, Workers AI
    and more.
  - **Supabase, Vercel, Prisma, Firebase,** and services like Stripe, OpenAI and Resend,
    show up too.
- **Live status** comes from each provider's own CLI (`wrangler`, `supabase`, `vercel`),
  using the logins you already have and only read-only commands. It shows deploys per
  environment, project health, migrations not applied yet, and commits newer than the
  last deploy.
- **Code links:** click any piece to see every file that uses it, and open the provider's
  dashboard or your live site.
- **Agent awareness:** when the agent edits something that belongs to a piece of your
  backend, that piece lights up.

#### Database

<p align="center">
  <img src="images/readme/database.png" alt="The Database view: tables, columns and relations" width="100%">
</p>

The **Database** view draws your schema: tables, columns and relations for Supabase,
Cloudflare D1, Postgres behind Hyperdrive (read from your migrations) and Prisma.

- **Click a table** to see its columns, what references it and where your code queries it.
- **Row-level security** is checked on every Postgres table.
- **Large schemas** can be searched, and unrelated tables fade back.

<br>

### Visual Fix

<p align="center">
  <img src="images/readme/visual-fix.png" alt="Visual Fix beside Claude Code: the shop's product grid picked in the running app, with &quot;Show an Add to cart button under each price&quot; typed in and ready to send to Claude Code" width="100%">
</p>

⌃⌘V previews your running dev server beside the terminal, at desktop, tablet or phone size.

- **Pick an element:** hover any element and click it, then say what should change.
- **What the agent gets:** the element's HTML and CSS selector, the component and source
  file that render it (React, Vue and Svelte), its computed styles, and a screenshot.
- **Where it goes:** the request goes to the agent working in that project, pinned to the
  element, and its card shows "Visual fix:" with what you asked for. When the change lands,
  the preview reloads where you were.

<p align="center">
  <img src="images/readme/visual-fix-done.png" alt="The same page after Claude Code made the change: an Add to cart button on every product, and the request marked done, page reloaded" width="100%">
</p>

<br>

### Local models

Chat with a model that runs on your Mac: nothing leaves it, and it works offline.

- **Every model you already have:** a Local models section in the sidebar lists models from
  Ollama, LM Studio, a llama.cpp or MLX server, and Apple's on-device model (no download
  needed on Macs with Apple Intelligence). Click one to open a chat below the one you're in.
- **A chat that stays out of the way:** replies stream in, a reasoning model shows a one-line
  "Thinking… 12s", and `/think`, `/clear` and `/exit` do what they say. Closing the chat
  frees the model's memory right away.
- **Find and download:** Tools → Local models lists the most popular models on Ollama in five
  sizes, Tiny to Huge, opens on the size that suits your Mac and marks the ones too big for
  it. A Hugging Face section adds the most downloaded models Ollama can run.
- **Codex on them.** Each Ollama or LM Studio model has **Open in Codex**: Codex with its usual
  tools and your own setup (config, `AGENTS.md`, skills, MCP servers, hooks, sessions) on a model
  that runs on your Mac, so nothing leaves it. Models that can't call tools say so. Codex is told
  the context the model is really served with, and the pane says if that's too small. The sidebar
  marks these panes **Local**, and their sessions come back on the same model after an update.
  **Search the web** is a separate switch for them, off by default: the one thing that would leave
  your Mac.
- **Small jobs on this Mac.** Turn on **Small jobs on this Mac** in Settings and the short texts Tellurion asks a model for, starting with **Suggest** for a commit message in Review, are written by a model on your Mac when one can. A job that doesn't fit, takes too long or comes back wrong goes on to Claude Code or Codex without you doing anything. Automatic never loads a big model by surprise.
- **From a terminal:** `tellurion local <model>`, and `tellurion local codex [-m <model>]
  [--provider ollama|lmstudio]`.

**Abliterated models on Venice, with Codex's tools.** Connect a [Venice](https://venice.ai/)
account with an API key in Tools → Local models, and its models are a click away, read live from
Venice: filter to Uncensored or Private, and see each one's privacy tier, context, price and
whether it can call tools. **Open in Codex** runs Codex on that model with your own setup: config,
`AGENTS.md`, skills, MCP servers, hooks and sessions all stay as they are, and its sandbox and
approvals still apply, since commands run on your Mac. **Chat** opens a plain chat. On a board, a
Venice model is an account in Accounts, so its tiles stay on it through restarts. It's billed to
your Venice account, not your ChatGPT plan. From a terminal, while Tellurion is running:
`tellurion venice codex [options]` and `tellurion local --provider venice <model>`.

What's different from a model on your Mac: your prompts, and what an agent reads while it works
(your code, and the output of its commands), go to Venice's servers. For models marked Private,
Venice and its partners say nothing is stored, which can't be verified from here. Models marked
Anonymized hide who you are, but their own provider sees what's sent and may store it, and
Tellurion warns each time you pick one. Compared with Codex on its own models: Venice serves
other models through a translation layer that drops reasoning between turns, so they think again
each turn, and its web search only works on some of them.

### Model lab

Teach an open model your own examples, or train a new one from nothing, on your Mac (the tools panel, or the command palette). Four steps, and nothing leaves the machine.

- **Pick a model.** The MLX models already on your Mac are listed, with a short list of small ones to download. Each says whether it fits this Mac's memory before you start.
- **See what's inside it.** The lab reads a model's own files, without loading its weights, and shows it top to bottom: the embedding, the layers (alike ones as one block, repeated), the output, with what each part does, its shapes and how many numbers it holds.
- **Give it examples.** Something a person might ask, and the answer you'd want. Add a file (JSON lines or a CSV), paste them, type them in, or use what you asked Claude Code in this project and what it answered. Repeats and over-long ones are left out, and a tenth is held back to check the model against.
- **Train.** Quick try, Balanced or Thorough work the numbers out from your examples; Your own sets each one, with a line on what it does. A chart shows the model's error falling step by step, with the time left, speed and memory. Pause, stop, or carry a stopped run on from its last checkpoint.
- **What the chart means is said in words:** that it learned well, barely moved, or has started to memorise your examples instead of learning from them.
- **Try it.** Ask the original model and the trained one the same thing and read the two answers side by side. **Chat in a Tab** opens a chat with the trained model; **Show Its Files** is the adapter, which any MLX tool can use with the same base model.
- **Its own Python.** Training runs on MLX, Apple's machine-learning library. The lab installs it into a Python of its own in Tellurion's folder (about 400 MB, a minute or two, once), so it can't disturb a Python you already use and is removed by deleting one folder.
- **Or start from nothing.** Under the model you pick, choose **Start from nothing**: the lab makes a new model with that model's design and none of what it knows, at the size you choose (Tiny, Small, Medium, or the model's own), and says how many numbers that is and whether it fits this Mac. It learns by reading: point it at text files or a whole folder, and add examples if it should answer questions. Pictures, archives and files that look like secrets are passed over. What comes out is a whole model in MLX's format, which joins the list so you can teach it or have it read more.
- **What to expect from a model made from nothing:** on a Mac it learns the language and style of what it reads. It won't answer like a model trained on the whole internet; for a model that's useful at a task, teaching an existing one is the way.
- **What it isn't:** a way to retrain a large model in full. Teaching adds a small adapter beside an existing model, and the model itself isn't changed. Apple silicon only.

### Localhost sessions

<p align="center">
  <img src="images/readme/localhost.png" alt="The Localhost manager: acme-shop's Next.js dev server, live on localhost:3000, with its CPU, memory and ports, and Open, Preview, Logs and Fix" width="100%">
</p>

When an agent starts a dev server (`npm run dev`, `vite`, `rails s`, `make dev`, …), an
SSH tunnel, `kubectl port-forward`, `ngrok` or `cloudflared`, it opens in its own tab
instead, so it keeps running after the agent is done. The agent is told the URL and how to
read the logs.

- **Sidebar cards:** each server gets a card with live status, its `localhost` URL,
  framework, uptime, restart and stop.
- **The Localhost manager** (⌃⌘L) groups servers by project and shows their CPU and memory.
  It previews pages in a built-in browser and finds dev servers running elsewhere on your
  Mac, with **Keep alive** to move one into its own tab.
- **Start one yourself** from **New → Localhost Server…**, which offers your
  `package.json` scripts.

<p align="center">
  <img src="images/readme/localhost-preview.png" alt="The built-in preview of the running shop at localhost:3000, opened from the Localhost manager" width="100%">
</p>

### Ports

The sidebar lists what's listening, which project it belongs to (Next.js, Vite, Django and
more get their own badge) and what started it. Open it in the browser or Visual Fix, jump
to its tab, or stop it. When a command fails because its port is taken ("EADDRINUSE",
"address already in use"), the sidebar names what holds the port and offers to stop it.

### Git panel

<table>
<tr>
<td width="50%" valign="top"><img src="images/readme/git-panel.png" alt="The Git panel for a branch: its pull request, branches, stashes and recent commits"></td>
<td width="50%" valign="top"><img src="images/readme/git-panel-jj.png" alt="The Git panel in a jj repository: the working-copy change with Describe and Commit, the changes around it, bookmarks and the operation log with Undo last and Restore"></td>
</tr>
</table>

Click a tab's branch for a panel with its pull request (title, review state and every
check, failing ones first, each linked to its log), branches (switch, filter, create),
stashes (stash, apply, pop, drop) and recent commits. Tabs show commits to push and pull
(↑2 ↓1) and the pull request's number and checks beside the branch. Pull requests come
from the GitHub CLI (`gh`) when it's installed and signed in.

The panel also speaks the tools people use instead of plain branches:

- **[jj (Jujutsu)](https://jj-vcs.github.io/jj/):** the change you're on (or its nearest
  bookmark) shows in the sidebar, and the panel shows the working-copy change with
  **Describe**, **Commit**, **New change** and **Squash**, the changes around it (edit one,
  start a new change on top, abandon), bookmarks with **Fetch** and **Push**, and the
  operation log, where **Undo last** or **Restore** reverses any jj command, an agent's
  included. Works with or without a git repository beside it.
- **[GitButler](https://gitbutler.com):** the sidebar names the branches it has applied
  instead of `gitbutler/workspace`, and the panel shows them side by side with their
  commits, push state and pull requests, plus GitButler's own **Commit** (to the branch you
  pick), **New branch**, **Push** and **Undo**.
- **[Graphite](https://graphite.dev):** in a repository set up with `gt init`, the panel
  shows the stack your branch is in, trunk to top, with each pull request and a "needs
  restack" marker. **Restack**, **Submit** and **Sync** run `gt` in a new tab.

<br>

### Isolated sessions

<p align="center">
  <img src="images/readme/docker.png" alt="An isolated Node.js session: the project is shared at /workspace and /Users doesn't exist inside the container" width="100%">
</p>

**+ New → Isolated Session (Docker)** opens Ubuntu 24.04, Python 3.13, Node 22, or a
sandboxed Claude Code or Codex in a throwaway container. Only the tab's folder is mounted,
at `/workspace`; your home folder is not, and the container is deleted when you exit.
Sandboxed agents keep their own login in a Docker volume, so your Mac's credentials are
never shared. Needs Docker Desktop, OrbStack or Colima; if Docker isn't running and Colima
is installed, it starts Colima and stops it again afterwards.

### Agent races

⌃⌘R gives the same task to several agents at once (Claude Code and Codex, or several of
one), each in its own git worktree so they can't touch each other's work or yours. Compare
their diffs side by side and apply the one you want.

- **A referee:** when the agents finish, the project's check runs in each copy, then your own Claude Code or Codex compares the entries and recommends one, with a line on what each does well and what's risky. The judge is never told whose entry is whose, and an entry whose check failed isn't in the running unless every one's did. You still press **Keep**; turn the judging off in the race's setup, or press **Judge** yourself.
- **A scoreboard that learns:** every time you keep one agent's work, that's a win for it. The race window shows each agent's track record (wins, win rate, median time to finish) for this project and everywhere, by kind of task (bug fix, new feature, refactor, tests, docs, UI, performance, config).
- **A suggestion when the record is clear:** "For bug fixes in this project, Codex has won 7 of 9. Race 2 Codex + 1 Claude Code?" It only appears after enough races, and never changes the lineup unless you press Use. **Race Scoreboard** (command palette) lists every decided race; the history keeps a short title and the numbers, not your prompts or the changes.

### Night shift

Hand over a list of tasks before you leave, and read what each came to when you're back (the tools panel, or the command palette).

- **A list, one task per line.** Each task gets its own agent in its own git worktree on its own branch, so nothing touches your files or another task's.
- **Several at once:** up to four tasks are worked on at the same time; the rest wait their turn.
- **Done means checked:** when an agent finishes, the project's check runs in its worktree. A failure goes back to the agent, twice at most; after that the task is marked as having a failing check.
- **Under a cap:** a dollar cap per task (at API prices) freezes an agent that reaches it, and the shift can stop starting new work after a total spend or a number of hours.
- **The right agent:** Claude Code, Codex, or whichever the race scoreboard says wins that kind of task in this project. An agent whose plan limit is used up is passed over, or the shift waits for the limit to reset.
- **Nobody is asked, nothing is answered for you:** agents are told to make the sensible choice and say which. One that stops at a permission prompt waits ten minutes, then its task is set aside as waiting for you and the next one starts. **Don't stop to ask** starts them so they don't prompt at all: Claude Code with its permission prompts skipped, Codex able to write only inside its worktree. Flight rules still stop what they forbid.
- **A stuck task doesn't hold the shift:** an agent that never starts (a sign-in or trust prompt), exits, or goes quiet for 45 minutes is given up on and the next task starts.
- **The Mac stays awake:** it's kept from going to sleep by itself while a shift runs. Closing the lid still sleeps it.
- **Leftovers are committed, carefully:** what an agent leaves uncommitted is committed on its branch before the check runs, except files that look like secrets (`.env`, keys) or are over 10 MB, which stay in the worktree and are named in the report.
- **The morning report:** each task with its status, files and lines changed, the check's result, what it cost and how long it took, with **Show Changes**, **Open Tab** and **Merge**. Work is committed on the task's branch and never pushed or merged by itself; a merge with conflicts is taken back. The same report is saved as a Markdown file.
- **If Tellurion quits** mid-shift, the shift is marked as cut short and what was done stays in its worktrees.

### Background processes

<p align="center">
  <img src="images/readme/background.png" alt="The Background window: a Colima VM, a Postgres container, an idle Codex session and a log follower, each with a staleness rating, when it was last used, its memory, and Stop or Close" width="100%">
</p>

⌃⌘K finds everything left running: dev servers, Colima VMs and containers, agent sessions,
browser automation, databases, watchers, log followers and login services.

- **Last really used:** the last typing or output in its terminal, its agent transcript
  being written, a live connection to its port, or a busy container.
- **A staleness rating** (Active, Idle, Stale or Ready to close), with the reasons.
- **Cleanup in one click,** always with a confirmation first. Login services are never
  marked ready to close.

### Command history

Every command becomes a block with its output, exit code and duration (⌃⌘B). When one
fails, a chip offers **Fix with Claude** or **Fix with Codex**, or sends it to the agent
already working on the project, with the command and its output.

### Agent activity

⌃⌘A shows active time, prompts, files and lines changed, commands, test runs and tokens,
per day, hour, agent and project. It reads the session history Claude Code and Codex
already keep. **Resume** any recent session in a new tab, and **API value** shows what your
usage would cost at API prices.

### Environment

<p align="center">
  <img src="images/readme/environment.png" alt="The Environment window for a folder: node 22 and python 3.13 asked for by mise.toml but not installed, and the environment variables mise adds, names only" width="100%">
</p>

⌃⌘N (or Environment in the command palette) shows what's around your agents:

- **This Folder:** the tool versions the folder asks for (mise, asdf, `.nvmrc`,
  `.python-version` and friends), which aren't installed, when the terminal's own copy
  differs, and the environment variables mise and direnv add. Only their names are shown;
  values are never read. Install missing versions, trust a mise config, and allow or block
  an `.envrc` after seeing what it runs.
- **Containers:** everything Docker runs (Docker Desktop, OrbStack or Colima), grouped by
  Compose project, with CPU, memory and published ports, and **Start**, **Stop**,
  **Restart**, **Logs**, a shell inside, and **Remove**.
- **Local Models:** the models in Ollama and LM Studio, which are loaded and how much memory
  and GPU they take, with **Unload**, **Run**, **Pull** and **Remove**.

<p align="center">
  <img src="images/readme/local-models.png" alt="Local Models: Ollama running with three models, one loaded and using 885.7 MB, all on the GPU, with Unload, Run and Remove" width="100%">
</p>

### Skills

<p align="center">
  <img src="images/readme/skills.png" alt="The Skills window's Discover tab: trending skills from skills.sh with install counts, security reviews, and the agents and projects to install for" width="100%">
</p>

⌃⌘U shows every skill your agents have in one place: Claude Code, Codex, Cursor, Hermes,
the shared `~/.agents/skills` folder, Claude Code plugins, Claude.ai's synced skills and the
current project's own.

- **Updates:** skills installed with `npx skills` or cloned with git are checked against
  their source, with **Update** on each and **Update All**.
- **Discover:** what's trending, hot and most installed on [skills.sh](https://skills.sh),
  with search, install counts and security reviews. Official company skills can be hidden.
- **Install** for the agents you pick, in every project or just this one. It shows the
  exact command and runs it in a new tab.

### Setup, settings and updates

<p align="center">
  <img src="images/readme/shortcuts.png" alt="The shortcut overlay: every Tellurion and Ghostty shortcut" width="60%">
</p>

- **Welcome window:** on first launch it finds Claude Code, Codex and the tools the hooks
  need, connects your agents in one click (backing up each file it changes), lets you pick
  features, and runs a live test.
- **Check Setup** (Tellurion menu or ⌘P) checks the hooks, each agent's config, jq,
  the shell integration and notifications, with a fix button on each problem, and offers
  **Connect** for Copilot CLI, Droid, Gemini CLI, Antigravity, Kiro, Cursor CLI and OpenCode
  when it finds them.
  `tellurion doctor` runs the same checks in a terminal.
- **Settings** (⌘,) turns each feature on or off. A feature that's off has no menu item,
  shortcut, button or palette entry, and does no background work.
- **Every shortcut:** hold ⌃⌘ for a moment to see them all over the window.
- **Menu bar:** a Tellurion item shows a count when agents need you, in either edition, and
  lists every agent (waiting ones first), your boards, New Sketch, Launch Agents and New
  Board. Turn it off in Settings.
- **Updates** appear as a card at the top of the sidebar, checked shortly after launch and
  every hour. They're signed with this project's key (nothing else is accepted), and after
  the update your windows, tabs, splits, agent sessions and localhost servers come back.

### Layout

**Tools → Layout** shows your window as boxes: the tabs, the terminal, the code editor,
Visual Fix and command history. Drag a box to a new spot and the others slide aside; let go
and every window rearranges. Start from **Classic**, **Editor first**, **Tabs on the right**
or **Mirrored**; **Reset** goes back to Classic.

### Design

<p align="center">
  <img src="images/readme/design-templates.png" alt="The Design window: twenty template cards, each a small Tellurion window in that design's colors, with Tellurion marked in use" width="100%">
</p>

Tellurion ships in ink and bronze around whatever terminal colors you already use. **Design**
(Tools → Design, or "Design…" in the command palette) changes that, live.

- **Twenty templates,** each a vibe: Catppuccin Mocha and Latte, Dracula, Nord, Gruvbox dark
  and light, Tokyo Night, Rosé Pine and Dawn, Kanagawa, Everforest, Solarized, Synthwave,
  Matrix, Cyberpunk, Monokai Pro, GitHub Dark, Oxocarbon and Flexoki. Click one and the
  terminal's colors, the sidebar and panels, the window and the cursor change at once.
- **Customize:** keep your own terminal colors, pick any of Ghostty's built-in themes (with
  search), or set the background, text, cursor, selection and sixteen ANSI colors by hand.
  The chrome around the terminal follows those colors on its own, with an accent and an AI
  color of your choosing, or every chrome color set one by one. Then the font and size, the
  window's opacity, blur and padding, and the cursor's shape and blink.
- **Draw your own logo:** a 32×32 pixel editor with mirror painting, undo and starting
  shapes. Pixels are color roles, so the logo recolors with the design. It replaces the T in
  the new-tab splash and the tool windows, and can be the Dock icon while Tellurion runs.
- **Save it** under Templates → Yours. **Reset** returns to Tellurion as shipped.
- Your Ghostty config stays yours. The terminal's part of a design goes into
  `tellurion-design.ghostty` beside it, included by one `config-file` line; delete that line
  to stop using it.

<p align="center">
  <img src="images/readme/design-looks.png" alt="Four Tellurion windows in four templates: Catppuccin Mocha, Gruvbox, Nord and Rosé Pine Dawn" width="100%">
</p>

<p align="center">
  <img src="images/readme/design-customize.png" alt="Customize: the live preview and logo on the left; terminal colors from a theme list, the chrome's accent and AI colors, font, and window settings on the right" width="100%">
</p>

<p align="center">
  <img src="images/readme/design-logo.png" alt="The logo editor: a 32 by 32 pixel canvas with the Tellurion mark, color roles to paint with, mirror and eraser, and previews at three sizes plus the Dock icon" width="100%">
</p>

### Everything Ghostty already does

GPU-accelerated rendering, native tabs and splits, the quick terminal, hundreds of themes,
ligatures, shell integration, AppleScript and Shortcuts. Your Ghostty config works as-is.

<br>

## Boards

Prefer a canvas? Put your terminals on a board instead of in tabs. Pick **Board** in
**Settings → Edition**, or when you first open Tellurion. Classic is the default, and nothing
changes unless you switch.

<p align="center">
  <a href="images/readme/boards.mp4"><img src="images/readme/boards.gif" alt="A 54-second tour of Tellurion Boards: a board of twelve agent tiles in four projects, flying in to a tile and back out, answering a Claude Code permission prompt from the list, spawning a team from a preset, wiring agents to an orchestrator card, the Mission Map, a web tile, the Agent Map and a kanban card moving to Done" width="100%"></a>
</p>

<p align="center"><sub>Real app, demo projects. Claude Code and Codex are real; most of the background tiles are stand-ins. <a href="images/readme/boards.mp4">Watch it in higher quality</a>.</sub></p>

### Every terminal is a tile

- **A full terminal in each tile,** so Vim, full-screen apps and every agent work as they do
  in a tab. Drag a tile by its title bar, resize it from its corner; tiles snap into line
  with their neighbors (hold ⌘ not to snap).
- **Pan and zoom:** pinch, or hold ⌘ and scroll, to zoom; drag empty space to move around.
  ⌥⌘9 shows everything, ⌥⌘0 goes back to actual size, and double-clicking a title bar flies
  to that tile. Zooming never resizes a terminal, so agents aren't interrupted.
- **Switching moves your terminals:** pick Board with classic windows open and Tellurion
  offers to move them. Every tab and split becomes a tile, grouped by project, with agents
  still running. **Keep Windows** leaves them where they are.
- **Tiles in one project share a color,** with a tinted area labelled with its name.
  **Arrange by project** tidies the whole board (⌘Z puts it back).
- **Tools at the edges:** Select, Agent, Group, Terminal, Text, Pen, Eraser, Web and Image on
  the left, each with a single key; Layers, Tasks, files and changes, and review loops on the
  right. Right-click empty board for a ring of quick actions.
- **Saved as you go:** tiles, where you were looking and the window come back when Tellurion
  starts, and Claude Code and Codex pick up their last conversation. The **Boards** list in
  the sidebar switches between boards; the one you leave keeps running.

### See who needs you

<p align="center">
  <img src="images/readme/board-board.webp" alt="A board of twelve agent tiles in four colored project groups, zoomed out, with the agent list beside it and one agent waiting for permission" width="100%">
</p>

- **Every tile's edge shows its agent's status:** it breathes while the agent works and
  pulses when it needs you. Zoomed out, each tile shows its agent and status in big type.
- **The list beside the board** puts agents that need you first, with **Allow** and
  **Deny** on the row. Click a row to fly to its tile.
- **Agent names:** agent tiles get short names (Ada, Otto, Cy…) so you can tell them apart
  and @mention them. Every title bar has **Restart** and **Duplicate**.
- **Everywhere else too:** notifications, the menu bar item, your phone and the command
  palette all include agents on boards.

### Groups and presets

<p align="center">
  <img src="images/readme/board-team.webp" alt="Four agents just started from the Ship a feature preset: two Claude Code and two Codex tiles in a new group" width="100%">
</p>

- **The Group composer** (the bar's **Group** chip): a name, a role, up to 12 agent slots, a
  folder, one first task for all of them, and **Skip permission prompts** (off unless you
  turn it on; those tiles wear a red **No prompts** badge). **Spawn** starts them as a grid.
- **Presets:** save a setup and start it again from the **Presets** chip, which has a few
  ready-made ones. **Spawn 4** starts four of your default agent in one click.
- **Groups have roles** (Frontend, Backend, Testers, Reviewers, Design, Docs, Security,
  General), each framed in its color with how many tiles are working. Collapse a group into a
  list; its agents keep running. Its header menu messages, pauses, tidies or closes them all.
- **Talk to a group:** type **@** in the bar and pick a group to message every tile in it.

- **A worktree per agent:** the Group composer and the orchestrator composer can give every agent its own copy of the repository on its own new branch (`tellurion/<group>/<agent>`), so they can't overwrite each other. It's on by itself for two or more agents in a git repository with a commit; uncommitted changes aren't copied. **Worktrees** (a group's menu, or the command palette) lists them: open the folder, see what the agent changed, or remove it. Removing always asks first and never throws away unmerged work unless that's the button you press.

### Orchestrator

<p align="center">
  <img src="images/readme/board-orchestrator.webp" alt="An orchestrator card wiring a group of two agents, with a glowing wire running down to the group" width="100%">
</p>

A card that runs a group of agents for you.

- **Wire it up:** tap **Connect** and click terminals, or a group's **Click to wire group**
  pill. Glowing wires show what's connected, with a dot running along each wire while that
  agent works.
- **Give it a command:** your own Claude Code (or Codex) splits the work, sends each agent its
  part, reads what they answer when they finish, and hands out the next steps until it's
  done, up to a turn limit you set. **@name** sends straight to one agent, and it can start
  new agents too ("start two reviewers").
- **It only messages agents.** A wired terminal with no agent running is never typed into,
  and permission prompts still come to you.

### Mission Map

<p align="center">
  <img src="images/readme/board-mission-map.webp" alt="Mission Map: an orchestrator and the command bar on the left, a group in the middle, nine agents on the right with their status, and one agent selected" width="100%">
</p>

Who runs whom on a board: orchestrators, the groups they (or you) run, and every agent, joined
by wires (dashed for agents you reach only with @). Filter by status (Working, Needs you,
Idle, Done), search, hover to follow a node's wires, and select anything to see how long it's
been in its state, go there, pause it or stop it.

### The board's agent

A bar at the bottom of every board takes plain requests, typed or spoken (hold Space):
"start three Claude agents, one per kanban card", "sketch the backend: API, queue, Postgres".
It starts agents and terminals, adds notes, checklists, kanban boards and diagrams, hands
cards to agents, groups tiles and zooms to what you ask for.

It runs your own Claude Code (or Codex) with no tools of its own, so all it can do is
arrange the board. Closing tiles, typing into an agent that's already running and running a
command wait for you to confirm, and ⌘Z undoes what it added. ⌘L jumps to it.

### Agent Map

<p align="center">
  <img src="images/readme/board-agent-map.webp" alt="The Agent Map of a project: files as blocks grouped by folder, with two agent dots and the trails of files they visited" width="80%">
</p>

Boards have an Agent Map instead of the code editor: the project's files as a map, grouped by
folder, with every agent working in the project as a dot that moves to the file it's reading
or changing, trailing the files it came through. Files it changed stay in its color for a
while. Hover a file to see who touched it, click an agent to go to its terminal. ⌃⌘M, or
**Show on Agent Map** from a tile's menu.

### Web tiles

<p align="center">
  <img src="images/readme/board-web-tiles.webp" alt="A web tile laid out at iPhone 14 Pro size showing a local shop page, above the dev server terminal it comes from" width="80%">
</p>

A browser on the board, next to the agents building the page: tabs, back and forward, an
address bar that also searches, and a start page listing the localhost servers running now.
Size it to a real screen (24", 27" or 32" 4K) or a phone (iPhone SE to Galaxy S8+) and the
page lays out at that size; **{}** opens Web Inspector. Web tiles keep their cookies and
storage apart, get no bridge into Tellurion, and refuse downloads.

### Notes, checklists and kanban

<p align="center">
  <img src="images/readme/board-kanban.webp" alt="A kanban board with Backlog, To Do, In Progress and Done columns, one card just moved to Done" width="80%">
</p>

Add them from the **+** menu or by right-clicking the board. Hand a checklist item or a kanban
card to an agent on the board, or to a new Claude Code or Codex tile: the card moves to In
Progress while the agent works and to Done when it finishes. Kanban boards have Backlog, To Do,
In Progress and Done, with due dates and priorities.

- **Drag a card onto an agent:** drop a kanban card on any agent's tile and it becomes that agent's task. Right-click a card or a checklist item and pick **Send to** for an agent on the board or a new Claude Code or Codex agent.
- **Cards follow their agent:** a sent card moves to In Progress and wears a small status: queued, working, needs you, checking…, check failed, done or failed, with the agent's name. Click it to jump to that tile. It moves to Done when its agent finishes the turn; if the project has a check, only once the check passes.
- **Run the To Do column:** from a kanban's menu, pick an agent and how many at once (1–6). Agents start beside the kanban and each takes the next card from the top when it's free. **Stop the Queue** ends it; agents finish what they have.

### Sketches, diagrams and documents

- **Sketches:** a scratchpad tile with pen, boxes, decision diamonds, databases and arrows
  that stay attached when you move things. Drop or paste pictures, or bring one in from your
  iPhone with Continuity Camera. **Send to Agent** hands the sketch, with what you want
  built, to an agent on the board or a new Claude Code or Codex tile.
- **Diagrams:** have your Claude Code or Codex draw one of a project (architecture, user
  flow, data flow, components, request lifecycle or anything you describe), hand-drawn and
  fully editable.
- **Documents:** a project overview, onboarding guide, architecture, API reference or
  security overview, written from the project. It only reads the project; documents stay in
  Tellurion's folder, not your repo, and export as Markdown or PDF.
- **Draw on the board itself** with the pen, in 8 colors and 5 widths, and name areas with
  big labels.

### Accounts, projects and more

- **Accounts:** use more than one Claude Code or Codex sign-in, choose which one new tiles
  use, and restart a tile's agent on another. Tellurion only points the agent at each
  account's folder and never reads sign-in details.
- **Projects and Home:** a board's top bar shows its project, the project's other boards as
  tabs (with how many agents need you on each) and when your usage limit resets. **Home**
  lists every project with its boards.
- **Pause all** freezes every tile's agent and everything it started, mid-turn, so they stop
  using CPU and tokens; **Resume all** carries on where they left off.
- **Media tiles:** drop video or music on the board to play it in a tile. They pause when the
  window is hidden.
- **Shortcuts, Spotlight and Siri:** Open Board, New Board, Launch Agents on a Board, New
  Sketch and Arrange Board by Project. "Launch agents in Tellurion" works from Siri.
- **Settings → Features** switches off Web tiles, drawing, Documents, Diagrams, Accounts,
  Mission Map and Media tiles; a feature that's off leaves the palettes and menus.

The full list is in the [1.8.0 notes](CHANGELOG.md#180).

<br>

## Light on your Mac

All of the sidebar's animations run in Core Animation, so the app does almost no work per
frame. Anything you can't see pauses: background tabs, hidden and minimized windows. With
six agents working at once, Tellurion uses about **1–3% CPU** (measured on an
Apple silicon MacBook).

## Security and privacy

- **Nothing leaves your Mac unless you ask.** There's no account of ours, telemetry or server.
  What goes elsewhere is what your agents send through their own sign-ins, and what a feature
  you turned on sends to the service you chose for it: chats and Codex sessions on a Venice
  account you connected, web searches (to Exa, or to a SearXNG of your own), downloads of
  local models, the skills directory when you browse it, web pages you open in a board, and
  your phone over your own Tailscale network if you set that up. The app also checks this
  project's releases on GitHub for updates.
- **Agent activity stays in files on your Mac.** Tracking and shared memory read the files
  Claude Code and Codex already write, and Tellurion keeps its own record of each session's
  activity (prompts, tool calls) in `~/.ghostty-extreme/`, readable only by you and removed
  after two weeks without use.
- **Your Venice key stays in the keychain.** It isn't in any terminal's environment, command line
  or file. Agents and chats reach Venice through a small server inside the app, on 127.0.0.1 with a
  token made each launch, which only passes on model requests and the model list. It leaves out
  the folder paths and install id Codex attaches to each request's metadata; the working folder
  Codex tells its model about is still part of the prompt. A program running as you could read that
  token and use your account while Tellurion runs, but it can't learn the key or reach anything
  else the key can do. Disconnect removes the key and stops the server.
- **Only your own hooks can talk to it.** Agent status arrives as terminal escape
  sequences, which any printed text could imitate. Each launch creates a secret that only
  its own terminals and hooks know, and events without it are ignored.
- **The Backend view never stores credentials.** It runs your providers' own CLIs with
  their existing logins, read-only commands only. It reads only the *names* of your env
  variables, never their values, and so does the Environment window.
- **Agent hooks only observe,** with one exception. They report status and never approve or
  block what an agent does. The exception is localhost sessions: a command that starts a known
  dev server inside the project is changed to start it in a localhost session instead (switch
  Localhost off in Settings → Features to stop that). Any agent settings file is backed up
  before it's changed.
- **The editor stays local.** It can only show its own pages, and Visual Fix only talks
  to your local dev server.

<details>
<summary><b>Every file Tellurion writes outside itself, and how to undo each</b></summary>

<br>

Nothing below happens on its own: each file is only touched when you click the button that
names it (the welcome window's **Set up**, **Check Setup → Connect**, Tools → Design).
Before a file you already had is rewritten, a copy is made beside it as
`<name>.ghostty-extreme-backup-<date>`, a new one every time, so the previous version is
always one rename away.

| What | Where | Undo |
|---|---|---|
| Tellurion's own folder: the hooks and the `localhost` and `tellurion` commands (`agent-hooks/`, `bin/`), boards, sketches, documents, designs, presets, localhost session records, review snapshots, Codex tracking, the board agent's images and the feature flags the hooks read | `~/.ghostty-extreme/` | Remove the hooks first (Settings → Agents → **Remove…**, so no agent still points at them), then delete the folder |
| Venice, once connected: the API key in your login keychain, and in Tellurion's folder the server's address and token (`venice-proxy.json`, owner-only) and Codex's list of Venice models (`venice/`). Codex's own files aren't changed | Keychain, `~/.ghostty-extreme/` | **Disconnect** in Tools → Local models removes the key and the address; `venice/` can be deleted |
| Claude Code hooks: entries whose command ends in `agent-hook.sh claude <event>` | `~/.claude/settings.json` | Settings → Agents → **Remove…** takes out only those entries. Or delete them yourself, or put a backup back |
| Codex hooks: entries whose command ends in `agent-hook.sh codex <event>` | `~/.codex/hooks.json` | Same |
| Shell integration: a comment and a `source` line at the end | `~/.zshrc` | **Remove…** deletes those two lines, even if you re-spaced them, and tells you if it finds a line it didn't write. Or delete them yourself |
| Other agents, each connected from **Check Setup → Connect**: Copilot CLI `~/.copilot/hooks/ghostty-extreme.json`, Kiro `~/.kiro/hooks/ghostty-extreme.json`, Goose `~/.agents/plugins/tellurion/hooks/hooks.json`, OpenCode `~/.config/opencode/plugins/ghostty-extreme.js` and Amp `~/.config/amp/plugins/tellurion.ts` are files of Tellurion's own; Droid `~/.factory/settings.json` (or `hooks.json`), Gemini CLI `~/.gemini/settings.json`, Antigravity `~/.gemini/config/hooks.json`, Cursor CLI `~/.cursor/hooks.json`, Qwen Code `~/.qwen/settings.json`, Kimi Code `~/.kimi-code/config.toml` and Mistral Vibe `~/.vibe/hooks.toml` get entries running `agent-event.py` | the agent's own settings | **Check Setup → Disconnect** (or **Remove…** for all at once) deletes the files that are Tellurion's and takes only its entries out of the shared ones |
| Design: the look you build in Tools → Design, as a Ghostty config fragment plus a marker comment and a `config-file = ?tellurion-design.ghostty` line in your Ghostty config | `tellurion-design.ghostty` next to your Ghostty config (`~/.config/ghostty/` or `~/Library/Application Support/com.mitchellh.ghostty/`) | Delete the two lines from your config and the fragment file |
| Claude Code's memory notes, only when you edit or delete a note in the Memory view | `~/.claude/projects/<project>/memory/` | They're Claude Code's own files; edit them back or delete them |
| Preferences, paired phones, Docker session files, Supabase probe caches, and the web tiles' cookies and cache | `~/Library/Preferences/com.steventsvik.ghostty-extreme.plist`, `~/Library/Application Support/GhosttyEXTREME/`, `~/Library/WebKit/com.steventsvik.ghostty-extreme/` | `defaults delete com.steventsvik.ghostty-extreme` and delete the folders |

Everything else the app reads (agents' session logs, your Ghostty config, git repositories)
is read only. The `ghostty-extreme` names are from the app's earlier name and stay so that
existing setups keep working.

</details>

<br>

## How it compares

Tellurion is for watching and steering the CLI agents you already use. If you want a
terminal or editor with its own built-in AI, Warp or Zed may suit you better.

| | Tellurion | [Ghostty](https://ghostty.org) | [cmux](https://github.com/manaflow-ai/cmux) | [Warp](https://www.warp.dev) | [Zed](https://zed.dev) |
|---|---|---|---|---|---|
| **What it is** | Ghostty fork for running coding agents | Fast native terminal | Ghostty-based terminal for agents | Terminal with built-in agents | Code editor with an agent panel |
| **Runs Claude Code, Codex & co. unchanged** | ✓ | ✓ | ✓ | ✓ | ✓ in its terminal; also via ACP |
| **Status of every agent at a glance** | Sidebar card or board tile per agent | — | Pane rings, tab highlights, sidebar notification text | Tab status and notifications (Claude Code, Codex, OpenCode via plugins) | For agents in its panel |
| **Answer a permission prompt without switching** | Sidebar, board list, Mission Control, notification or phone | — | — | Notifies you; answering elsewhere not documented | For agents in its panel |
| **See the code as the agent writes it** | Editor follows the CLI agent live | — | — | Code review panel for the agent's diff | Follows agents in its panel |
| **Map of what the agent touched** | Code map with blast radius | — | — | — | — |
| **Undo an agent's turn** | ✓ | — | — | Not documented for CLI agents | Checkpoints in its agent panel |
| **Backend view** (Cloudflare, Supabase, Vercel) | ✓ | — | — | — | — |
| **Point at your running app, send it to the agent** | Visual Fix | — | Browser that agents can drive | — | — |
| **Open source** | MIT | MIT | Client GPL-3.0; server BSL | Client AGPL/MIT; AI and cloud proprietary | GPL-3.0 |
| **Platforms** | macOS (Apple silicon) | macOS, Linux | macOS | macOS, Linux, Windows | macOS, Linux, Windows |

**Where others are ahead:** Warp and Zed run on Linux and Windows and come with their own
AI. cmux has SSH workspaces and a browser your agents can control, and its sidebar also
shows PR status and listening ports. Ghostty is the lean original that all of this is built
on. Tellurion is macOS-only, Apple silicon only, and maintained by one person.

<sub>Compared from each project's public docs on October 7, 2026. Corrections welcome.</sub>

<br>

## Install

Apple silicon Macs, macOS 13 or newer. In Terminal:

```sh
curl -fsSL https://raw.githubusercontent.com/steventsvik/Tellurion/custom/install.sh | bash
```

It downloads the [latest release](https://github.com/steventsvik/Tellurion/releases/latest),
checks it against the release's SHA-256 checksums and puts **Tellurion.app** in
`/Applications`. Then it opens: the welcome window connects Claude Code and Codex in one
click and runs a live test.

**Updates** arrive in the app: Tellurion checks for new releases and installs them when
you say so (Tellurion → Check for Updates…). They're signed, and the app only accepts
updates signed by this project.

<details>
<summary>Installing by hand instead</summary>

<br>

Download `Tellurion-<version>-macos-arm64.zip` from the
[latest release](https://github.com/steventsvik/Tellurion/releases/latest), unzip it and
move **Tellurion.app** to `/Applications`. It's signed with a Developer ID and notarized by
Apple, so it opens like any other download.

</details>

Your existing Ghostty configuration works as-is.

## Keyboard shortcuts

Hold ⌃⌘ for a moment to see them all over the window.

| Shortcut | |
|---|---|
| ⌘P | Command palette: agents waiting on you, new sessions, every tool |
| ⌘, | Settings (Ghostty's config file is under Tellurion → Edit Config File…) |
| ⌃⌘S | Show or hide the sidebar |
| ⌃⌘M | Mission Control |
| ⌃⌘O | Orchestrator |
| ⌃⌘E | Code editor |
| ⌃⌘Y | Project memory |
| ⌃⌘V | Visual Fix |
| ⌃⌘L | Localhost sessions |
| ⌃⌘I | Review changes |
| ⌃⌘R | Race agents |
| ⌃⌘K | Background |
| ⌃⌘B | Command history |
| ⌃⌘A | Agent activity |
| ⌃⌘U | Skills |
| ⌃⌘N | Environment |
| ⌃⌘/ | Every shortcut |

On a board:

| Shortcut | |
|---|---|
| ⌥⌘9 | Show every tile |
| ⌥⌘0 | Actual size |
| ⌘L | Ask the board |
| ⌃⌘M | Agent Map (in place of Mission Control) |
| V A G T X P E W I | Select, Agent, Group, Terminal, Text, Pen, Eraser, Web, Image (when you're not typing in a terminal) |
| F | Show everything |

<br>

## Agent status setup

<details>
<summary><b>Connect Claude Code, Codex and your shell by hand</b></summary>

<br>

The welcome window and **Check Setup** do all of this for you. The steps below are what
they do.

Tellurion sets `GHOSTTY_EXTREME_AGENT_EVENTS=1` in its terminals. The hook
scripts in `agent-hooks/` do nothing anywhere else.

```sh
./agent-hooks/install.sh
```

This copies the hooks to `~/.ghostty-extreme/agent-hooks/` and the `localhost` command
to `~/.ghostty-extreme/bin/`. Point your agents there rather than at the repo: macOS
privacy protection can block terminal processes from reading `~/Desktop` or
`~/Documents`, which silently breaks the hooks.

**Shell detection.** Add this to `~/.zshrc`:

```sh
[[ -n "$GHOSTTY_EXTREME_AGENT_EVENTS" ]] && source ~/.ghostty-extreme/agent-hooks/ghostty-extreme.zsh
```

**Claude Code.** In `~/.claude/settings.json`, run
`~/.ghostty-extreme/agent-hooks/agent-hook.sh claude <event>` for these hooks:

| Hook | Event |
|---|---|
| `SessionStart` | `session_start` |
| `UserPromptSubmit` | `prompt_submit` |
| `PostToolUse` | `tool_complete` |
| `PermissionRequest` | `permission_request` |
| `Notification` | `notification` |
| `Stop` | `stop` |
| `StopFailure` | `stop_failure` |
| `SessionEnd` | `session_end` |
| `PreToolUse` (matcher `Bash`) | `pre_tool_use` (moves dev servers into localhost sessions) |

```json
{ "type": "command", "command": "~/.ghostty-extreme/agent-hooks/agent-hook.sh claude stop" }
```

**Codex.** Run `python3 agent-hooks/install-codex.py`. It registers Codex's hooks without
touching Claude's settings or saved hook approvals, and backs up the config first.
Restart Codex and approve the new registrations through its normal hook review.

**Other agents.** Copilot CLI, Droid, Gemini CLI, Antigravity, Kiro, Cursor CLI and
OpenCode are connected from **Check Setup → Connect**. Each gets a small hook
(`agent-event.py`; for OpenCode, a plugin in `~/.config/opencode/plugins/`) in that agent's
own settings.

**Claude usage meter** (optional). Have your Claude Code status line script save
`rate_limits` to `~/.claude/ghostty-extreme/claude-usage.json` as
`{"updated": <unix time>, "rate_limits": <rate_limits>}`.

</details>

## Build from source

<details>
<summary><b>Requirements and build steps</b></summary>

<br>

- macOS 13 or newer (developed and tested on macOS 26, Apple silicon)
- Xcode 26 or newer
- Zig 0.17: `brew install zig`
- `jq` for the agent hooks: `brew install jq`

```sh
git clone https://github.com/steventsvik/Tellurion.git
cd Tellurion
/opt/homebrew/opt/zig/bin/zig build -Doptimize=ReleaseFast -Dxcframework-target=native
ditto macos/build/ReleaseLocal/Ghostty.app /Applications/Tellurion.app
```

If the repo is in an iCloud-synced folder (like Desktop or Documents), codesign fails on
iCloud's extended attributes. Point `macos/build` at a folder outside iCloud first.

`./update-ghostty.sh` merges the newest official Ghostty release into a new branch off
`dev` (it needs an `upstream` remote pointing at `ghostty-org/ghostty`), for you to build,
test and open as a pull request. `--check` only reports whether a new release exists.

</details>

## License

MIT, see [LICENSE](LICENSE), the same license as Ghostty
([LICENSE-GHOSTTY](LICENSE-GHOSTTY)). Releases up to 2.1.0 were published under
AGPL-3.0 and stay under it. Full credits and trademark notes are in
[NOTICE.md](NOTICE.md).

For Ghostty itself (configuration, themes, keybindings), see the
[Ghostty documentation](https://ghostty.org/docs).
