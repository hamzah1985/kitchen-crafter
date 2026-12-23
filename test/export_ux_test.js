"use strict";

// Run with: node --test test/export_ux_test.js
// Exercise the shipped controller against a minimal DOM and SketchUp callback
// boundary. This verifies user-visible state without launching SketchUp.
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const test = require("node:test");
const vm = require("node:vm");

const htmlDir = path.join(__dirname, "..", "kitchen_crafter", "html");
const html = fs.readFileSync(path.join(htmlDir, "export_dialog.html"), "utf8");
const source = fs.readFileSync(path.join(htmlDir, "export_app.js"), "utf8");
const css = fs.readFileSync(path.join(htmlDir, "export_ux.css"), "utf8");

function attributes(text) {
  const out = {};
  const re = /([\w-]+)(?:\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s>]+)))?/g;
  let match;
  while ((match = re.exec(text))) out[match[1]] = match[2] || match[3] || match[4] || "";
  return out;
}

function session(settings, setup = {}) {
  const nodes = [];
  const ids = {};
  const callbacks = { previews: [], pdfs: [], prints: 0 };
  const messageListeners = [];
  let sidebar;

  class Element {
    constructor(tag, attrs) {
      this.tagName = tag.toUpperCase();
      this.id = attrs.id || "";
      this.name = attrs.name || "";
      this.type = attrs.type || "";
      this.value = attrs.value || "";
      this.disabled = Object.hasOwn(attrs, "disabled");
      this.hidden = Object.hasOwn(attrs, "hidden");
      this._checked = Object.hasOwn(attrs, "checked");
      this.listeners = {};
      this.children = [];
      this.style = {};
      this.textContent = "";
      const classes = new Set((attrs.class || "").split(/\s+/).filter(Boolean));
      this.classList = {
        contains: name => classes.has(name),
        toggle: (name, on) => on ? classes.add(name) : classes.delete(name)
      };
    }
    get checked() { return this._checked; }
    set checked(on) {
      if (on && this.type === "radio") {
        nodes.forEach(node => {
          if (node !== this && node.type === "radio" && node.name === this.name) node._checked = false;
        });
      }
      this._checked = on;
    }
    addEventListener(type, listener) {
      (this.listeners[type] || (this.listeners[type] = [])).push(listener);
    }
    dispatch(type) {
      const event = { target: this };
      (this.listeners[type] || []).forEach(listener => listener.call(this, event));
      if (this !== sidebar) (sidebar.listeners[type] || []).forEach(listener => listener.call(sidebar, event));
    }
    click() { if (!this.disabled) this.dispatch("click"); }
    appendChild(child) { this.children.push(child); }
  }

  const tags = /<(input|select|textarea|button|span|div|iframe|aside|label)\b([^>]*)>/g;
  let match;
  while ((match = tags.exec(html))) {
    const attrs = attributes(match[2]);
    const node = new Element(match[1], attrs);
    if (match[1] === "select") {
      const body = html.slice(tags.lastIndex).split("</select>")[0];
      const options = [...body.matchAll(/<option\b([^>]*)>([^<]*)<\/option>/g)].map(option => {
        const props = attributes(option[1]);
        return { selected: Object.hasOwn(props, "selected"), value: Object.hasOwn(props, "value") ? props.value : option[2] };
      });
      node.value = (options.find(option => option.selected) || options[0] || {}).value || "";
    }
    if (node.id) ids[node.id] = node;
    if (node.classList.contains("export-sidebar")) sidebar = node;
    nodes.push(node);
  }
  ids.previewFrame.contentWindow = { print: () => { callbacks.prints++; } };
  const document = {
    getElementById: id => ids[id],
    createElement: tag => new Element(tag, {}),
    querySelector: selector => {
      if (selector === ".export-sidebar") return sidebar;
      const name = selector.match(/\[name="([^"]+)"\]/)[1];
      const value = selector.match(/\[value="([^"]+)"\]/);
      return nodes.find(node => node.name === name && (!value || node.value === value[1]) && (!selector.includes(":checked") || node.checked));
    },
    querySelectorAll: selector => {
      assert.equal(selector, 'input[name="drawingStyle"],.check-grid input,.minor-options input');
      return nodes.filter(node => node.name === "drawingStyle" || /^include/.test(node.id) || /^show/.test(node.id));
    }
  };
  const sketchup = {
    kcs_export_ready: () => {},
    kcs_export_preview: json => callbacks.previews.push(JSON.parse(json)),
    kcs_export_pdf: json => callbacks.pdfs.push(JSON.parse(json))
  };
  Object.assign(sketchup, setup.bridge || {});
  const stored = { kcs_export_profiles_v2: setup.profiles };
  const window = { sketchup, addEventListener: (type, listener) => { if (type === "message") messageListeners.push(listener); }, prompt: () => setup.profileName || "" };
  vm.runInNewContext(source, {
    window, document, sketchup,
    localStorage: { getItem: key => stored[key] || null, setItem: (key, value) => {
      if (setup.storageError) throw new Error("Storage is full");
      stored[key] = value;
    } },
    setTimeout: () => { throw new Error("SketchUp bridge was not found"); }
  }, { filename: "export_app.js" });
  window.KCSExport.init({ selected: setup.selected || 0, all: 3, project: "Kitchen", settings });
  return {
    ids, callbacks, sketchup, stored, api: window.KCSExport,
    change(id, value, type = "change") { ids[id].value = value; ids[id].dispatch(type); },
    receiveSheetState(state) { messageListeners.forEach(listener => listener({ source: ids.previewFrame.contentWindow, data: { type: "kcs-sheet-state", state } })); },
    finish() { window.KCSExport.showPreview("preview.html", "3 cabinets · 6 pages", []); ids.previewFrame.dispatch("load"); }
  };
}

