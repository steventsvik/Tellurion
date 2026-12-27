// The editor's saving, closing and reloading, run in Node with the disk and Monaco stood in for.
// Each function is taken from app.js by name, so the tests run the code the app ships.
const test = require('node:test');
const assert = require('node:assert');
const source = require('fs').readFileSync(require('path').join(__dirname, '../EditorWeb/app.js'), 'utf8');

function taken(name) {
  const start = source.search(new RegExp(`^(async )?function ${name}\\(`, 'm'));
  assert.ok(start >= 0, `${name} is in app.js`);
  return source.slice(start, source.indexOf('\n}\n', start) + 2);
}

/** A world for one test: the functions under test and what they would find around them. */
function world() {
  const body = ['openFile', 'replaceTab', 'closeTab', 'save', 'writeToDisk', 'takeFromDisk', 'syncWithDisk', 'reloadFromDisk']
    .map(taken).join('\n');
  const made = new Function(`
    const state = { tabs: [], active: null }, said = [], asked = [], disk = {}, models = new Map();
    let answer = true, fs = null, reloading = false, lastUserEdit = 0, panelVisible = true;
    const document = { hidden: false }, editor = { saveViewState: () => null, restoreViewState() {},
      revealLineInCenter() {}, setPosition() {} };
    const saving = new WeakMap();
    const isDirty = (tab) => tab.model.getAlternativeVersionId() !== tab.savedVersion;
    const samePath = (a, b) => a === b, basename = (p) => p.split('/').pop();
    const renderTabs = () => {}, renderTree = () => {}, showError = (e) => said.push(String(e));
    const confirm = (text) => { asked.push(text); return typeof answer === 'function' ? answer(text) : answer; };
    const activate = (path) => { state.active = path; };
    function model(text) {
      const m = { text, version: 1, disposed: false, heard: [],
        getValue: () => m.text, getAlternativeVersionId: () => m.version, getFullModelRange: () => null,
        onDidChangeContent: (f) => m.heard.push(f), dispose: () => { m.disposed = true; },
        pushEditOperations: (_, ops) => { m.text = ops[0].text; m.version++; m.heard.forEach(f => f()); },
        type: (more) => { m.text = more; m.version++; m.heard.forEach(f => f()); } };
      return m;
    }
    const monacoRef = { Uri: { file: (p) => p }, editor: {
      getModel: (uri) => models.get(uri),
      createModel: (text, _, uri) => { const m = model(text); models.set(uri, m); return m; } } };
    ${body}
    return { state, said, asked, disk, openFile, closeTab, save, syncWithDisk, reloadFromDisk, isDirty,
      set fs(f) { fs = f; }, set answer(a) { answer = a; } };
  `)();
  // A disk that answers at once, with a time that moves on at each write.
  let clock = 1;
  made.files = {};
  made.plain = async (op, body) => {
    const files = made.files;
    if (op === 'read') return files[body.path] ? { content: files[body.path].content, mtime: files[body.path].mtime } : { error: 'gone' };
    if (op === 'stat') return Object.fromEntries(body.paths.filter(p => files[p]).map(p => [p, files[p].mtime]));
    if (op === 'write') {
      const there = files[body.path];
      if (body.expect != null && there && there.mtime !== body.expect) return { conflict: true, mtime: there.mtime };
      files[body.path] = { content: body.content, mtime: ++clock };
      return { mtime: clock };
    }
  };
  made.outside = (path, content) => { made.files[path] = { content, mtime: ++clock }; };
  made.fs = made.plain;
  return made;
}

/** A disk call that waits until the test lets it go on. */
function held(w, when) {
  let go;
  const waiting = new Promise(resolve => { go = resolve; });
  let reached;
  const arrived = new Promise(resolve => { reached = resolve; });
  w.fs = async (op, body) => {
    if (op === when) { const result = await w.plain(op, body); reached(); await waiting; return result; }
    return w.plain(op, body);
  };
  return { go, arrived };
}

