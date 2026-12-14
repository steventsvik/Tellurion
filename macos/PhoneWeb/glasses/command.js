// A command line out of what was said. Dictation writes for a reader: it capitalises the
// first word, ends with a full stop and has no way to say "-" or "/". This turns the words
// for those marks into the marks, so "git log dash dash oneline" is `git log --oneline`
// and "cd tilde slash projects" is `cd ~/projects`. Nothing here runs anything: the line
// it gives is shown on the glasses, and only a tap sends it.

/// Words that become a mark. `left`/`right`: whether the mark joins the word before/after it.
const MARKS = {
  dash: { mark: "-", right: true }, hyphen: { mark: "-", right: true }, minus: { mark: "-", right: true },
  dot: { mark: ".", left: true, right: true }, period: { mark: ".", left: true, right: true },
  slash: { mark: "/", left: true, right: true },
  underscore: { mark: "_", left: true, right: true },
  tilde: { mark: "~", right: true },
  equals: { mark: "=", left: true, right: true },
  colon: { mark: ":", left: true, right: true },
  star: { mark: "*" }, asterisk: { mark: "*" },
  pipe: { mark: "|" },
};

/// The longest line a spoken command can make.
export const COMMAND_LIMIT = 400;

/// The command line for what was heard, or "" when nothing is left of it.
export function commandLine(heard) {
  let text = String(heard ?? "").replace(/[\u0000-\u001f\u007f]+/g, " ").trim();
  // The full stop, question mark or comma dictation adds, not one that was asked for by name.
  text = text.replace(/([A-Za-z0-9)\]"'])[.?!]+$/, "$1").replace(/,(\s|$)/g, "$1");
  const words = text.split(/\s+/).filter(Boolean);
  if (!words.length) return "";
  // "Git status": a program's name is rarely capitalised, and dictation always does it.
  if (/^[A-Z][a-z]*$/.test(words[0])) words[0] = words[0].toLowerCase();
  let line = "";
  // Whether the next word joins what is already there.
  let glue = true;
  for (let at = 0; at < words.length; at += 1) {
    const found = MARKS[words[at].toLowerCase()];
    if (!found) {
      line += (glue ? "" : " ") + words[at];
      glue = false;
      continue;
    }
    // "dash dash" is one option's two dashes; "dot dot" is the folder above.
    const doubled = line.endsWith(found.mark) && (found.mark === "-" || found.mark === ".");
    // A dot with a dot or a slash after it, or nothing, starts a path of its own ("cd dot
    // dot", "dot slash run", "ls dot"); with a word after it, it is inside a name.
    const after = MARKS[(words[at + 1] ?? "").toLowerCase()]?.mark;
    const ownPath = found.mark === "." && (at + 1 >= words.length || after === "." || after === "/");
    const joinsBefore = doubled || (found.left && !ownPath);
    line += (glue || joinsBefore ? "" : " ") + found.mark;
    glue = Boolean(found.right);
  }
  return line.trim().slice(0, COMMAND_LIMIT);
}