test("issue status is visible beside Template, defaults to Draft, and has one control", () => {
  assert.equal((html.match(/id="issueStatus"/g) || []).length, 1);
  const firstSection = html.match(/<section>([\s\S]*?)<\/section>/)[1];
  assert.match(firstSection, /id="template"/);
  assert.match(firstSection, /id="issueStatus"/);
  assert.match(html, /href="export_ux\.css(?:\?v=[^"]+)?"/);
  assert.match(css, /#previewFrame\[hidden\]\s*\{\s*display:none/);
  const s = session();
  assert.equal(s.callbacks.previews[0].issue_status, "Draft");
});

test("fresh preview makes PDF primary and enables Print", () => {
  const s = session();
  assert.equal(s.ids.previewBtn.classList.contains("primary"), true);
  assert.equal(s.ids.pdfBtn.disabled, true);
  s.finish();
  assert.equal(s.ids.pdfBtn.classList.contains("primary"), true);
  assert.equal(s.ids.previewBtn.classList.contains("primary"), false);
  assert.equal(s.ids.printBtn.disabled, false);
  assert.equal(s.ids.previewFrame.hidden, false);
  assert.equal(s.ids.previewEmpty.style.display, "none");
});

test("edited title text blocks stale Print while PDF receives the latest text", () => {
  const s = session();
  s.finish();
  s.change("revision", "B", "input");
  assert.equal(s.ids.previewFrame.hidden, true);
  assert.equal(s.ids.previewFrame.src, "preview.html");
  assert.equal(s.ids.printBtn.disabled, true);
  s.ids.printBtn.click();
  assert.equal(s.callbacks.prints, 0);
  assert.equal(s.ids.pdfBtn.disabled, false);
  s.ids.pdfBtn.click();
  assert.equal(s.callbacks.pdfs[0].revision, "B");
  assert.equal(s.ids.previewEmpty.style.display, "flex");
  assert.match(s.ids.previewEmpty.textContent, /File exports use your latest text/);
  assert.equal(s.ids.previewBtn.classList.contains("primary"), true);
  assert.equal(s.ids.pdfBtn.classList.contains("primary"), false);
  s.ids.previewBtn.click();
  assert.equal(s.callbacks.previews[1].revision, "B");
  s.finish();
  s.ids.printBtn.click();
  assert.equal(s.callbacks.prints, 1);
  assert.equal(s.ids.previewFrame.hidden, false);
  assert.equal(s.ids.previewEmpty.style.display, "none");
  assert.equal(s.ids.pdfBtn.classList.contains("primary"), true);
});

test("every annotation field requires refresh before printing", () => {
  ["project", "client", "address", "designer", "checkedBy", "approvedBy", "revision",
    "revisionDescription", "revisionRefs", "revisionHistory", "drawingNumber", "wallNames",
    "brandName", "brandMark", "brandContact", "brandColor", "generalNote", "tolerance",
    "worktopEdge", "slabDirection", "splashback", "projectUrl", "drawingOverrides", "issueStatus"
  ].forEach(id => {
    const s = session();
    s.finish();
    s.change(id, id === "issueStatus" ? "Approved" : "Updated");
    assert.equal(s.ids.printBtn.disabled, true, id);
    assert.equal(s.ids.pdfBtn.disabled, false, id);
  });
});

