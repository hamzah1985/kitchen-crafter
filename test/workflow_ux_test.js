/* Run with node test/workflow_ux_test.js. No SketchUp or external packages. */
"use strict";
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const vm = require("node:vm");
const source = fs.readFileSync(path.join(__dirname, "../kitchen_crafter/html/app.js"), "utf8");
function section(start, end) {
  const first = source.indexOf(start);
  const last = source.indexOf(end, first + start.length);
  assert(first >= 0 && last > first, "production section exists");
  return source.slice(first, last);
}
class Element {
  constructor(tag) {
    this.tagName = tag;
    this.children = [];
    this.dataset = {};
    this.attrs = {};
    this.handlers = {};
    this.style = {};
    this.className = "";
    this.value = "";
    this.hidden = false;
    this.disabled = false;
    this.selected = false;
    this._textContent = "";
    this._innerHTML = "";
    Object.defineProperty(this, "textContent", {
      get: () => this._textContent,
      set: value => {
        this._textContent = String(value == null ? "" : value);
        this.children.forEach(child => { child.parentNode = null; });
        this.children = [];
      }
    });
    Object.defineProperty(this, "innerHTML", {
      get: () => this._innerHTML,
      set: value => {
        this._innerHTML = String(value == null ? "" : value);
        this.children.forEach(child => { child.parentNode = null; });
        this.children = [];
      }
    });
    this.classList = {
      add: name => { if (!this.className.split(" ").includes(name)) this.className += " " + name; },
      remove: name => { this.className = this.className.split(" ").filter(value => value !== name).join(" "); },
      toggle: (name, enabled) => enabled ? this.classList.add(name) : this.classList.remove(name)
    };
  }
  appendChild(child) {
    child.parentNode = this;
    this.children.push(child);
    if (String(this.tagName).toLowerCase() === "select" &&
        (child.selected || this.children.length === 1)) this.value = child.value;
    return child;
  }
  removeChild(child) { this.children = this.children.filter(value => value !== child); child.parentNode = null; }
  contains(node) {
    if (node === this) return true;
    return this.children.some(child => child.contains(node));
  }
  setAttribute(name, value) { this.attrs[name] = String(value); }
  getAttribute(name) { return this.attrs[name] || null; }
  removeAttribute(name) { delete this.attrs[name]; }
  addEventListener(name, fn) { this.handlers[name] = fn; }
  getBoundingClientRect() { return { height: 72 }; }
  querySelectorAll(selector) {
    const all = this.children.flatMap(child => [child, ...child.querySelectorAll("*")]);
    return selector === "*" ? all : all.filter(child => child.className.split(" ").includes(selector.slice(1)));
  }
  querySelector(selector) { return this.querySelectorAll(selector)[0] || null; }
  focus() { this.focused = true; doc.activeElement = this; }
}
const elements = {};
const doc = {
  body: new Element("body"),
  createElement: tag => new Element(tag),
  getElementById: id => elements[id] || null,
  querySelectorAll: () => []
};
doc.activeElement = null;
function element(id, value) {
  const item = new Element("input");
  item.id = id;
  item.value = value || "";
  elements[id] = item;
  return item;
}
const timers = new Map();
let timerId = 0;
const notices = [];
const context = vm.createContext({
  document: doc, toast: element("toast"), UNIT: "cm", ALL: [],
  fmtNum: value => String(value),
  setTimeout: (fn, ms) => { const id = ++timerId; timers.set(id, { fn, ms }); return id; },
  clearTimeout: id => timers.delete(id),
  showToast: text => notices.push(text),
  validateBuilder: () => { if (elements.cSave) elements.cSave.disabled = !!context._pendingPresetSave; },
  updateSaveNamePlaceholder: () => {}, frontLabel: card => card.front,
  _pendingSaveHighlight: false, _pendingSaveAt: 0
});
vm.runInContext(section("  var workflowFeedback = null;", "  // ---- Transient notifications"), context);
vm.runInContext(section("  var _pendingPresetSave = null;", "  // ---- Session state"), context);

