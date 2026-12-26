import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { mock, test } from "node:test";
import vm from "node:vm";

const source = readFileSync(new URL("../app.js", import.meta.url), "utf8");

/// An element of the page that takes whatever is done to it.
function element() {
  const listeners = {};
  const node = {
    hidden: false, value: "", textContent: "", style: { setProperty() {} }, dataset: {}, scrollHeight: 0, clientWidth: 300, clientHeight: 300,
    classList: { toggle() {}, add() {}, remove() {} },
    addEventListener(type, listener) { listeners[type] = listener; },
    fire(type, event = {}) { return listeners[type]?.({ preventDefault() {}, target: node, ...event }); },
    append() {}, replaceChildren() {}, setAttribute() {}, focus() {}, blur() {}, remove() {}, scrollIntoView() {},
    querySelector: () => element(), querySelectorAll: () => [],
    animate: () => ({ finished: Promise.resolve() }), getAnimations: () => [],
    getContext: () => ({ measureText: () => ({ width: 60 }) }),
  };
  return node;
}

/// The page as a phone that is paired opens it, with a stand-in for the Mac.
async function open({ token = "token" } = {}) {
  const elements = new Map();
  const get = (id) => elements.get(id) ?? elements.set(id, element()).get(id);
  const saved = new Map(token ? [["gx.token", token]] : []);
  const sockets = [];
  class WebSocket {
    constructor() { this.sent = []; this.closed = false; sockets.push(this); }
    send(text) { this.sent.push(JSON.parse(text)); }
    close() { this.closed = true; }
    /// What the Mac says, and the connection going away.
    says(message) { this.onmessage({ data: JSON.stringify(message) }); }
    drops() { this.closed = true; this.onclose?.(); }
  }
  class Terminal {
    constructor(options) { this.options = options; this.cols = 80; this.written = ""; }
    open() {}
    resize() {}
    reset() { this.written = ""; }
    write(text) { this.written += text; }
  }
  const page = {
    document: { getElementById: get, createElement: element, createTextNode: element, querySelectorAll: () => [], addEventListener() {},
                visibilityState: "visible", fonts: { load: async () => {} } },
    window: { addEventListener() {} },
    localStorage: { getItem: (k) => saved.get(k) ?? null, setItem: (k, v) => saved.set(k, v), removeItem: (k) => saved.delete(k) },
    navigator: { userAgent: "iPhone", onLine: true },
    location: { hash: "", pathname: "/", protocol: "https:", host: "mac.example.ts.net" },
    history: { state: null, replaceState() {}, pushState() {}, back() {} },
    matchMedia: () => ({ matches: true }), requestAnimationFrame: (f) => f(), performance, URL, URLSearchParams, WebSocket, Terminal,
    // Called when they're needed, so that a test's own clock is used.
    setTimeout: (...a) => setTimeout(...a), clearTimeout: (...a) => clearTimeout(...a),
    setInterval: (...a) => setInterval(...a), clearInterval: (...a) => clearInterval(...a),
    fetch: async () => ({ ok: true, status: 200, json: async () => ({ token: "another", mac: "Another Mac" }) }),
  };
  const context = vm.createContext(page);
  vm.runInContext(source, context);
  await new Promise((done) => setImmediate(done));
  const run = (code) => vm.runInContext(code, context);
  const phone = {
    get, run, saved, sockets,
    get socket() { return sockets.at(-1); },
    get message() { return get("pair-error").textContent; },
    /// The Mac lets the phone in and lists its tabs.
    connect(tabs = []) { phone.socket.says({ t: "hello", mac: "Studio" }); phone.tabs(tabs); },
    tabs(ids) { phone.socket.says({ t: "tabs", tabs: ids.map((id) => ({ id, title: id })) }); },
    screen(id, text = "secret of " + id) {
      phone.socket.says({ t: "screen", id, vt: text, cols: 80, rows: 24, x: 0, y: 0, cursor: true, bg: "#000000", fg: "#ffffff" });
    },
    screens: () => run("[...screens.keys()]").slice(),
  };
  return phone;
}

function withClock(work) {
  return async () => {
    mock.timers.enable({ apis: ["setTimeout", "setInterval"] });
    try { await work(); } finally { mock.timers.reset(); }
  };
}

// MARK: Screens

