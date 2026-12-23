// Dependency-free UI behavior harness, adapted from app_load_test.js.
// Executes the full production app with real HTML defaults and a minimal DOM.
// It deliberately does not render WebGL or simulate the SketchUp Ruby runtime.
'use strict';
const fs = require('fs');
const path = require('path');
const vm = require('vm');
const ROOT = path.resolve(__dirname, '..', '..');

function parseAttributes(source) {
  const attrs = Object.create(null);
  source.replace(/([^\s=]+)(?:\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s>]+)))?/g,
    (_match, key, double, single, plain) => {
      attrs[key.toLowerCase()] = double != null ? double : single != null ? single : plain || '';
      return _match;
    });
  return attrs;
}

function makeEl(tag) {
  const node = {
    tagName: String(tag || 'div').toUpperCase(),
    style: {}, dataset: {}, childNodes: [], options: [],
    hidden: false, value: '', textContent: '', innerHTML: '', title: '',
    disabled: false, checked: false, open: false, draggable: false,
    selectedIndex: 0, scrollTop: 0, clientWidth: 800, clientHeight: 600,
    width: 800, height: 600, offsetWidth: 200, offsetHeight: 120,
    classList: {
      add() {}, remove() {}, toggle() { return false; }, contains() { return false; }
    },
    appendChild(child) { this.childNodes.push(child); return child; },
    removeChild() {}, insertBefore() {}, replaceChild() {}, remove() {},
    setAttribute(name, value) { this[name] = String(value); },
    getAttribute(name) { return this[name] == null ? null : String(this[name]); },
    removeAttribute(name) { delete this[name]; },
    hasAttribute(name) { return Object.prototype.hasOwnProperty.call(this, name); },
    // Listeners are recorded, not discarded, so a test can actually click the
    // real controls instead of guessing at internal function names.
    _listeners: null,
    addEventListener(type, fn) {
      if (!this._listeners) this._listeners = Object.create(null);
      (this._listeners[type] || (this._listeners[type] = [])).push(fn);
    },
    removeEventListener() {}, dispatchEvent() { return true; },
    fire(type, event) {
      const list = (this._listeners && this._listeners[type]) || [];
      const ev = Object.assign({
        preventDefault() {}, stopPropagation() {}, stopImmediatePropagation() {},
        target: this, currentTarget: this, clientX: 0, clientY: 0, button: 0,
        shiftKey: false, key: '', deltaY: 0
      }, event || {});
      list.slice().forEach((fn) => fn.call(this, ev));
      return list.length;
    },
    // Elements resolve selectors to stable stubs for the same reason the
    // document does: app.js legitimately assumes its own markup is present.
    _sel: Object.create(null),
    querySelector(sel) {
      if (!this._sel[sel]) this._sel[sel] = makeEl('div');
      return this._sel[sel];
    },
    querySelectorAll() { return []; },
    getBoundingClientRect() { return { left: 0, top: 0, right: 800, bottom: 600, width: 800, height: 600 }; },
    getContext() { return null; },          // no WebGL here: glInit must degrade, not throw
    focus() { this.focused = true; }, blur() { this.focused = false; },
    click() { if (!this.disabled) this.fire('click'); }, scrollIntoView() {},
    closest() { return null; }, contains() { return false; },
    insertAdjacentHTML() {}, cloneNode() { return makeEl(tag); },
    setSelectionRange() {}, select() {}
  };
  return node;
}