// Inline constraints identify the field, reflect the model unit, and remain
// programmatically associated without destroying another description.
assert.equal(context.dimensionRangeMessage("Width", 10, 120), "Width: enter a value between 10 and 120 cm.");
context.UNIT = "in";
assert.equal(context.dimensionRangeMessage("Module 3 width", 8, 48), "Module 3 width: enter a value between 8 and 48 in.");
const root = new Element("div");
const label = root.appendChild(new Element("label"));
const width = label.appendChild(new Element("input"));
width.setAttribute("aria-describedby", "existing-help");
context.markFieldValidation(width, "Module 3 width must be at least 32 in.");
assert.equal(width.getAttribute("aria-invalid"), "true");
assert.match(width.getAttribute("aria-describedby"), /^existing-help workflowFieldError/);
assert.equal(root.querySelector(".workflow-field-error").textContent, "Module 3 width must be at least 32 in.");
context.clearFieldValidation(root);
assert.equal(width.getAttribute("aria-describedby"), "existing-help");
assert.equal(width.getAttribute("aria-invalid"), null);
assert.equal(root.querySelectorAll(".workflow-field-error").length, 0);

// Detached controls can be encountered while the compact shell is moving
// native inputs between detail pages. Validation must remain harmless when no
// label/container is available to receive the inline message.
const detached = new Element("input");
assert.doesNotThrow(() => context.markFieldValidation(detached, "Detached field"));
assert.equal(detached.getAttribute("aria-invalid"), null);
assert.doesNotThrow(() => context.clearFieldValidation({}));

// Placement no longer creates a persistent banner or obscures errors.
const timerCount = timers.size;
context.showPlacementInstructions("Base cabinet is ready to place.");
assert.equal(timers.size, timerCount);
assert.equal(context.workflowFeedback, null);
context.showWorkflowError("Preset was not saved: disk unavailable");
context.showPlacementInstructions("Kitchen Island");
assert.equal(context.workflowFeedback.hidden, false, "stale placement completion cannot hide an error");
assert.equal(context.workflowFeedback.getAttribute("role"), "alert");
context.workflowFeedback.children[1].handlers.click();
assert.equal(context.workflowFeedback.hidden, true);

// A refresh alone never means a preset was saved: require a new ID and the
// submitted name, front, category and physical dimensions.
const name = element("cSaveName", "Oak base");
const button = element("cSave");
const details = element("savePresetDetails");
details.open = true;
const spec = { name: "Oak base", category: "Base", front: "door", width: 600, height: 880, depth: 619 };
const card = { user: true, file: "preset-new", name: "Oak base", category: "Base", front: "door", wmm: 600, hmm: 880, dmm: 619 };
context.ALL = [{ ...card, file: "preset-old" }];
context.beginPresetSave(spec, "Oak base");
assert.equal(button.disabled, true);
assert.equal(name.value, "Oak base");
assert.equal(details.open, true);
assert.equal(notices.length, 0);
assert.equal(context.completePresetSaveFromCatalog(context.ALL), false);
assert.equal(context.completePresetSaveFromCatalog([{ ...card, file: "unrelated", wmm: 800 }]), false);
assert.equal(context.completePresetSaveFromCatalog([{ ...card, name: "Another draft" }]), false);
assert.equal(context.completePresetSaveFromCatalog([card]), true);
assert.equal(name.value, "");
assert.equal(details.open, false);
assert.equal(button.disabled, false);
assert.equal(notices[0], "Preset saved: Oak base");

// Completion cannot erase a newer name; failed or unconfirmed saves preserve
// input and allow a deliberate retry, without reporting success.
name.value = "Oak base";
details.open = true;
context.beginPresetSave(spec, "Oak base");
name.value = "Next cabinet";
assert.equal(context.completePresetSaveFromCatalog([card]), true);
assert.equal(name.value, "Next cabinet");
assert.equal(details.open, true);
context.beginPresetSave(spec, "Next cabinet");
const successCount = notices.length;
context.failPresetSave("Preset was not saved: disk unavailable");
assert.equal(name.value, "Next cabinet");
assert.equal(button.disabled, false);
assert.equal(notices.length, successCount);
context.beginPresetSave(spec, "Next cabinet");
const timeout = timers.get(context._presetSaveTimer);
assert.equal(timeout.ms, 120000);
timeout.fn();
assert.equal(context._pendingPresetSave, null);
assert.equal(name.value, "Next cabinet");
assert.match(context.workflowFeedback.querySelector(".workflow-feedback-detail").textContent, /not been confirmed/);
assert.equal(notices.length, successCount);
assert.equal(context.completePresetSaveFromCatalog([card]), false, "late uncorrelated refresh cannot erase a draft");

