// What the glasses know about the Mac: built only from the server's messages and the
// connection's state. Every function here returns a new value and touches nothing else.

export function createModel() {
  return {
    /// "boot", "connecting", "pairing", "unpaired", "ok", "lost", "off" or "nomac".
    link: "boot",
    /// When the connection was lost, and a line about why it isn't paired.
    lostAt: 0,
    linkNote: "",
    pairCode: "",
    mac: "",
    agents: [],
    needs: 0,
    /// The Mac's clock minus this one's, in seconds, as of the last agents message.
    skew: 0,
    projects: [],
    /// The last text the Mac sent for a pane: { id, text, gone, src, before, more }.
    tail: null,
    /// Each pane's screen as last seen, by id, so going back to a tab isn't blank meanwhile.
    screens: {},
    /// The Tools row's numbers: usage, servers, review, checks, budgets, conflicts.
    tools: null,
    /// The page of the tool that's open: { id, title, note, voice, rows }.
    toolpage: null,
    /// Whether the Mac has listed its agents and its orchestrators yet.
    seen: { agents: false, orch: false },
  };
}

/// The connection changed.
export function withLink(model, state, now, extra = {}) {
  const next = { ...model, link: state, linkNote: extra.note ?? "", pairCode: extra.code ?? "" };
  if (extra.mac) next.mac = extra.mac;
  if (state === "lost" || state === "nomac") next.lostAt = model.link === state ? model.lostAt : now;
  return next;
}

/// A message from the server.
export function withMessage(model, message, now) {
  switch (message?.t) {
    case "agents": {
      const agents = Array.isArray(message.agents) ? message.agents.filter((a) => a && typeof a.id === "string") : [];
      const skew = typeof message.now === "number" ? message.now - now / 1000 : model.skew;
      return { ...model, agents, needs: Number(message.needs) || 0, skew, seen: { ...model.seen, agents: true } };
    }
    case "orch":
      return {
        ...model,
        projects: Array.isArray(message.projects) ? message.projects.filter((p) => p && typeof p.id === "string") : [],
        seen: { ...model.seen, orch: true },
      };
    case "tail": {
      const tail = {
        id: message.id, text: String(message.text ?? ""), gone: message.gone === true,
        src: message.src === "screen" ? "screen" : "answer", before: Number(message.before) || 0, more: message.more === true,
        // The agent's own last words, for when its screen is mostly furniture.
        ans: typeof message.ans === "string" ? message.ans : "",
      };
      if (tail.src !== "screen" || tail.before !== 0 || tail.gone) return { ...model, tail };
      // The newest few panes' screens are kept.
      const screens = { ...model.screens };
      delete screens[tail.id];
      screens[tail.id] = tail;
      const ids = Object.keys(screens);
      for (const old of ids.slice(0, Math.max(0, ids.length - KEPT_SCREENS))) delete screens[old];
      return { ...model, tail, screens };
    }
    case "tools":
      return { ...model, tools: message };
    case "toolpage":
      return typeof message.id === "string" ? { ...model, toolpage: message } : model;
    default:
      return model;
  }
}

const KEPT_SCREENS = 12;

/// Whether the glasses may type in a pane: one with an agent, or a plain terminal the Mac
/// marks as open to it (terminal control is switched on there).
export function canType(pane) {
  return isAgent(pane) || pane.shell === true;
}

/// Whether a pane has an agent in it. A Mac that doesn't say only lists agents.
export function isAgent(pane) {
  return pane.agent !== false;
}

export function needsYou(pane) {
  return isAgent(pane) && (pane.act === "permission" || pane.act === "input");
}

/// The agent's kind as the Mac's sidebar names it.
export function kindName(pane) {
  if (!isAgent(pane)) return "terminal";
  return pane.agentName || { claude: "Claude Code", codex: "Codex", hermes: "Hermes" }[pane.kind] || pane.kind || "agent";
}

export const OTHER = "other";

/// The panes by project, as the Mac's sidebar brackets them: projects in the order their
/// first pane comes, each with its orchestrator if the Mac lists one; a project that only
/// has an orchestrator after those; panes with no project folder yet last, under "Other".
export function groups(model) {
  const found = new Map();
  const loose = [];
  for (const pane of model.agents) {
    const project = pane.proj && typeof pane.proj.id === "string" && pane.proj.id ? pane.proj : null;
    if (!project) { loose.push(pane); continue; }
    if (!found.has(project.id)) found.set(project.id, { id: project.id, name: String(project.name ?? ""), path: String(project.path ?? ""), panes: [], orch: null });
    found.get(project.id).panes.push(pane);
  }
  for (const project of model.projects) {
    if (!found.has(project.id)) found.set(project.id, { id: project.id, name: String(project.name ?? ""), path: "", panes: [], orch: null });
    found.get(project.id).orch = project;
  }
  const list = [...found.values()];
  if (loose.length) list.push({ id: OTHER, name: "Other", path: "", panes: loose, orch: null });
  return list;
}

