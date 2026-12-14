import test from "node:test";
import assert from "node:assert/strict";
import { COMMAND_LIMIT, commandLine } from "../command.js";

test("what dictation adds for a reader is taken off", () => {
  assert.equal(commandLine("Git status."), "git status");
  assert.equal(commandLine("  Npm run build  "), "npm run build");
  assert.equal(commandLine("Git add, then commit?"), "git add then commit");
  // Only a first word dictation would have capitalised: a name in capitals stays.
  assert.equal(commandLine("NPM test"), "NPM test");
  assert.equal(commandLine("make README"), "make README");
});

test("marks said by name become the marks", () => {
  assert.equal(commandLine("git log dash dash oneline"), "git log --oneline");
  assert.equal(commandLine("ls dash l a"), "ls -l a");
  assert.equal(commandLine("cd tilde slash projects slash tellurion"), "cd ~/projects/tellurion");
  assert.equal(commandLine("cd dot dot"), "cd ..");
  assert.equal(commandLine("cd dot dot slash src"), "cd ../src");
  assert.equal(commandLine("ls dot"), "ls .");
  assert.equal(commandLine("cat package dot json"), "cat package.json");
  assert.equal(commandLine("swift build dash c release"), "swift build -c release");
  assert.equal(commandLine("ps aux pipe grep node"), "ps aux | grep node");
  assert.equal(commandLine("ls star dot swift"), "ls *.swift");
  assert.equal(commandLine("export NODE underscore ENV equals test"), "export NODE_ENV=test");
  assert.equal(commandLine("open http colon slash slash localhost colon 3000"), "open http://localhost:3000");
  assert.equal(commandLine("Dot slash release dot sh check"), "./release.sh check");
});

test("a mark typed as a mark is left alone", () => {
  assert.equal(commandLine("git log --oneline -5"), "git log --oneline -5");
  assert.equal(commandLine("cd .."), "cd ..");
  assert.equal(commandLine("ls ."), "ls .");
});

test("nothing said is nothing to run, and no line is endless or has control characters", () => {
  assert.equal(commandLine(""), "");
  assert.equal(commandLine("   "), "");
  assert.equal(commandLine(null), "");
  assert.equal(commandLine("echo one\ntwo\u0007"), "echo one two");
  assert.equal(commandLine("a ".repeat(900)).length <= COMMAND_LIMIT, true);
});