// Drive the public Ruby-facing CM.load callback. This catches an acknowledgement
// accidentally wired to a UI render or colour action instead of catalog receipt.
Object.assign(context, {
  window: {}, _autoUnitDefaultsInitialized: true,
  normalizedSinkCard: item => item,
  convertCatalogFilters: () => {},
  setUnitLabels: () => {}, applyUnitsToPhysicalControls: () => {}, applyUnitToEditor: () => {},
  updateUnitAwareDescriptions: () => {}, buildCategoryPills: () => {}, buildFacets: () => {},
  render: () => {}, startModelUnitPolling: () => {}, discardLegacyAutoConfigAutosave: () => {},
  grid: new Element("div")
});
vm.runInContext("window.CM = {" + section("    load: function (list)", "    // Re-read the active SketchUp model unit") + "};", context);
name.value = "Oak base";
context.ALL = [{ ...card, file: "preset-old" }];
context.beginPresetSave(spec, "Oak base");
const beforeCatalog = notices.length;
context.window.CM.load([{ ...card, file: "preset-old", unit: "cm", ufactor: 10, udec: 1 }]);
assert.notEqual(context._pendingPresetSave, null, "unrelated refresh keeps save pending");
assert.equal(notices.length, beforeCatalog);
context.window.CM.load([{ ...card, unit: "cm", ufactor: 10, udec: 1 }]);
assert.equal(context._pendingPresetSave, null);
assert.equal(name.value, "");
assert.equal(notices.length, beforeCatalog + 1);
assert.equal(notices[notices.length - 1], "Preset saved: Oak base");

// Exercise the production Custom validator, including its disabled action and
// focus behavior, rather than merely checking a formatting helper.
const advanced = new Element("div");
elements.advanced = advanced;
function dimensionInput(id, value, min, max, parent) {
  const fieldLabel = parent.appendChild(new Element("label"));
  const input = element(id, value);
  input.min = min;
  input.max = max;
  fieldLabel.appendChild(input);
  return input;
}
const badWidth = dimensionInput("cW", "900", "10", "120", advanced);
dimensionInput("cH", "80", "15", "360", advanced);
dimensionInput("cDcarc", "60", "10", "68", advanced);
element("cWLabel").textContent = "Width";
element("cHLabel").textContent = "Body height";
element("cDLabel").textContent = "Depth";
element("cCreate");
element("cUpdate");
element("builderValidation");
context.UNIT = "cm";
context.regionalNumber = value => parseFloat(value);
context._editingSelection = false;
context._selectionCount = 0;
context.elVal = id => elements[id] ? elements[id].value : "";
vm.runInContext(section("  var PHYSICAL_LENGTH_FIELDS =", "  // Free Design"), context);
vm.runInContext(section("  function validateBuilder(focusFirst)", "  function updateEditingMode()"), context);
assert.equal(context.validateBuilder(true), false);
assert.equal(elements.builderValidation.textContent, "Width: enter a value between 10 and 120 cm.");
assert.equal(badWidth.focused, true);
assert.equal(elements.cCreate.disabled, true);
assert.equal(badWidth.getAttribute("aria-invalid"), "true");

// An undersized double sink identifies its actual module and the necessary
// width in project units, attaches the fix to that field and focuses it.
const island = new Element("div");
elements.islandBuilder = island;
const module1 = dimensionInput("module1", "60", "20", "120", island);
const module2 = dimensionInput("module2", "60", "20", "120", island);
const moduleInputs = [module1, module2];
moduleInputs.forEach(input => { input.className = "island-module-width-input"; });
element("islandValidation");
element("islandCreate");
element("islandUpdate");
doc.querySelectorAll = selector => {
  if (selector === ".island-module-width-input") return moduleInputs;
  if (selector === "#islandBuilder .field-invalid") return island.querySelectorAll(".field-invalid");
  return [];
};
Object.assign(context, {
  ISLAND_RANGES: {}, MM_PER_UNIT: 10,
  _islandState: { cabinet_depth: 600, front_overhang: 20, worktop_depth: 700, waterfall: "none", lamps: false,
    body_height: 800, modules: [{ front: "door", width: 600 }, { front: "door", width: 600, sink_model: "quartz_double_760" }] },
  currentFrontThicknessMm: () => 19,
  islandWaterfallValue: value => value,
  islandWaterfallKnown: () => true,
  islandBooleanKnown: () => true,
  islandModuleCountsValid: () => true,
  islandModuleMinimumBodyMm: () => 0,
  formatLengthMm: value => value / 10 + " cm",
  editorLength: value => value / 10,
  uget: value => value / 10
});
vm.runInContext(section("  function validateIsland(focusFirst)", "  function updateIslandUI()"), context);
assert.equal(context.validateIsland(true), false);
assert.equal(elements.islandValidation.textContent, "Module 2 sink: width must be at least 80 cm.");
assert.equal(module2.focused, true);
assert.equal(module2.getAttribute("aria-invalid"), "true");
assert.equal(module1.getAttribute("aria-invalid"), null);
assert.equal(elements.islandCreate.disabled, true);