/// A plain terminal with a localhost server running in it, as the Mac says ("localhost:5173").
export function isServer(pane) {
  return !isAgent(pane) && typeof pane.srv === "string" && pane.srv !== "";
}

/// What isn't an agent is kept out of the agents' way, in two rows that open: the servers
/// and the plain terminals.
export const SECTIONS = [{ id: "servers", name: "Servers" }, { id: "terminals", name: "Terminals" }];
export const sectionOf = (pane) => (isAgent(pane) ? null : isServer(pane) ? "servers" : "terminals");
/// A section is shut until it's opened: this is what `open` holds for one that is.
export const openKey = (section) => "open:" + section;

/// An orchestrator worth a row of its own: one with a goal, a team, or a turn under way.
/// The others are reached from Tools.
export function orchestratorIsLive(project) {
  return Boolean(project && (project.running || project.goal || (project.members ?? []).length));
}

const rank = (pane) => (needsYou(pane) ? 0 : pane.act === "working" ? 1 : 2);

/// The home list, top to bottom: the agents (whoever needs you first, then the ones
/// working, then the rest, each in the Mac's order), the orchestrators at work, Servers and
/// Terminals as a row each with what's in them underneath once opened, and Tools last.
/// `open`: the keys of the sections that are open. `selected`: the chosen row's id; the
/// section it is in shows open whatever `open` says, so what's chosen is always a row.
export function sidebarRows(model, open = [], selected = null) {
  const rows = [];
  const agents = model.agents.filter(isAgent).map((pane, index) => ({ pane, index }));
  agents.sort((a, b) => rank(a.pane) - rank(b.pane) || a.index - b.index);
  for (const { pane } of agents) rows.push({ id: "p:" + pane.id, kind: "pane", pane });
  for (const group of groups(model)) {
    if (orchestratorIsLive(group.orch)) rows.push({ id: "o:" + group.id, kind: "orch", group, project: group.orch });
  }
  for (const section of SECTIONS) {
    const panes = model.agents.filter((pane) => sectionOf(pane) === section.id);
    if (!panes.length) continue;
    const folded = !open.includes(openKey(section.id)) && !panes.some((pane) => "p:" + pane.id === selected);
    rows.push({ id: "s:" + section.id, kind: "section", section: section.id, name: section.name, panes, folded });
    if (!folded) for (const pane of panes) rows.push({ id: "p:" + pane.id, kind: "pane", pane, inside: true });
  }
  rows.push({ id: "tools", kind: "tools" });
  return rows;
}

export function agentById(model, id) {
  return model.agents.find((agent) => agent.id === id) ?? null;
}

/// The permission prompts waiting, in the order the server lists them.
export function pendingPrompts(model) {
  return model.agents.filter((agent) => isAgent(agent) && agent.act === "permission" && typeof agent.prompt === "string" && agent.prompt);
}

/// Whether this very prompt is still the one the agent shows.
export function promptPending(model, id, prompt) {
  return pendingPrompts(model).some((agent) => agent.id === id && agent.prompt === prompt);
}

const WORDS = {
  permission: "needs permission", input: "needs input", failed: "failed", done: "done", working: "working", ready: "ready",
};

export function stateWords(agent) {
  if (!isAgent(agent)) return "terminal";
  return WORDS[agent.act] ?? "ready";
}

/// "45s" is noise at a glance: nothing under a minute, then "3m", "2h", "4d".
export function age(seconds) {
  if (!(seconds >= 60)) return "";
  if (seconds < 3600) return Math.floor(seconds / 60) + "m";
  if (seconds < 86400) return Math.floor(seconds / 3600) + "h";
  return Math.floor(seconds / 86400) + "d";
}

export function agentAge(model, agent, now) {
  return typeof agent.since === "number" ? age(now / 1000 + model.skew - agent.since) : "";
}

/// "2 need you · 3 working", or what else there is to say.
export function summary(model) {
  const working = model.agents.filter((agent) => isAgent(agent) && agent.act === "working").length;
  const parts = [];
  if (model.needs > 0) parts.push(model.needs === 1 ? "1 needs you" : model.needs + " need you");
  if (working > 0) parts.push(working + " working");
  if (parts.length) return parts.join(" · ");
  return model.agents.some(isAgent) ? "All quiet" : "No agents running";
}

/// The marks worth a word on an agent's line: a failed check, a budget, conflicts.
export function marks(agent) {
  const found = [];
  if (agent.check?.s === "failed") found.push("check failed");
  else if (agent.check?.s === "running") found.push("checking");
  if (agent.budget?.s === "paused") found.push("budget reached");
  else if (agent.budget?.s === "warning" || agent.budget?.s === "reached") found.push("budget " + Math.round((agent.budget.f || 0) * 100) + "%");
  if (agent.conflicts > 0) found.push(agent.conflicts === 1 ? "1 conflict" : agent.conflicts + " conflicts");
  return found;
}
