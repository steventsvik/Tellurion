# Notices

Tellurion (formerly GhosttyEXTREME) is an unofficial fork of Ghostty. It is not
affiliated with or endorsed by the Ghostty project, Warp, or any of the companies
whose products are named below. "Ghostty" and the Ghostty icon are trademarks of
the Ghostty project; Tellurion uses neither as its name or icon, and mentions
Ghostty only to credit it and to describe compatibility.

## License

Tellurion is distributed under the MIT License (see [LICENSE](LICENSE)), the same
license as Ghostty. Releases up to and including 2.1.0 were published under the GNU
Affero General Public License v3.0 and stay under it.

## Third-party code and assets

- **Ghostty** — Copyright (c) 2024 Mitchell Hashimoto, Ghostty contributors.
  MIT License, see [LICENSE-GHOSTTY](LICENSE-GHOSTTY). Everything outside the
  additions listed in the README is Ghostty's code.
- **Warp** (warpdotdev/warp) — credit for the idea. A vertical tabs sidebar with a
  hover card, status badges and agent detection, fed by Claude Code hooks, is how Warp
  does it, and Tellurion's was designed after it. The code here is Tellurion's own,
  written in Swift.
- **Agent logos** (`macos/Assets.xcassets/AgentLogos`) — each is its maker's own
  mark, shown only to identify the agent. Claude, GitHub Copilot, Cursor, Gemini and
  OpenCode are from Simple Icons (CC0-1.0); Goose is from block/goose (Apache-2.0), the
  OpenAI mark from openai/openai-cookbook (MIT) and Droid from Factory-AI/factory. The
  marks remain their owners' trademarks. Amp's lightning bolt is drawn for Tellurion.
- **proof-finder** (NousResearch/proof-finder) — MIT License. The proof tools'
  engine. Not included in Tellurion: `agent-hooks/proofs-mcp.py` downloads it at one
  pinned commit to `~/.ghostty-extreme/proofs/engine` the first time the tools are used.
- **Agent Reach** (Panniantong/Agent-Reach) — MIT License. Reads and searches platforms
  such as YouTube and GitHub for the web tool. Not included in Tellurion, and never
  installed by it: `agent-hooks/web-tool.py` uses the one you installed, if there is one.
- **MinerU** (opendatalab/MinerU) — MinerU Open Source License. Converts documents to
  Markdown for the web tool and ARTEX Pentest. Not included in Tellurion, and never
  installed by it: `agent-hooks/web-tool.py` runs the one you installed, on this Mac only.
- **Monaco Editor** (microsoft/monaco-editor) — MIT License. Vendored in
  `macos/EditorWeb/vs`.
- **Codicons** (microsoft/vscode-codicons) — CC BY 4.0 (icons), MIT (code).
  Vendored in `macos/EditorWeb/codicons`.
- **JetBrains Mono** — SIL Open Font License 1.1, see
  `macos/EditorWeb/fonts/LICENSE-JetBrainsMono.txt`.

## Trademarks

Ghostty, Warp, Claude, Claude Code, Codex, OpenAI, GitHub Copilot, Cursor,
Gemini, Amp, Goose, Droid, opencode and Hermes are trademarks of their
respective owners. Their names and logos appear only to identify which coding
agent a terminal pane is running.