// Island rows are rebuilt when their front changes or their lineup order
// changes. Restore keyboard focus by module id plus control identity, rather
// than leaving focus on a detached select/button.
const moduleList = element("islandModuleList");
const islandTypes = [
  { value: "door", label: "Door cabinet" },
  { value: "drawers", label: "Drawer cabinet" },
  { value: "oven_housing", label: "Built-in oven" }
];
Object.assign(context, {
  UNIT: "cm", UNIT_DEC: 1, MM_PER_UNIT: 10,
  ISLAND_MODULE_TYPES: islandTypes,
  ISLAND_OVEN_OPTIONS: [{ value: "generic_oven_600", label: "Standard built-in oven" }],
  ISLAND_SINK_OPTIONS: [{ value: "", label: "No sink" }],
  ISLAND_COOKTOP_OPTIONS: [{ value: "", label: "No cooktop" }],
  _islandState: {
    name: "Focus island", body_height: 800, plinth_h: 80, cabinet_depth: 600,
    worktop_depth: 900, worktop_thickness: 20, waterfall: "none",
    waterfall_height: 880, front_overhang: 20, left_overhang: 0,
    right_overhang: 0, lamps: false,
    modules: [
      { id: "M1", width: 600, front: "door", drawers: 0, shelves: 1, hinge: "left", doors: "single" },
      { id: "M2", width: 600, front: "door", drawers: 0, shelves: 1, hinge: "left", doors: "single" },
      { id: "M3", width: 600, front: "door", drawers: 0, shelves: 1, hinge: "right", doors: "single" }
    ]
  },
  _islandModuleSerial: 4,
  _dmSelection: [],
  dmCopyUiValue: value => value == null ? value : JSON.parse(JSON.stringify(value)),
  islandModuleType: value => islandTypes.some(item => item.value === String(value)) ? String(value) : "door",
  islandModuleSupportsSink: front => ["door", "drawers"].includes(String(front)),
  islandModuleSupportsCooktop: front => ["door", "drawers", "oven_housing"].includes(String(front)),
  islandEnsureApplianceBodyHeight: () => false,
  syncIslandDimensionsFromForm: () => {},
  updateIslandUI: () => {},
  scheduleIslandPreview: () => {},
  glDraw: () => {},
  defaultIslandRecipe: () => ({
    name: "Kitchen Island", body_height: 800, plinth_h: 80, cabinet_depth: 600,
    worktop_depth: 900, worktop_thickness: 20, waterfall: "both",
    waterfall_height: 880, front_overhang: 20, left_overhang: 0,
    right_overhang: 0, lamps: false,
    modules: ["M1", "M2", "M3", "M4"].map(id => ({
      id, width: 600, front: "door", drawers: 0, shelves: 1,
      hinge: "left", doors: "single"
    }))
  })
});
// islandSelect's change handler validates drawer profiles through this helper.
// Keep the extracted harness aligned with production when that helper moves
// independently of the row-rendering section.
vm.runInContext(section("  function islandDrawerProfileSpec(profile, count)", "  function drawerProfileRatios"), context);
vm.runInContext(section("  function islandSelect(options, value, className)", "  function updateIslandEditingMode()"), context);

function islandRow(id) {
  return moduleList.children.find(row => row.dataset.moduleId === id);
}
function nestedControl(root, identity) {
  if (!root) return null;
  if (root.dataset.islandControl === identity) return root;
  for (const child of root.children) {
    const found = nestedControl(child, identity);
    if (found) return found;
  }
  return null;
}
function controlFor(id, identity) {
  return nestedControl(islandRow(id), identity);
}