function makeDocument(html) {
  const byId = Object.create(null);
  const doc = {
    // Any id resolves to a stable stub, so unguarded lookups behave like a
    // fully-populated dialog rather than exploding on null.
    getElementById(id) {
      if (!byId[id]) byId[id] = makeEl('div');
      return byId[id];
    },
    createElement: makeEl,
    createElementNS: makeEl,
    createTextNode(t) { const n = makeEl('span'); n.textContent = t; return n; },
    createComment(t) { const n = makeEl('#comment'); n.textContent = t; return n; },
    createDocumentFragment() { return makeEl('div'); },
    // A real dialog has these elements, so resolving selectors to a stub models
    // it better than null — and keeps the test about app.js, not about guards
    // against a DOM that never actually looks like this.
    querySelector(sel) {
      if (!byId['sel:' + sel]) byId['sel:' + sel] = makeEl('div');
      return byId['sel:' + sel];
    },
    querySelectorAll() { return []; },
    addEventListener() {}, removeEventListener() {},
    body: makeEl('body'),
    head: makeEl('head'),
    documentElement: makeEl('html'),
    scrollingElement: makeEl('html'),
    readyState: 'complete',
    execCommand() { return true; },
    activeElement: null
  };
  doc.body.parentNode = doc.documentElement;
  // Seed real controls from the production HTML. Synthetic lookups remain for
  // unrelated legacy dialog anchors; tests use markupElement to reject typos.
  const markup = Object.create(null);
  (html || '').replace(/<([a-z][\w:-]*)\b([^>]*)>/gi, (tag, name, attrs) => {
    const attributes = parseAttributes(attrs);
    if (!attributes.id) return tag;
    const el = makeEl(name);
    Object.keys(attributes).forEach(key => el.setAttribute(key, attributes[key]));
    ['hidden', 'disabled', 'checked', 'open'].forEach(key => {
      el[key] = Object.prototype.hasOwnProperty.call(attributes, key);
    });
    if (attributes.tabindex != null) el.tabIndex = Number(attributes.tabindex);
    markup[attributes.id] = el;
    byId[attributes.id] = el;
    return tag;
  });
  (html || '').replace(/<select\b([^>]*)>([\s\S]*?)<\/select>/gi, (tag, attrs, body) => {
    const attributes = parseAttributes(attrs);
    const el = markup[attributes.id];
    if (!el) return tag;
    body.replace(/<option\b([^>]*)>([\s\S]*?)<\/option>/gi, (optionTag, optionAttrs, label) => {
      const attributes = parseAttributes(optionAttrs);
      const option = makeEl('option');
      option.textContent = label.replace(/<[^>]+>/g, '');
      option.value = attributes.value != null ? attributes.value : option.textContent;
      option.selected = Object.prototype.hasOwnProperty.call(attributes, 'selected');
      option.disabled = Object.prototype.hasOwnProperty.call(attributes, 'disabled');
      el.options.push(option);
      return optionTag;
    });
    const selected = el.options.find(option => option.selected) || el.options[0];
    if (selected) el.value = selected.value;
    return tag;
  });
  doc.markupElement = function (id) {
    if (!markup[id]) throw new Error('No production HTML element: ' + id);
    return markup[id];
  };
  return doc;
}

function makeSandbox(html) {
  const timers = new Map();
  let timerId = 0;
  const store = Object.create(null);
  const bridgeCalls = [];
  const win = {
    devicePixelRatio: 1, innerWidth: 1400, innerHeight: 900,
    addEventListener() {}, removeEventListener() {},
    requestAnimationFrame(fn) { return 0; },   // never actually run a frame
    cancelAnimationFrame() {},
    setTimeout(fn, delay) { const id = ++timerId; timers.set(id, { fn, delay }); return id; },
    clearTimeout(id) { timers.delete(id); },
    setInterval() { return 0; }, clearInterval() {},
    matchMedia() { return { matches: false, addListener() {}, addEventListener() {} }; },
    getComputedStyle() { return { getPropertyValue() { return ''; } }; },
    localStorage: {
      getItem(k) { return k in store ? store[k] : null; },
      setItem(k, v) { store[k] = String(v); },
      removeItem(k) { delete store[k]; }
    },
    navigator: { userAgent: 'node', platform: 'test', language: 'en-US' },
    location: { href: 'file:///dialog.html', search: '' },
    console: console,
    alert() {}, confirm() { return true; }, prompt() { return null; },
    Image: function () { return makeEl('img'); },
    FileReader: function () { this.readAsDataURL = function () {}; },
    ResizeObserver: function () { this.observe = function () {}; this.disconnect = function () {}; },
    performance: { now() { return 0; } }
  };
  win.sketchup = {
    cm_preview_mesh() { bridgeCalls.push(['preview'].concat(Array.from(arguments))); },
    cm_place() { bridgeCalls.push(['place'].concat(Array.from(arguments))); },
    cm_build() { bridgeCalls.push(['build'].concat(Array.from(arguments))); }
  };
  win.__bridgeCalls = bridgeCalls;
  win.document = makeDocument(html);
  win.runTimers = function (delay) {
    const pending = Array.from(timers).filter(entry => delay == null || entry[1].delay === delay);
    pending.forEach(([id, timer]) => { if (timers.delete(id)) timer.fn(); });
    return pending.length;
  };
  win.window = win;
  win.self = win;
  win.globalThis = win;
  win.parent = win;
  win.top = win;
  return win;
}


function loadApp(options) {
  options = options || {};
  const html = fs.readFileSync(path.join(ROOT, 'kitchen_crafter', 'html', 'dialog.html'), 'utf8');
  const sourcePath = path.join(ROOT, 'kitchen_crafter', 'html', 'app.js');
  let source = fs.readFileSync(sourcePath, 'utf8');
  const sandbox = makeSandbox(html);
  Object.assign(sandbox.sketchup, options.bridge || {});
  sandbox.html = html;
  if (options.hook) {
    const at = source.lastIndexOf('\n})();');
    if (at < 0) throw new Error('Cannot find app closure for test instrumentation');
    source = source.slice(0, at) + '\n' + options.hook + source.slice(at);
  }
  new vm.Script(source, { filename: sourcePath }).runInContext(vm.createContext(sandbox), { timeout: 20000 });
  return sandbox;
}

module.exports = { loadApp, makeSandbox };