test("hiding a stale preview preserves the sheet arrangement for file exports", () => {
  const s = session();
  s.finish();
  const sheets = [{ key: "plan", title: "Plan", visible: true, copies: 2 }];
  s.receiveSheetState(sheets);
  s.change("revision", "B", "input");
  assert.equal(s.ids.previewFrame.hidden, true);
  assert.equal(s.ids.previewFrame.src, "preview.html");
  s.ids.pdfBtn.click();
  assert.deepEqual(s.callbacks.pdfs[0].sheet_state, sheets);
});

test("Print waits for the refreshed iframe to load and stays blocked if it changes meanwhile", () => {
  const s = session();
  s.api.showPreview("preview.html", "3 cabinets · 6 pages", []);
  assert.equal(s.ids.previewFrame.hidden, true);
  assert.equal(s.ids.printBtn.disabled, true);
  assert.equal(s.ids.pdfBtn.disabled, false);
  s.change("revision", "B", "input");
  s.ids.previewFrame.dispatch("load");
  assert.equal(s.ids.printBtn.disabled, true);
  assert.equal(s.ids.previewFrame.hidden, true);
  s.ids.previewBtn.click();
  s.finish();
  assert.equal(s.ids.printBtn.disabled, false);
  assert.equal(s.ids.previewFrame.hidden, false);
  s.ids.previewBtn.click();
  s.ids.previewFrame.dispatch("load");
  assert.equal(s.ids.printBtn.disabled, true);
  assert.equal(s.ids.previewFrame.hidden, true);
});

test("annotation edits cannot re-enable exports after a drawing option changes", () => {
  const s = session();
  s.finish();
  s.change("paper", "A3");
  s.change("project", "Next kitchen", "input");
  assert.equal(s.ids.previewFrame.hidden, true);
  ["pdfBtn", "printBtn", "svgBtn", "dxfBtn", "bundleBtn", "batchBtn"].forEach(id => assert.equal(s.ids[id].disabled, true, id));
  assert.match(s.ids.status.textContent, /before exporting/);
  assert.equal(s.ids.previewBtn.classList.contains("primary"), true);
});

test("edits during generation keep the returned preview stale until the next refresh", () => {
  const s = session();
  s.change("revision", "B", "input");
  s.finish();
  assert.equal(s.ids.pdfBtn.disabled, true);
  assert.equal(s.ids.previewFrame.hidden, true);
  assert.equal(s.ids.printBtn.disabled, true);
  assert.match(s.ids.status.textContent, /while generating/);
  s.ids.previewBtn.click();
  s.finish();
  assert.equal(s.ids.printBtn.disabled, false);
  assert.equal(s.ids.pdfBtn.disabled, false);
});

test("template defaults follow intent until the user explicitly picks issue status", () => {
  const s = session();
  s.change("template", "client");
  assert.equal(s.ids.issueStatus.value, "Client Review");
  s.change("template", "manufacturing");
  assert.equal(s.ids.issueStatus.value, "Draft");
  s.change("issueStatus", "Approved");
  s.change("template", "client");
  assert.equal(s.ids.issueStatus.value, "Approved");
  s.change("template", "installer");
  assert.equal(s.ids.issueStatus.value, "Approved");
});

test("loaded issue status is preserved across template changes", () => {
  const s = session({ template: "client", issue_status: "For Construction" });
  assert.equal(s.callbacks.previews[0].issue_status, "For Construction");
  s.change("template", "manufacturing");
  assert.equal(s.ids.issueStatus.value, "For Construction");
  s.api.applySettings({ issue_status: "As Built", template: "installer" });
  s.change("template", "client");
  assert.equal(s.ids.issueStatus.value, "As Built");
});

test("legacy settings without an issue status use the loaded template default", () => {
  const s = session({ template: "client" });
  assert.equal(s.callbacks.previews[0].issue_status, "Client Review");
});