context.renderIslandModules();
let active = controlFor("M2", "front");
active.focus();
active.value = "drawers";
active.handlers.change();
assert.equal(context._islandState.modules[1].front, "drawers");
assert.equal(doc.activeElement, controlFor("M2", "front"), "front control keeps focus after its row is rebuilt");

active = controlFor("M3", "move-left");
active.focus();
active.handlers.click();
assert.deepEqual(context._islandState.modules.map(item => item.id), ["M1", "M3", "M2"]);
assert.equal(doc.activeElement, controlFor("M3", "move-left"), "reordered module keeps focus on the same action");

// Removing a module and resetting the whole draft each expose one non-modal
// Undo action. Restoring also recovers the module serial, selection, and the
// exact row control that invoked removal.
vm.runInContext("var toastTimer = null; var toastActionSerial = 0;", context);
vm.runInContext(section("  function showToast(msg)", "  // SketchUp releases backed by Chromium 52"), context);
context.dmIslandModuleById = id => context._islandState.modules.find(item => item.id === String(id)) || null;
context.dmIslandModuleIndex = id => context._islandState.modules.findIndex(item => item.id === String(id));
context.dmIsSelected = id => context._dmSelection.includes(String(id));
context.dmClearSelection = () => { context._dmSelection = []; };
context.dmIslandRefresh = () => {
  context.renderIslandModules();
  context.updateIslandUI();
  context.scheduleIslandPreview();
};
context.applyUnitToIslandEditor = () => {
  context.renderIslandModules();
  context.updateIslandUI();
};
vm.runInContext(section("  function dmIslandRemoveModule(id)", "  function dmIslandUniversalActionVisible"), context);
vm.runInContext(section("  function dmIslandReset()", "  var islandReset ="), context);

context._dmSelection = ["M3"];
context._islandModuleSerial = 7;
active = controlFor("M3", "remove");
active.focus();
active.handlers.click();
assert.deepEqual(context._islandState.modules.map(item => item.id), ["M1", "M2"]);
assert.deepEqual(context._dmSelection, []);
assert.equal(doc.activeElement, islandRow("M2"), "removal moves focus to the adjacent module row");
assert.equal(context.toast.hidden, false);
assert.match(context.toast.children[0].textContent, /Removed M3/);
let undo = context.toast.children.find(child => child.textContent === "Undo");
assert.ok(undo, "module removal offers Undo in the status toast");
assert.ok(Array.from(timers.values()).some(timer => timer.ms === 8000), "Undo remains available longer than an ordinary toast");
undo.focus();
const undoExpiryEntry = Array.from(timers.entries()).find(([, timer]) => timer.ms === 8000);
assert.ok(undoExpiryEntry, "Undo has an expiry timer");
timers.delete(undoExpiryEntry[0]);
undoExpiryEntry[1].fn();
assert.equal(context.toast.hidden, false, "focused Undo remains available when its first timer expires");
assert.ok(Array.from(timers.values()).some(timer => timer.ms === 2000), "focused Undo schedules a later expiry check");
undo.handlers.click();
assert.deepEqual(context._islandState.modules.map(item => item.id), ["M1", "M3", "M2"]);
assert.deepEqual(context._dmSelection, ["M3"]);
assert.equal(context._islandModuleSerial, 7);
assert.equal(doc.activeElement, controlFor("M3", "remove"), "Undo returns focus to the restored remove control");

context._islandState.name = "Recover this draft";
context._islandState.modules = context._islandState.modules.slice(0, 2);
context._islandModuleSerial = 9;
context.renderIslandModules();
const resetButton = element("islandReset");
resetButton.focus();
context.dmIslandReset();
assert.equal(context._islandState.modules.length, 4);
undo = context.toast.children.find(child => child.textContent === "Undo");
assert.ok(undo, "reset offers Undo in the same non-modal notice");
undo.handlers.click();
assert.equal(context._islandState.name, "Recover this draft");
assert.deepEqual(context._islandState.modules.map(item => item.id), ["M1", "M3"]);
assert.equal(context._islandModuleSerial, 9);
assert.equal(doc.activeElement, resetButton, "reset Undo returns focus to the reset control");

console.log("workflow_ux_test: validation, persistent feedback, island Undo/focus and save acknowledgement passed");