test('a save that fails keeps the tab and its edits', async () => {
  const w = world();
  w.outside('/a', 'one');
  const tab = await w.openFile('/a');
  tab.model.type('edit');
  w.fs = async () => ({ error: 'The disk is full.' });
  await w.closeTab('/a');
  assert.deepStrictEqual([w.state.tabs.length, tab.model.disposed, w.isDirty(tab)], [1, false, true]);
  assert.deepStrictEqual(w.said, ['The disk is full.']);
  w.fs = async () => { throw new Error('no answer'); };
  await w.closeTab('/a');
  assert.deepStrictEqual([w.state.tabs.length, tab.model.disposed], [1, false], 'nor when the app never answers');
});

test('what is typed while a save is under way is still unsaved', async () => {
  const w = world();
  w.outside('/a', 'one');
  const tab = await w.openFile('/a');
  tab.model.type('edit');
  const write = held(w, 'write');
  const saved = w.save(tab);
  await write.arrived;
  tab.model.type('newer');
  write.go();
  assert.strictEqual(await saved, true);
  assert.deepStrictEqual([w.files['/a'].content, w.isDirty(tab)], ['edit', true]);
});

test('closing during such a save keeps the tab', async () => {
  const w = world();
  w.outside('/a', 'one');
  const tab = await w.openFile('/a');
  tab.model.type('edit');
  const write = held(w, 'write');
  const closed = w.closeTab('/a');
  await write.arrived;
  tab.model.type('newer');
  write.go();
  await closed;
  assert.deepStrictEqual([w.state.tabs.length, tab.model.disposed, tab.model.getValue()], [1, false, 'newer']);
});

test('two saves of one file are written one after the other, the newer last', async () => {
  const w = world();
  w.outside('/a', 'one');
  const tab = await w.openFile('/a');
  tab.model.type('first');
  const write = held(w, 'write');
  const one = w.save(tab);
  await write.arrived;
  tab.model.type('second');
  const order = [];
  const two = w.save(tab);
  w.fs = async (op, body) => { order.push(body.content); return w.plain(op, body); };
  write.go();
  await Promise.all([one, two]);
  assert.deepStrictEqual([w.files['/a'].content, w.isDirty(tab), order], ['second', false, ['second']]);
});

test('a reload does not replace what was typed while it read the disk', async () => {
  for (const reload of ['reloadFromDisk', 'syncWithDisk']) {
    const w = world();
    w.outside('/a', 'one');
    const tab = await w.openFile('/a');
    w.outside('/a', 'external');
    const read = held(w, 'read');
    const done = reload === 'reloadFromDisk' ? w.reloadFromDisk(tab) : w.syncWithDisk();
    await read.arrived;
    tab.model.type('typed');
    read.go();
    await done;
    assert.deepStrictEqual([tab.model.getValue(), w.isDirty(tab), tab.conflict], ['typed', true, true], reload);
  }
});

test('a clean tab still takes what changed on disk', async () => {
  const w = world();
  w.outside('/a', 'one');
  const tab = await w.openFile('/a');
  w.outside('/a', 'external');
  await w.syncWithDisk();
  assert.deepStrictEqual([tab.model.getValue(), w.isDirty(tab), tab.conflict], ['external', false, false]);
});

test('saving over a change made elsewhere is asked first', async () => {
  const w = world();
  w.outside('/a', 'one');
  const tab = await w.openFile('/a');
  tab.model.type('mine');
  w.outside('/a', 'theirs');
  w.answer = false;
  assert.strictEqual(await w.save(tab), false);
  assert.deepStrictEqual([w.files['/a'].content, w.isDirty(tab), tab.conflict, w.asked.length], ['theirs', true, true, 1]);
  w.answer = true;
  assert.strictEqual(await w.save(tab), true);
  assert.deepStrictEqual([w.files['/a'].content, w.isDirty(tab), tab.conflict], ['mine', false, false]);
});

test('a file opened twice at once has one tab', async () => {
  const w = world();
  w.outside('/a', 'one');
  const [first, second] = await Promise.all([w.openFile('/a'), w.openFile('/a')]);
  assert.strictEqual(w.state.tabs.length, 1);
  assert.strictEqual(first, second);
  await w.closeTab('/a');
  assert.strictEqual(w.state.tabs.length, 0);
});