test("loading settings and selecting a logo invalidate the preview and action hierarchy", () => {
  const s = session();
  s.finish();
  s.api.applySettings({ project: "Changed" });
  assert.equal(s.ids.printBtn.disabled, true);
  assert.equal(s.ids.pdfBtn.disabled, true);
  assert.equal(s.ids.previewBtn.classList.contains("primary"), true);
  s.ids.previewBtn.click();
  s.finish();
  s.api.setBrandLogo("logo.svg");
  assert.equal(s.ids.printBtn.disabled, true);
  assert.equal(s.ids.pdfBtn.disabled, true);
  assert.equal(s.ids.previewFrame.hidden, true);
  assert.equal(s.ids.previewEmpty.style.display, "flex");
});

test("failed refresh keeps exports disabled and Preview primary", () => {
  const s = session();
  s.finish();
  s.ids.previewBtn.click();
  s.api.error("Preview failed");
  assert.equal(s.ids.printBtn.disabled, true);
  assert.equal(s.ids.pdfBtn.disabled, true);
  assert.equal(s.ids.previewBtn.disabled, false);
  assert.equal(s.ids.previewBtn.classList.contains("primary"), true);
});

test("saved selected-only scope falls back to all when no cabinets are selected", () => {
  const s = session({ scope: "selected" });
  assert.equal(s.ids.scopeSelected.disabled, true);
  assert.equal(s.callbacks.previews[0].scope, "all");
  s.finish();
  s.api.applySettings({ scope: "selected" });
  s.ids.previewBtn.click();
  assert.equal(s.callbacks.previews[1].scope, "all");
  const selected = session({ scope: "selected" }, { selected: 2 });
  assert.equal(selected.callbacks.previews[0].scope, "selected");
});

test("reusable export profiles preserve the current project's link and note", () => {
  const s = session(undefined, { profileName: "Shop" });
  s.change("projectUrl", "https://example.com/old");
  s.change("generalNote", "Old client's note");
  s.ids.saveProfileBtn.click();
  const saved = JSON.parse(s.stored.kcs_export_profiles_v2).Shop;
  assert.equal(Object.hasOwn(saved, "project_url"), false);
  assert.equal(Object.hasOwn(saved, "general_note"), false);
  const legacy = session(undefined, { profiles: JSON.stringify({ Shop: {
    paper: "A3", project_url: "https://example.com/old", general_note: "Old client's note"
  } }) });
  legacy.change("projectUrl", "https://example.com/current");
  legacy.change("generalNote", "Current note");
  legacy.change("profileSelect", "Shop");
  assert.equal(legacy.ids.paper.value, "A3");
  assert.equal(legacy.ids.projectUrl.value, "https://example.com/current");
  assert.equal(legacy.ids.generalNote.value, "Current note");
});

test("malformed profile storage cannot prevent the initial preview", () => {
  ['null', 'false', '42', '[]', '"text"', '{"broken":null,"array":[],"valid":{"paper":"A3"}}'].forEach(profiles => {
    const s = session(undefined, { profiles });
    assert.equal(s.callbacks.previews.length, 1, profiles);
    assert.ok(s.ids.profileSelect.children.every(option => option.value === 'valid'), profiles);
  });
});

test("profile save failures report the failure and unusual names round-trip", () => {
  const full = session(undefined, { storageError: true, profileName: "Shop" });
  full.ids.saveProfileBtn.click();
  assert.match(full.ids.status.textContent, /could not.*sav|save.*fail/i);
  assert.match(full.ids.status.textContent, /Storage is full/);
  const s = session(undefined, { profileName: "__proto__" });
  s.ids.saveProfileBtn.click();
  assert.equal(Object.hasOwn(JSON.parse(s.stored.kcs_export_profiles_v2), "__proto__"), true);
});

test("missing or throwing preview bridges release the controls for retry", () => {
  [null, () => { throw new Error("Bridge disconnected"); }].forEach(bridge => {
    const s = session(undefined, { bridge: { kcs_export_preview: bridge } });
    assert.equal(s.ids.previewBtn.disabled, false);
    assert.equal(s.ids.pdfBtn.disabled, true);
    assert.match(s.ids.status.textContent, /preview.*fail|unavailable|disconnected/i);
    s.sketchup.kcs_export_preview = json => s.callbacks.previews.push(JSON.parse(json));
    s.ids.previewBtn.click();
    assert.equal(s.callbacks.previews.length, 1);
    s.finish();
    assert.equal(s.ids.printBtn.disabled, false);
  });
});