test("a closed tab's screen is let go of", withClock(async () => {
  const phone = await open();
  phone.connect(["a", "b"]);
  phone.screen("a");
  phone.screen("b");
  assert.equal(phone.screens().join(), "a,b");
  phone.tabs(["b", "c"]);
  assert.equal(phone.screens().join(), "b");
}));

test("only the latest screens are kept, however many tabs are open", withClock(async () => {
  const phone = await open();
  const ids = Array.from({ length: 300 }, (_, i) => "tab" + i);
  phone.connect(ids);
  for (const id of ids) { phone.screen(id); phone.screen("tab0"); }
  const kept = phone.screens();
  assert.ok(kept.length <= 20, `${kept.length} are kept`);
  // The ones seen last, and one that keeps changing is among them.
  assert.ok(kept.includes("tab299") && kept.includes("tab0") && !kept.includes("tab1"));
}));

test("unpairing leaves nothing of the Mac on the phone", withClock(async () => {
  const phone = await open();
  phone.connect(["a", "b"]);
  phone.run('openTab("a")');
  phone.screen("a");
  phone.get("input").value = "a password";
  phone.run('switchTab("b")');
  assert.match(phone.run("[...drafts.values()].join()"), /password/);
  phone.screen("b");
  assert.match(phone.run("term.written"), /secret of b/);
  phone.socket.says({ t: "error", code: "unpaired" });
  assert.equal(phone.screens().length, 0);
  assert.equal(phone.run("drafts.size + state.tabs.length"), 0);
  assert.doesNotMatch(phone.run("term.written"), /secret/);
}));

test("pairing with another Mac starts with none of the last one's screens", withClock(async () => {
  const phone = await open();
  phone.connect(["a"]);
  phone.screen("a");
  // The camera opened the page with another Mac's code: nothing was unpaired first.
  phone.run('showPairing("K7QM-2XRD")');
  await phone.get("pair-form").fire("submit");
  assert.equal(phone.saved.get("gx.token"), "another");
  assert.equal(phone.screens().length, 0);
  assert.equal(phone.run("state.tabs.length"), 0);
}));

// MARK: Unpairing

test("offline, the phone says that the Mac still lists it", withClock(async () => {
  const phone = await open();
  phone.connect();
  phone.socket.drops();
  phone.get("forget-btn").fire("click");
  mock.timers.tick(60_000);
  assert.equal(phone.saved.has("gx.token"), false);
  assert.doesNotMatch(phone.message, /is unpaired/);
  assert.match(phone.message, /still lists/);
  assert.match(phone.message, /Remove/);
  // Forgotten here: it doesn't go on trying to reach the Mac.
  assert.equal(phone.sockets.length, 1);
}));

test("it says unpaired once the Mac has saved that, and not before", withClock(async () => {
  const phone = await open();
  phone.connect();
  phone.get("forget-btn").fire("click");
  assert.deepEqual(phone.socket.sent.at(-1), { t: "unpair" });
  mock.timers.tick(1000);
  assert.equal(phone.message, "");
  phone.socket.says({ t: "unpaired", saved: true });
  assert.match(phone.message, /is unpaired/);
  assert.equal(phone.saved.has("gx.token"), false);
  // Nothing that was waiting changes that afterwards.
  mock.timers.tick(60_000);
  assert.match(phone.message, /is unpaired/);
}));

test("a Mac that couldn't save it is said", withClock(async () => {
  const phone = await open();
  phone.connect();
  phone.get("forget-btn").fire("click");
  phone.socket.says({ t: "unpaired", saved: false });
  assert.equal(phone.saved.has("gx.token"), false);
  assert.doesNotMatch(phone.message, /is unpaired/);
  assert.match(phone.message, /couldn’t save/);
}));

test("a Mac that goes away or never answers isn't taken for a yes", withClock(async () => {
  for (const end of [(phone) => phone.socket.drops(), () => mock.timers.tick(60_000)]) {
    const phone = await open();
    phone.connect();
    phone.get("forget-btn").fire("click");
    end(phone);
    assert.match(phone.message, /may still list/);
    assert.equal(phone.saved.has("gx.token"), false);
    mock.timers.tick(60_000);
    assert.equal(phone.sockets.length, 1);
  }
}));

test("only a phone that asked is unpaired by the Mac's answer", withClock(async () => {
  const phone = await open();
  phone.connect();
  phone.socket.says({ t: "unpaired", saved: true });
  assert.equal(phone.saved.get("gx.token"), "token");
}));
