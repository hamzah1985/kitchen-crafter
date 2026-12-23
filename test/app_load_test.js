// Load-time smoke test for html/app.js.
//
// The unit tests in dm_math_test.js extract individual functions and evaluate
// them in isolation, so they cannot see initialisation ORDER. B172 shipped a
// crash exactly there: setWorkflow() runs during start-up and reached a `var`
// whose assignment lives 4,700 lines further down, so it was still undefined,
// the script threw, and the catalog never loaded. Nothing in the suite noticed.
//
// This test executes the whole file against a minimal DOM and fails if it
// throws, so any "dies on load" regression is caught without SketchUp.
'use strict';

const fs = require('fs');
const path = require('path');
const assert = require('assert');
const vm = require('vm');

const SOURCE_PATH = path.join(__dirname, '..', 'kitchen_crafter', 'html', 'app.js');
const SOURCE = fs.readFileSync(SOURCE_PATH, 'utf8');
const CONTEXT_MENU_CONTRACT_PATH = path.join(
  __dirname, '..', 'kitchen_crafter', 'context_menu_contract.json');
const CONTEXT_MENU_CONTRACT = JSON.parse(fs.readFileSync(CONTEXT_MENU_CONTRACT_PATH, 'utf8'));
const FREEFORM_SOURCE_PATH = path.join(
  __dirname, '..', 'kitchen_crafter', 'html', 'freeform_scene.js');
const FREEFORM_SOURCE = fs.readFileSync(FREEFORM_SOURCE_PATH, 'utf8');

// Export a few closure-only functions in this test VM. Production app.js keeps
// them private; the hook lets this harness exercise the real multi-tab handoff
// instead of approximating it with source-text assertions.
function instrumentSource(source) {
  const close = '\n})();';
  const at = source.lastIndexOf(close);
  assert.ok(at >= 0, 'app.js no longer ends with its expected IIFE');
  const hook = `
  window.__kcsAppTest = {
    scrollDialogTop: scrollDialogTop,
    dmEditInCustom: dmEditInCustom,
    dmApplyCustomToSet: dmApplyCustomToSet,
    dmSetOpenAmount: dmSetOpenAmount,
    dmOpenableIds: dmOpenableIds,
    dmDetailedInteriorsOn: dmDetailedInteriorsOn,
    dmQuickFrontOptions: dmQuickFrontOptions,
    dmQuickFrontCard: dmQuickFrontCard,
    loadCardIntoBuilder: loadCardIntoBuilder,
    buildCustomSpec: buildCustomSpec,
    validateBuilder: validateBuilder,
    scheduleCustomPreview: scheduleCustomPreview,
    cardSilhouette: cardSilhouette,
    frontLabel: frontLabel,
    dimsLine: dimsLine,
    dmModuleFromCard: dmModuleFromCard,
    dmCardIsExplicitBaseBlindProduct: dmCardIsExplicitBaseBlindProduct,
    dmPreserveExplicitBaseBlindProductEnvelope: dmPreserveExplicitBaseBlindProductEnvelope,
    dmFreeformPlacementFromCard: dmFreeformPlacementFromCard,
    dmCardIsStructuralBlind: dmCardIsStructuralBlind,
    dmCardIsListed: dmCardIsListed,
    dmCardIsDroppable: dmCardIsDroppable,
    supportedWallBlindDoorWidth: supportedWallBlindDoorWidth,
    applyCustomWallBlindSpec: applyCustomWallBlindSpec,
    dmRenderCatalogRail: dmRenderCatalogRail,
    dmShowFitHint: dmShowFitHint,
    dmUseStructuralBlindCard: dmUseStructuralBlindCard,
    dmSetInteriorShelves: dmSetInteriorShelves,
    dmApplyInspectorWidth: dmApplyInspectorWidth,
    dmApplyInspectorHeight: dmApplyInspectorHeight,
    dmApplyInspectorDepth: dmApplyInspectorDepth,
    dmResizeFromSketchUp: dmResizeFromSketchUp,
    dmSetOvenProduct: dmSetOvenProduct,
    assertConfiguratorRecipeShape: assertConfiguratorRecipeShape,
    dmSetFinishingPart: dmSetFinishingPart,
    dmStandaloneActionMutation: dmStandaloneActionMutation,
    dmRenderPlanSketch: dmRenderPlanSketch,
    dmPlanDraftRecipe: dmPlanDraftRecipe,
    dmPlanEntries: dmPlanEntries,
    dmPlanMakeProjection: dmPlanMakeProjection,
    dmShowViewportMenu: dmShowViewportMenu,
    dmShowCatalogViewportMenu: dmShowCatalogViewportMenu,
    dmShowIslandViewportMenu: dmShowIslandViewportMenu,
    dmIslandModuleById: dmIslandModuleById,
    dmIslandBeginPointer: dmIslandBeginPointer,
    dmIslandReorderModules: dmIslandReorderModules,
    dmIslandSetFront: dmIslandSetFront,
    dmIslandSetSink: dmIslandSetSink,
    dmIslandSetCooktop: dmIslandSetCooktop,
    dmIslandSetApplianceModel: dmIslandSetApplianceModel,
    dmIslandSetLamps: dmIslandSetLamps,
    islandLampCountForWidth: islandLampCountForWidth,
    islandLampCount: islandLampCount,
    islandLampLayoutAvailable: islandLampLayoutAvailable,
    buildIslandRecipe: buildIslandRecipe,
    normalizeIslandRecipe: normalizeIslandRecipe,
    validateIsland: validateIsland,
    dmSetCatalogPreviewOptions: dmSetCatalogPreviewOptions,
    dmCatalogPreviewOptions: dmCatalogPreviewOptions,
    catalogPreviewState: function () {
      return {
        card: _catalogPreviewCard,
        dirty: _catalogPreviewDirty,
        overrides: dmCopyUiValue(_catalogPreviewOptionOverrides),
        spec: dmCopyUiValue(_previewSpec)
      };
    },
    customBlindIdentity: function () {
      return {
        baseProfile: _customBaseBlindProfile,
        baseProduct: _customBaseBlindProduct,
        wallProfile: _customWallBlindProfile,
        wallProduct: _customWallBlindProduct
      };
    },
    restoreCardBuilderState: restoreCardBuilderState,
    cloneRow: cloneRow,
    finishState: function () {
      return {
        style: STYLE,
        finish: dmCopyUiValue(finish),
        slots: dmCopyUiValue(finishSlots),
        modifiedInPlugin: finishModifiedInPlugin,
        currentOptions: dmCopyUiValue(currentOpts())
      };
    },
    dmShowCustomViewportMenu: dmShowCustomViewportMenu,
    dmSetCustomOpenAmount: dmSetCustomOpenAmount,
    dmSetCustomFront: dmSetCustomFront,
    dmCatalogStandaloneAdapter: dmCatalogStandaloneAdapter,
    dmCustomStandaloneAdapter: dmCustomStandaloneAdapter,
    dmShowMenu: dmShowMenu,
    dmConfiguratorStandaloneAdapter: typeof dmConfiguratorStandaloneAdapter === 'function'
      ? dmConfiguratorStandaloneAdapter : null,
    dmBuildStandaloneCabinetMenu: dmBuildStandaloneCabinetMenu,
    dmDuplicateModule: dmDuplicateModule,
    ffOpenPosition: ffOpenPosition,
    autoMarkManual: autoMarkManual,
    autoApplyLiveBuildSettings: autoApplyLiveBuildSettings,
    autoRefreshWorkCenters: autoRefreshWorkCenters,
    autoRecipe: autoRecipe,
    autoBaseStorageFrontValue: autoBaseStorageFrontValue,
    autoRequestFromRecipe: autoRequestFromRecipe,
    autoRoomSideConfirmationRequired: autoRoomSideConfirmationRequired,
    autoSelectedLinesConfirmed: autoSelectedLinesConfirmed,
    autoManualRunsPayload: autoManualRunsPayload,
    autoPlanRequest: function () { return _autoPlanRequest; },
    autoPlanningError: function () { return _autoPlanningError; },
    autoPending: function () { return !!_autoState.pending; },
    catalogState: function () {
      return { received: !!catalogReceived, stalled: !!_catalogStallShown };
    },
    dmMenuElement: dmMenuElement,
    dmOpenMenuAt: dmOpenMenuAt,
    dmHideMenu: dmHideMenu,
    dmSelectOnly: dmSelectOnly,
    dmClearSelection: dmClearSelection,
    dmSetReplaceMode: dmSetReplaceMode,
    dmRenderInspector: dmRenderInspector,
    dmApplyCatalogReplacement: dmApplyCatalogReplacement,
    ffAcceptGuide: ffAcceptGuide,
    dmApplyRemoval: dmApplyRemoval,
    dmCommitMoveTarget: dmCommitMoveTarget,
    dmMoveSelectionToRun: dmMoveSelectionToRun,
    dmUndoStep: dmUndoStep,
    dmRedoStep: dmRedoStep,
    dmClearHistory: dmClearHistory,
    dmSnapshot: dmSnapshot,
    dmRestore: dmRestore,
    dmResizeRun: dmResizeRun,
    dmTallIntervals: dmTallIntervals,
    dmRefuseOrExtend: dmRefuseOrExtend,
    dmAddHood: dmAddHood,
    dmRemoveHood: dmRemoveHood,
    targetSpans: function () { return autoConfigClone(_autoState.targetSpans || {}); },
    setTargetSpans: function (value) { _autoState.targetSpans = autoConfigClone(value || {}); },
    historyDepths: function () { return { undo: _dmUndo.length, redo: _dmRedo.length }; },
    menuRestoreIds: function () { return Object.keys(_dmConfiguratorMenuRestores).sort(); },
    transientManipulationState: function () {
      return { replaceTarget: _dmReplaceTarget, replaceFilter: _dmReplaceFilter,
        dragging: !!_dmDrag, cardDragging: !!_dmCardDrag, planDragging: !!_dmPlanDrag };
    },
    selection: function () { return _dmSelection.slice(); },
    setSelection: function (ids) { _dmSelection = (ids || []).slice(); },
    dmActiveRecipe: dmActiveRecipe,
    dmLoadedRecipe: dmLoadedRecipe,
    workflow: function () { return _workflow; },
    editingModule: function () { return _dmEditingModule; },
    selectionEditModes: function () {
      return { cabinet: !!_editingSelection, island: !!_editingIslandSelection };
    },
    autoEditing: function () { return _autoEditing; },
    autoEditTargetToken: function () { return _autoEditTargetToken; },
    autoBuildDispatchPending: function () { return _autoBuildDispatchPending; },
    autoBuildPayload: autoBuildPayload,
    schedulePreview: schedulePreview,
    scheduleAuto3dPreview: scheduleAuto3dPreview,
    scheduleNativeViewportPreview: scheduleNativeViewportPreview,
    glTextureLimit: glTextureLimit,
    previewPolicy: function () {
      return {
        viewport: !!_autoViewportPreviewEnabled,
        detailedEnabled: !!_autoDetailed3dEnabled,
        detailedLive: !!_autoDetailed3dLive,
        detailedDirty: !!_autoDetailed3dDirty,
        detailedRequest: _autoDetailed3dRequestGeneration,
        layers: autoConfigClone(_autoPreviewLayers),
        opacity: _autoPreviewOpacity
      };
    },
    previewState: function () {
      return {
        generation: _previewGeneration,
        acceptedGeneration: _previewAcceptedGeneration,
        data: _dmLastPreviewData,
        loading: !document.getElementById("viewloading").hidden
      };
    },
    selectedLineData: function () { return _autoSelectedLineData; },
    clearSelectedLineSource: clearSelectedLineSource,
    ffUpdateScene: ffUpdateScene,
    ffLeaveGuidesOpen: ffLeaveGuidesOpen,
    formatLengthMm: formatLengthMm,
    formatDimensionsMm: formatDimensionsMm,
    formatRangeMm: formatRangeMm,
    formatDiameterMm: formatDiameterMm,
    formatRadiusMm: formatRadiusMm,
    catalogDisplayName: catalogDisplayName
  };
`;
  return source.slice(0, at) + hook + source.slice(at);
}

const INSTRUMENTED_SOURCE = instrumentSource(SOURCE);

// ---- the smallest DOM app.js can start against ----------------------------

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
    hasAttribute() { return false; },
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
    focus() {}, blur() {}, click() {}, scrollIntoView() {},
    closest() { return null; }, contains() { return false; },
    insertAdjacentHTML() {}, cloneNode() { return makeEl(tag); },
    setSelectionRange() {}, select() {}
  };
  return node;
}

function makeDocument() {
  const byId = Object.create(null);
  // These values come from dialog.html. The harness does not parse that file,
  // so seed the one recommendation field app.js reads during a fresh workflow
  // start instead of modelling a blank number input that cannot occur on load.
  const initialValues = { autoRunLength: '300' };
  const doc = {
    // Any id resolves to a stable stub, so unguarded lookups behave like a
    // fully-populated dialog rather than exploding on null.
    getElementById(id) {
      if (!byId[id]) {
        byId[id] = makeEl('div');
        if (Object.prototype.hasOwnProperty.call(initialValues, id)) {
          byId[id].value = initialValues[id];
        }
      }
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
  return doc;
}

function makeSandbox(locale) {
  const store = Object.create(null);
  const bridgeCalls = [];
  const win = {
    devicePixelRatio: 1, innerWidth: 1400, innerHeight: 900,
    addEventListener() {}, removeEventListener() {},
    requestAnimationFrame(fn) { return 0; },   // never actually run a frame
    cancelAnimationFrame() {},
    setTimeout() { return 0; }, clearTimeout() {},
    setInterval() { return 0; }, clearInterval() {},
    matchMedia() { return { matches: false, addListener() {}, addEventListener() {} }; },
    getComputedStyle() { return { getPropertyValue() { return ''; } }; },
    localStorage: {
      getItem(k) { return k in store ? store[k] : null; },
      setItem(k, v) { store[k] = String(v); },
      removeItem(k) { delete store[k]; }
    },
    navigator: {
      userAgent: 'node', platform: 'test',
      language: locale || 'en-US', languages: [locale || 'en-US']
    },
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
    cm_build() { bridgeCalls.push(['build'].concat(Array.from(arguments))); },
    cm_update() { bridgeCalls.push(['update'].concat(Array.from(arguments))); }
  };
  win.__bridgeCalls = bridgeCalls;
  win.document = makeDocument();
  win.window = win;
  win.self = win;
  win.globalThis = win;
  win.parent = win;
  win.top = win;
  return win;
}

function bootFreshSandbox(locale, beforeBoot) {
  const fresh = makeSandbox(locale);
  if (beforeBoot) beforeBoot(fresh);
  const context = vm.createContext(fresh);
  new vm.Script(FREEFORM_SOURCE, { filename: 'freeform_scene.js' })
    .runInContext(context, { timeout: 20000 });
  new vm.Script(INSTRUMENTED_SOURCE, { filename: 'app.js' })
    .runInContext(context, { timeout: 20000 });
  fresh.CM.setContextMenuContract(CONTEXT_MENU_CONTRACT);
  return fresh;
}

// ---- run it ---------------------------------------------------------------

let passed = 0;
function test(name, fn) {
  try { fn(); passed++; }
  catch (err) {
    console.error('FAIL: ' + name + '\n  ' + (err && err.message));
    if (err && err.stack) console.error(err.stack.split('\n').slice(1, 4).join('\n'));
    process.exitCode = 1;
  }
}

const sandbox = makeSandbox();

test('app.js executes to completion without throwing', () => {
  const context = vm.createContext(sandbox);
  // Match dialog.html: the free-design contract is loaded immediately before
  // app.js and is therefore available during Configurator interactions.
  new vm.Script(FREEFORM_SOURCE, { filename: 'freeform_scene.js' })
    .runInContext(context, { timeout: 20000 });
  // Run with a filename so a stack trace points at a real line.
  const script = new vm.Script(INSTRUMENTED_SOURCE, { filename: 'app.js' });
  script.runInContext(context, { timeout: 20000 });
  assert.strictEqual(sandbox.CM.setContextMenuContract(CONTEXT_MENU_CONTRACT), true,
    'the shared context-menu contract was rejected at browser ingress');
});

test('a rejecting ResizeObserver falls back without aborting the dialog', () => {
  assert.doesNotThrow(() => bootFreshSandbox('en-US', (fresh) => {
    fresh.ResizeObserver = function () {
      this.observe = function () {
        throw new TypeError('observer target rejected by embedded Chromium');
      };
    };
  }));
});

test('old-Chromium workflow handoffs fall back when Element.scrollTo is absent', () => {
  const api = sandbox.__kcsAppTest;
  const legacyScroller = { scrollTop: 73 };
  api.scrollDialogTop(legacyScroller);
  assert.strictEqual(legacyScroller.scrollTop, 0,
    'the CEF52 fallback did not reset scrollTop');

  let numericCall = null;
  api.scrollDialogTop({
    scrollTop: 44,
    scrollTo(first, second) {
      if (typeof first === 'object') throw new TypeError('object overload unsupported');
      numericCall = [first, second];
    }
  });
  assert.deepStrictEqual(numericCall, [0, 0],
    'an engine with only the numeric scrollTo overload was not supported');
  assert.strictEqual((SOURCE.match(/scrollDialogTop\(scroller\);/g) || []).length, 4,
    'a workflow handoff bypasses the old-Chromium scroll helper');
});

test('contract actions without deactivation clears remain callable', () => {
  const action = { deactivate: {}, activate: {} };
  assert.doesNotThrow(() => sandbox.__kcsAppTest.dmStandaloneActionMutation(action, false));
  assert.strictEqual(
    sandbox.__kcsAppTest.dmStandaloneActionMutation(action, false).clears.length,
    0
  );
});

test('legacy row lock values do not become truthy by string coercion', () => {
  const api = sandbox.__kcsAppTest;
  assert.strictEqual(api.cloneRow({ type: 'door', h: 400, locked: 'false' }).locked, false);
  assert.strictEqual(api.cloneRow({ type: 'door', h: 400, locked: 'true' }).locked, true);
});

test('general settings persist theme and model detail while the viewer stays high quality', () => {
  const nativeDetails = [];
  const fresh = bootFreshSandbox('en-US', (pending) => {
    // A previous version persisted this choice. It must no longer affect the
    // retained viewer after the setting and Low control are removed.
    pending.localStorage.setItem('kcs_preview_quality', 'performance');
    pending.sketchup.cm_set_native_hide_interior = function (value) {
      nativeDetails.push(value);
    };
  });
  const root = fresh.document.documentElement;
  const theme = fresh.document.getElementById('themePreference');
  const detail = fresh.document.getElementById('modelDetail');
  const hiddenInterior = fresh.document.getElementById('hideInterior');

  assert.strictEqual(theme.value, 'light');
  assert.strictEqual(root.getAttribute('data-theme-choice'), 'light');
  assert.strictEqual(root.getAttribute('data-theme'), 'light');
  theme.value = 'dark';
  theme.fire('change');
  assert.strictEqual(fresh.localStorage.getItem('kcs_theme'), 'dark');
  assert.strictEqual(root.getAttribute('data-theme'), 'dark');

  assert.strictEqual(detail.value, 'lightweight');
  assert.strictEqual(nativeDetails[0], true,
    'the native line tool must start with the lightweight preference');
  detail.value = 'detailed';
  detail.fire('change');
  assert.strictEqual(hiddenInterior.checked, false);
  assert.strictEqual(fresh.localStorage.getItem('kcs_hide_interior'), null, 'draft edits must not save defaults');
  assert.strictEqual(nativeDetails[nativeDetails.length - 1], false);
  detail.value = 'lightweight';
  detail.fire('change');
  assert.strictEqual(hiddenInterior.checked, true);
  assert.strictEqual(fresh.localStorage.getItem('kcs_hide_interior'), null);
  fresh.CM.settingsDefaults({ interiors: true, appliances: false });
  assert.strictEqual(fresh.localStorage.getItem('kcs_hide_interior'), '0');
  assert.strictEqual(hiddenInterior.checked, true, 'saving defaults must not change the draft');
  assert.strictEqual(nativeDetails[nativeDetails.length - 1], true);

  assert.strictEqual(fresh.__kcsAppTest.glTextureLimit(), 1024);
});

test('lightweight detail hides opening controls and right-click actions', () => {
  const fresh = bootFreshSandbox('en-US');
  const api = fresh.__kcsAppTest;
  const detail = fresh.document.getElementById('modelDetail');
  const open = fresh.document.getElementById('openAmt');
  const recipe = {
    schema_id: 'kcs.auto_layout_recipe', recipe_version: 2,
    runs: [{ id: 'A', kind: 'wall', clear_length_mm: 600,
      levels: { base: { module_ids_start_to_end: ['A1'] } } }],
    modules: [{ id: 'A1', run_id: 'A', level: 'base', kind: 'storage',
      front: 'door', width_mm: 600, height_mm: 880, depth_mm: 619 }],
    build_settings: { builder_options: { open: 0, hide_interior: true },
      resolved_dimensions: { base_height_mm: 880, cabinet_depth_mm: 619 } }
  };

  assert.strictEqual(detail.value, 'lightweight');
  assert.strictEqual(open.disabled, true);
  assert.strictEqual(api.dmDetailedInteriorsOn(), false);
  assert.strictEqual(fresh.CM.loadAutoForEdit({
    recipe, run_length: 600, shape: 'straight'
  }), true);
  api.dmSetOpenAmount(['A1'], 100);
  assert.strictEqual(recipe.modules[0].open, undefined,
    'a lightweight direct opening mutation was not blocked');

  resetMenu(api);
  api.dmShowViewportMenu(120, 120);
  let labels = normalizedMenuButtonLabels(api.dmMenuElement());
  assert.ok(!labels.includes('Open all cabinets') && !labels.includes('Close all cabinets'),
    'lightweight kitchen-root menu still exposes open-all actions');
  assert.ok(!labels.includes('Open catalog rail'),
    'native Settings still exposes the retired catalog-rail action');
  ['dmInspWidth', 'dmInspHeight', 'dmInspDepth'].forEach((id) => {
    fresh.document.getElementById(id).parentNode = makeEl('label');
  });
  api.dmSelectOnly('A1');
  resetMenu(api);
  api.dmShowMenu(120, 120, 'A1');
  labels = normalizedMenuButtonLabels(api.dmMenuElement());
  assert.ok(!labels.includes('Open selected cabinet') && !labels.includes('Close selected cabinet'),
    'lightweight Configurator menu still exposes selected opening actions');

  fresh.document.getElementById('workflowCustom').fire('click');
  configureStandaloneCustom('Base', 'door', fresh, false);
  resetMenu(api);
  api.dmShowCustomViewportMenu(120, 120);
  labels = normalizedMenuButtonLabels(api.dmMenuElement());
  assert.ok(!labels.includes('Open cabinet') && !labels.includes('Close cabinet'),
    'lightweight Custom menu still exposes cabinet opening actions');
  api.dmSetCustomOpenAmount(100);
  assert.strictEqual(String(open.value), '0',
    'lightweight Custom opening bypassed the disabled control');

  fresh.document.getElementById('workflowIsland').fire('click');
  resetMenu(api);
  api.dmShowIslandViewportMenu(120, 120);
  labels = normalizedMenuButtonLabels(api.dmMenuElement());
  assert.ok(!labels.includes('Open all island cabinets') &&
    !labels.includes('Close all island cabinets'),
    'lightweight Island menu still exposes open-all actions');

  detail.value = 'detailed';
  detail.fire('change');
  assert.strictEqual(open.disabled, false);
  assert.strictEqual(api.dmDetailedInteriorsOn(), true);
  fresh.document.getElementById('workflowAuto').fire('click');
  resetMenu(api);
  api.dmShowViewportMenu(120, 120);
  labels = normalizedMenuButtonLabels(api.dmMenuElement());
  assert.ok(labels.includes('Open all cabinets') && labels.includes('Close all cabinets'),
    'detailed kitchen-root menu did not restore opening actions');
});

test('native settings remember the default catalog refrigerator for new kitchens', () => {
  const fresh = bootFreshSandbox('en-US', (pending) => {
    pending.localStorage.setItem('kcs_auto_default_fridge_model', 'top_freezer_700');
  });
  const model = fresh.document.getElementById('autoFridgeModel');

  assert.strictEqual(model.value, 'top_freezer_700');
  assert.strictEqual(fresh.__kcsAppTest.autoRecipe().fridge_model, 'top_freezer_700');

  model.value = 'freestanding_fridge_836';
  model.fire('change');
  assert.strictEqual(
    fresh.localStorage.getItem('kcs_auto_default_fridge_model'),
    'freestanding_fridge_836'
  );

  // Opening a saved recipe is allowed to show that kitchen's own appliance,
  // but the next distinct line graph must start from the remembered default.
  model.value = 'integrated_fridge_freezer_540';
  assert.strictEqual(
    fresh.localStorage.getItem('kcs_auto_default_fridge_model'),
    'freestanding_fridge_836'
  );
  fresh.CM.setSelectedLineData({
    display_label: 'linear',
    runs: [{ id: 'A', kind: 'wall', clear_length_mm: 3000 }],
    topology: { label: 'linear' }
  });
  assert.strictEqual(model.value, 'freestanding_fridge_836');
  assert.strictEqual(fresh.__kcsAppTest.autoRecipe().fridge_model, 'freestanding_fridge_836');

  const invalid = bootFreshSandbox('en-US', (pending) => {
    pending.localStorage.setItem('kcs_auto_default_fridge_model', 'under_counter_fridge');
  });
  assert.strictEqual(
    invalid.document.getElementById('autoFridgeModel').value,
    'integrated_fridge_freezer_540',
    'an unsupported stored product must fall back to the safe integrated default'
  );
});

test('base storage front defaults safely and persists to browser and native preview', () => {
  const nativeChoices = [];
  const fresh = bootFreshSandbox('en-US', (pending) => {
    pending.sketchup.cm_set_native_base_storage_front = function (value) {
      nativeChoices.push(value);
    };
  });
  const control = fresh.document.getElementById('autoBaseStorageFront');

  assert.strictEqual(control.value, 'drawers');
  assert.strictEqual(fresh.__kcsAppTest.autoRecipe().base_storage_front, 'drawers');
  assert.deepStrictEqual(nativeChoices, ['drawers']);

  control.value = 'drawer_door';
  control.fire('change');
  assert.strictEqual(fresh.localStorage.getItem('kcs_auto_base_storage_front'), 'drawer_door');
  assert.strictEqual(fresh.__kcsAppTest.autoRecipe().base_storage_front, 'drawer_door');
  assert.strictEqual(nativeChoices[nativeChoices.length - 1], 'drawer_door');

  const stored = bootFreshSandbox('en-US', (pending) => {
    pending.localStorage.setItem('kcs_auto_base_storage_front', 'doors');
  });
  assert.strictEqual(stored.document.getElementById('autoBaseStorageFront').value, 'doors');
  assert.strictEqual(stored.__kcsAppTest.autoRecipe().base_storage_front, 'doors');

  const invalid = bootFreshSandbox('en-US', (pending) => {
    pending.localStorage.setItem('kcs_auto_base_storage_front', 'curtains');
  });
  assert.strictEqual(invalid.document.getElementById('autoBaseStorageFront').value, 'drawers');
  assert.strictEqual(invalid.__kcsAppTest.autoBaseStorageFrontValue(false), 'drawers');
});

test('native planner settings enter the authoritative PlanningRequest payload', () => {
  const fresh = bootFreshSandbox('en-US');
  const values = {
    autoWorkZoneArrangement: 'cold_hot',
    // Simulate stale script state: the fixed rule must not trust the select.
    autoOvenGap: 'adjacent',
    autoHoodType: 'exterior',
    autoDishwasherPolicy: 'include',
    autoLayoutPriority: 'prep',
    autoCornerAccess: '300',
    autoBaseStorageFront: 'drawer_door'
  };
  Object.keys(values).forEach(function (id) {
    fresh.document.getElementById(id).value = values[id];
  });

  const request = fresh.__kcsAppTest.autoRecipe();
  assert.deepStrictEqual(JSON.parse(JSON.stringify({
    sink_leg: request.sink_leg,
    cooking_leg: request.cooking_leg,
    oven_sink_gap: request.oven_sink_gap,
    hood_type: request.hood_type,
    dishwasher_policy: request.dishwasher_policy,
    layout_priority: request.layout_priority,
    corner_access: request.corner_access,
    base_storage_front: request.base_storage_front
  })), {
    sink_leg: 'short',
    cooking_leg: 'long',
    oven_sink_gap: 'one_cabinet',
    hood_type: 'exterior',
    dishwasher_policy: 'include',
    layout_priority: 'prep',
    corner_access: '300',
    base_storage_front: 'drawer_door'
  });
});

test('L work-zone setting maps relationship names to legacy planner legs', () => {
  const fresh = bootFreshSandbox('en-US');
  const arrangement = fresh.document.getElementById('autoWorkZoneArrangement');
  const cases = {
    auto: ['auto', 'auto'],
    cold_wet: ['long', 'short'],
    cold_hot: ['short', 'long'],
    wet_hot: ['short', 'short']
  };

  Object.keys(cases).forEach(function (value) {
    arrangement.value = value;
    const request = fresh.__kcsAppTest.autoRecipe();
    assert.deepStrictEqual(
      [request.sink_leg, request.cooking_leg], cases[value], value
    );
    assert.deepStrictEqual([
      fresh.document.getElementById('autoSinkLeg').value,
      fresh.document.getElementById('autoCookingLeg').value
    ], cases[value], value + ' did not synchronize the compatibility fields');
  });
});

test('the visible finish swatch opens the real color input', () => {
  const swatch = sandbox.document.getElementById('finishSwatch');
  const picker = sandbox.document.getElementById('finishPick');
  let clicks = 0;
  picker.click = function () { clicks += 1; };
  swatch.fire('click');
  assert.strictEqual(clicks, 1,
    'the keyboard-focusable swatch did not activate the transparent color input');
});

test('current wall blind custom specs preserve only the 300 and 400 mm door variants', () => {
  const fresh = bootFreshSandbox('en-US');
  const api = fresh.__kcsAppTest;
  assert.strictEqual(api.supportedWallBlindDoorWidth(300), 300);
  assert.strictEqual(api.supportedWallBlindDoorWidth(400), 400);
  assert.strictEqual(api.supportedWallBlindDoorWidth(350), null);

  const narrow = api.applyCustomWallBlindSpec({ front: 'blind', width: 300 });
  assert.strictEqual(narrow.blind_door_width, 300);
  assert.strictEqual(narrow.cover_panel_fixed_cut_width, 498);
  assert.deepStrictEqual(
    [narrow.width, narrow.height, narrow.depth, narrow.corner_projection],
    [875, 800, 389, 475]
  );

  const unsupported = api.applyCustomWallBlindSpec({ front: 'blind', width: 350 });
  assert.strictEqual(unsupported.blind_door_width, 400);
  assert.strictEqual(unsupported.cover_panel_fixed_cut_width, 398);
});

test('loading a native-textured selection shows the plugin default without applying it', () => {
  const fresh = bootFreshSandbox('en-US');
  const calls = [];
  fresh.sketchup.cm_update_settings = function () {
    calls.push(Array.from(arguments));
  };
  fresh.CM.loadForEdit({
    category: 'Base', front: 'door', width: 600, height: 880, depth: 619,
    plinth_h: 80, front_thickness: 19, shelves: 1, hinge: 'left',
    doors: 'single', drawers: 3, mat_mode: 'fronts_only',
    finish_scope: 'fronts_only', finish_ui_managed: false,
    ftype: 'color', fvalue: '#F5F2ED',
    finish_slots: {
      fronts_only: { type: 'color', value: '#F5F2ED', color: '#F5F2ED', label: 'Matt White' }
    }
  }, 1);

  let state = fresh.__kcsAppTest.finishState();
  assert.strictEqual(state.finish.type, 'color');
  assert.strictEqual(state.finish.value, '#F5F2ED');
  assert.strictEqual(state.modifiedInPlugin, false);
  assert.strictEqual(state.currentOptions.preserve_native_finish, true);

  fresh.document.getElementById('finishUpdate').fire('click');
  assert.strictEqual(calls.length, 1);
  let options = JSON.parse(calls[0][2]);
  assert.strictEqual(options.preserve_native_finish, true,
    'an untouched loaded finish would overwrite the native texture');
  assert.strictEqual(options.finish_modified_in_plugin, false);

  const picker = fresh.document.getElementById('finishPick');
  picker.value = '#1b3a5c';
  picker.fire('input');
  state = fresh.__kcsAppTest.finishState();
  assert.strictEqual(state.modifiedInPlugin, true);
  assert.strictEqual(state.currentOptions.preserve_native_finish, false);

  fresh.document.getElementById('finishUpdate').fire('click');
  options = JSON.parse(calls[1][2]);
  assert.strictEqual(options.preserve_native_finish, false);
  assert.strictEqual(options.finish_modified_in_plugin, true);
});

test('updating a loaded unequal drawer stack preserves its profile', () => {
  const fresh = bootFreshSandbox('en-US');
  fresh.CM.loadForEdit({
    category: 'Base', front: 'drawers', width: 600, height: 880, depth: 619,
    plinth_h: 80, front_thickness: 19, shelves: 0, hinge: 'left',
    doors: 'auto', drawers: 3, drawer_profile: '25_25_50'
  }, 1);

  assert.strictEqual(
    fresh.__kcsAppTest.finishState().currentOptions.drawer_profile,
    '25_25_50'
  );
  fresh.document.getElementById('cUpdate').fire('click');
  const update = fresh.__bridgeCalls.filter((call) => call[0] === 'update').pop();
  assert.ok(update, 'the loaded selection did not dispatch an update');
  assert.strictEqual(JSON.parse(update[5]).drawer_profile, '25_25_50');

  fresh.document.getElementById('optDrawers').value = '4';
  assert.strictEqual(
    fresh.__kcsAppTest.finishState().currentOptions.drawer_profile,
    undefined,
    'changing drawer count must not submit a now-invalid named profile'
  );
});

test('loading consecutive accessory selections refreshes fixed-product bounds', () => {
  const fresh = bootFreshSandbox('en-US');
  const item = (front, width, height, depth) => ({
    category: 'Accessories', front, width, height, depth,
    shelves: 0, drawers: 0, hinge: 'left', doors: 'auto',
    ftype: 'color', fvalue: '#f5f2ed'
  });

  fresh.CM.loadForEdit(item('freestanding_fridge_836', 836, 1780, 702), 1);
  fresh.CM.loadForEdit(item('open_shelf', 600, 300, 38), 1);

  ['cW', 'cH', 'cDcarc'].forEach((id) => {
    const field = fresh.document.getElementById(id);
    assert.strictEqual(field.readOnly, false,
      id + ' retained the previous fixed-product read-only state');
    assert.ok(Number(field.min) < Number(field.max),
      id + ' retained the previous fixed-product exact bounds');
  });
  assert.strictEqual(fresh.document.getElementById('cCreate').disabled, false,
    'the newly loaded accessory stayed disabled by stale refrigerator bounds');
});

test('viewer context-menu surface includes the direct-edit actions and no camera Plan preset', () => {
  const registryText = JSON.stringify(CONTEXT_MENU_CONTRACT);
  [
    'dmShowViewportMenu', 'dmShowCatalogViewportMenu', 'dmShowIslandViewportMenu',
    'dmIslandModuleById', 'dmIslandBeginPointer', 'dmIslandReorderModules',
    'dmDuplicateModule', 'dmMoveSelectionToRun',
    'dmApplyCatalogReplacement', 'dmFocusSelection', 'dmSetIsolation',
    'ffLeaveGuidesOpen', 'Materials & hardware…',
    'dmDimMeasure', 'dmDimArrow', 'dmDimensionPoints',
    'dmAskValue', 'dmAskExactPosition', 'dmAskAutoSlot',
    'dmApplyInspectorDepth', 'dmToggleSeamlessWorktop',
    'dmSetLocked', 'dmSetHidden', 'dmRenameEntry',
    'dmSetOpenAmount', 'Open selected cabinet', 'Close selected cabinet',
    'Open all cabinets', 'Close all cabinets',
    'Open all island cabinets', 'Close all island cabinets', 'Add cabinet module',
    'Reset island design', 'Cabinet front', 'Drawer stack', 'Door layout',
    'Move module left', 'Move module right', 'Remove module',
    'dmSetInteriorShelves', 'Interior shelves', 'Open shelf',
    'dmIsRefrigeratorEntry', 'dmCanReplaceRefrigerator', 'Replace refrigerator…',
    'Extend the kitchen or remove another cabinet', '_dmReplaceFilter',
    'dmSaveSelectionAsPreset', 'Select same height', 'Select same finish',
    'Select same hardware', 'Edit worktop, cutout & construction'
  ].forEach((marker) => assert.ok(SOURCE.indexOf(marker) >= 0 || registryText.indexOf(marker) >= 0,
    'missing viewer action: ' + marker));
  [
    'function submenu(text, enabled, build)',
    'dm-menu-submenu-panel',
    'function addDrawerChoice(targetPanel, drawerCount)',
    '(contract.shelf_counts || []).forEach(function (shelfCount)',
    'submenu("Select options", true',
    'if (entry.level === "base") options.push("drawers")'
  ].forEach((marker) => assert.ok(SOURCE.indexOf(marker) >= 0 || registryText.indexOf(marker) >= 0,
    'missing viewer action: ' + marker));
  ['Hide selected cabinet', 'Move / reorder…', 'Set exact position along run…',
    'Move to exact slot…'].forEach((label) => assert.ok(SOURCE.indexOf(label) < 0,
    'removed context-menu action is still present: ' + label));
  assert.ok(SOURCE.indexOf('Copy to…') < 0,
    'cross-run copy must not be offered by the right-click menu');
  assert.ok(!/\n\s*plan:\s*\{/.test(SOURCE),
    'the unused 3D camera Plan preset is still present');
  assert.ok(SOURCE.indexOf('class", "dim-svg"') >= 0,
    'the viewer dimensions are still label-only');
  assert.ok(SOURCE.indexOf('dim-label') < 0,
    'the old little-box dimension overlay is still present');
});

test('Island 3D viewer exposes whole-island and module right-click actions', () => {
  const api = sandbox.__kcsAppTest;
  chooseDetailedInteriors();
  sandbox.document.getElementById('workflowIsland').fire('click');

  resetMenu(api);
  api.dmShowIslandViewportMenu(120, 120);
  let labels = normalizedMenuButtonLabels(api.dmMenuElement());
  [
    'Fit entire island', 'Add cabinet module', 'Open all island cabinets',
    'Close all island cabinets', 'Add lamps',
    'Reset island design',
    'Materials & hardware…', 'Cabinet notes…',
    'Front elevation', '3D perspective', 'Dimensions'
  ].forEach((label) => assert.ok(labels.includes(label),
    'missing whole-island action: ' + label));

  assert.ok(SOURCE.includes('worktop_thickness: _islandState.worktop_thickness'),
    'island countertop thickness is not emitted in the island recipe');
  assert.ok(SOURCE.includes('waterfall_height: _islandState.waterfall_height'),
    'island waterfall height is not emitted in the island recipe');
  assert.ok(SOURCE.includes('options.island_waterfall_height = isFinite(waterfallHeight)'),
    'island waterfall height is not forwarded to the preview builder');
  assert.ok(SOURCE.includes('function dmRenderIslandSurfaceDimensions(svg, recipe, mvp, cssW, cssH)'),
    'island countertop and waterfall dimensions are not rendered in the viewer');
  assert.ok(SOURCE.includes('function islandWaterfallValue(value)'),
    'island waterfall choices do not have a normalized value contract');
  assert.strictEqual(api.normalizeIslandRecipe({ body_height: 800, plinth_h: 80 }).waterfall, 'both',
    'new and incomplete island recipes must default to a two-sided waterfall');
  assert.strictEqual(api.normalizeIslandRecipe({ body_height: 700, plinth_h: 80 }).waterfall_height, 780,
    'legacy island recipes must default waterfall height to the current cabinet height');
  api.dmLoadedRecipe().waterfall = 'both';
  api.dmLoadedRecipe().waterfall_height = 700;
  assert.strictEqual(api.buildIslandRecipe().waterfall_height, 700,
    'configured waterfall height did not survive the island recipe boundary');
  api.dmLoadedRecipe().waterfall = 'none';
  api.dmLoadedRecipe().waterfall_height = 880;
  assert.strictEqual(api.dmLoadedRecipe().lamps, false,
    'island lamps must default to off');
  assert.strictEqual(api.islandLampLayoutAvailable(), true,
    'the default 240 cm island must support the requested lamp layout');
  let addRootLamps = menuButton(api.dmMenuElement(), 'Add lamps');
  assert.ok(addRootLamps && !addRootLamps.disabled,
    'the whole-island menu must expose the pendant lamp toggle');
  addRootLamps.fire('click');
  assert.strictEqual(api.dmLoadedRecipe().lamps, true,
    'adding lamps from the whole-island menu did not persist');
  assert.strictEqual(api.buildIslandRecipe().lamps, true,
    'the island preview/build payload omitted enabled lamps');
  assert.ok(sandbox.document.getElementById('viewdims').textContent.includes('H 300'),
    'an enabled lamp preview must report the fixed 3 m ceiling envelope');
  resetMenu(api);
  api.dmShowIslandViewportMenu(120, 120);
  let removeRootLamps = menuButton(api.dmMenuElement(), 'Remove lamps');
  assert.ok(removeRootLamps && !removeRootLamps.disabled,
    'the whole-island menu must offer lamp removal');
  removeRootLamps.fire('click');
  assert.strictEqual(api.dmLoadedRecipe().lamps, false,
    'removing lamps from the whole-island menu did not persist');

  resetMenu(api);
  api.dmShowIslandViewportMenu(120, 120, 'M1');
  labels = normalizedMenuButtonLabels(api.dmMenuElement());
  [
    'Module type', 'Cabinet front', 'Door layout', 'Hinge', 'Sink', 'Cooktop',
    'Open selected cabinet', 'Close selected cabinet', 'Cabinet replacements',
    'Edit module width…',
    'Focus selected module', 'Move module left', 'Move module right',
    'Remove module'
  ].forEach((label) => assert.ok(labels.includes(label),
    'missing island-module action: ' + label));
  assert.ok(labels.includes('Door'), 'door option missing from the module menu');
  assert.ok(labels.includes('Drawers'), 'drawer option missing from the module menu');
  assert.ok(labels.includes('Built-in oven'), 'oven module type missing from the module menu');
  assert.ok(labels.includes('Integrated dishwasher'), 'dishwasher module type missing from the module menu');
  assert.ok(labels.includes('Built-in bar fridge'), 'bar-fridge module type missing from the module menu');
  assert.ok(labels.includes('Waste sorter'), 'waste module type missing from the module menu');
  assert.ok(labels.includes('Under-sink waste'), 'under-sink module type missing from the module menu');

  let addModuleLamps = menuButton(api.dmMenuElement(), 'Add lamps');
  assert.ok(addModuleLamps && !addModuleLamps.disabled,
    'the module menu must expose the island pendant-lamp toggle');
  addModuleLamps.fire('click');
  assert.strictEqual(api.dmLoadedRecipe().lamps, true,
    'adding lamps from a module menu did not enable the island lamp option');
  resetMenu(api);
  api.dmShowIslandViewportMenu(120, 120, 'M1');
  let removeModuleLamps = menuButton(api.dmMenuElement(), 'Remove lamps');
  assert.ok(removeModuleLamps && !removeModuleLamps.disabled,
    'the module menu must reflect the active island lamp toggle');
  removeModuleLamps.fire('click');
  assert.strictEqual(api.dmLoadedRecipe().lamps, false,
    'removing lamps from a module menu did not disable the island lamp option');

  assert.strictEqual(api.normalizeIslandRecipe({ lamps: '1' }).lamps, true,
    'legacy string lamp flags must normalize to true');
  assert.strictEqual(api.normalizeIslandRecipe({ lamps: 0 }).lamps, false,
    'zero lamp flags must normalize to false');
  api.dmLoadedRecipe().modules.forEach((module) => { module.width = 500; });
  assert.strictEqual(api.islandLampCount(), 2,
    'a narrower island should automatically use two lamps');
  assert.strictEqual(api.islandLampLayoutAvailable(), true,
    'a narrower island must keep the adaptive lamp layout available');
  assert.strictEqual(api.dmIslandSetLamps(true), true,
    'the lamp toggle must allow an adaptive two-lamp island');
  assert.strictEqual(api.dmLoadedRecipe().lamps, true,
    'enabling lamps on a narrower island must persist the recipe flag');
  api.dmLoadedRecipe().modules.forEach((module) => { module.width = 400; });
  assert.strictEqual(api.islandLampCount(), 1,
    'a still narrower island should reduce to one lamp');
  assert.strictEqual(api.islandLampLayoutAvailable(), true,
    'a one-lamp island must remain available when its shade fits');
  assert.strictEqual(api.buildIslandRecipe().lamps, true,
    'adaptive lamp resizing must keep lamps in the build payload');
  api.dmIslandSetLamps(false);
  api.dmLoadedRecipe().modules.forEach((module) => { module.width = 80; });
  assert.strictEqual(api.islandLampCount(), 0,
    'a span below one shade must have no lamp capacity');
  assert.strictEqual(api.islandLampLayoutAvailable(), false,
    'the lamp menu must disable itself when no shade can fit');
  assert.strictEqual(api.dmIslandSetLamps(true), false,
    'the lamp toggle must guard an island too narrow for one shade');
  assert.strictEqual(api.dmLoadedRecipe().lamps, false,
    'a no-capacity lamp toggle must not mutate the recipe');
  api.dmLoadedRecipe().modules.forEach((module) => { module.width = 600; });
  api.dmLoadedRecipe().body_height = 1800;
  assert.strictEqual(api.islandLampLayoutAvailable(), false,
    'a vertically impossible 3 m-ceiling layout must be rejected');
  assert.strictEqual(api.dmIslandSetLamps(true), false,
    'the lamp toggle must guard insufficient suspension height');
  api.dmLoadedRecipe().body_height = 800;
  assert.strictEqual(api.dmIslandSetLamps(true), true,
    'the valid default island must still enable lamps after guard checks');
  api.dmLoadedRecipe().body_height = 1800;
  resetMenu(api);
  api.dmShowIslandViewportMenu(120, 120);
  const removeInvalidLamps = menuButton(api.dmMenuElement(), 'Remove lamps');
  assert.ok(removeInvalidLamps && !removeInvalidLamps.disabled,
    'lamp removal must stay enabled when later dimension edits invalidate the layout');
  removeInvalidLamps.fire('click');
  assert.strictEqual(api.dmLoadedRecipe().lamps, false,
    'an invalid active lamp layout must remain removable');
  resetMenu(api);
  api.dmShowIslandViewportMenu(120, 120, 'M1');

  let openSelected = menuButton(api.dmMenuElement(), 'Open selected cabinet');
  assert.ok(openSelected && !openSelected.disabled,
    'a closed island module must expose Open selected cabinet');
  openSelected.fire('click');
  assert.strictEqual(api.dmLoadedRecipe().modules[0].open, 100,
    'Open selected cabinet did not persist a per-module open amount');
  assert.strictEqual(api.dmLoadedRecipe().modules[1].open, undefined,
    'opening one island module must not open its neighbors');

  resetMenu(api);
  api.dmShowIslandViewportMenu(120, 120, 'M1');
  let closeSelected = menuButton(api.dmMenuElement(), 'Close selected cabinet');
  assert.ok(closeSelected && !closeSelected.disabled,
    'an open island module must expose Close selected cabinet');
  closeSelected.fire('click');
  assert.strictEqual(api.dmLoadedRecipe().modules[0].open, 0,
    'Close selected cabinet did not persist a per-module closed amount');

  resetMenu(api);
  api.dmShowIslandViewportMenu(120, 120, 'M1');
  const replacementMenu = menuButton(api.dmMenuElement(), 'Cabinet replacements ▸');
  assert.ok(replacementMenu && !replacementMenu.disabled,
    'Island modules must expose the shared cabinet replacement submenu');
  replacementMenu.fire('click');
  const barFridge = menuButtons(api.dmMenuElement(), 'Built-in bar fridge').pop();
  assert.ok(barFridge && !barFridge.disabled,
    'a 600 mm Island module must allow the shared bar-fridge replacement');
  barFridge.fire('click');
  assert.strictEqual(api.dmLoadedRecipe().modules[0].front, 'under_counter_fridge',
    'Island replacement did not apply the shared bar-fridge module');
  assert.ok(api.dmLoadedRecipe().body_height + api.dmLoadedRecipe().plinth_h >= 820,
    'Island bar-fridge replacement did not raise the host body to its opening height');

  resetMenu(api);
  api.dmShowIslandViewportMenu(120, 120, 'M1');
  const activeBarFridge = menuButtons(api.dmMenuElement(), '✓ Built-in bar fridge').pop();
  assert.ok(activeBarFridge && !activeBarFridge.disabled,
    'the active Island bar-fridge replacement must be toggleable');
  activeBarFridge.fire('click');
  assert.strictEqual(api.dmLoadedRecipe().modules[0].front, 'door',
    'toggling the Island bar-fridge replacement did not restore the host cabinet');
  assert.ok(!labels.some((label) => /Copy to another run/i.test(label)),
    'the island menu must not offer cross-run copying');

  api.dmSelectOnly('M1');
  assert.strictEqual(api.selection().join(','), 'M1', 'island module did not select');
  api.dmIslandBeginPointer(sandbox.document.getElementById('glcanvas'), {
    button: 0, clientX: 10, clientY: 10, shiftKey: false,
    preventDefault() {}
  });
  assert.strictEqual(api.selection().join(','), '', 'empty island click did not clear selection');
  api.dmSelectOnly('M1');
  api.dmClearSelection();
  assert.strictEqual(api.selection().join(','), '', 'island selection did not clear');
  api.dmIslandReorderModules(['M1'], 3);
  assert.strictEqual(api.dmLoadedRecipe().modules.map((module) => module.id).join(','),
    'M2,M3,M4,M1', 'island module did not reorder to the dragged slot');
  api.dmIslandReorderModules(['M1'], 0);
  assert.strictEqual(api.dmLoadedRecipe().modules.map((module) => module.id).join(','),
    'M1,M2,M3,M4', 'island module reorder did not restore the lineup');

  api.dmIslandSetSink('M1', 'apron_ceramic');
  api.dmIslandSetCooktop('M1', 'generic_hob_600');
  assert.strictEqual(api.dmLoadedRecipe().modules[0].sink_model, 'apron_ceramic');
  assert.strictEqual(api.dmLoadedRecipe().modules[0].cooktop_model, 'generic_hob_600');
  api.dmIslandSetFront('M1', 'oven_housing');
  resetMenu(api);
  api.dmShowIslandViewportMenu(120, 120, 'M1');
  labels = normalizedMenuButtonLabels(api.dmMenuElement());
  assert.ok(labels.includes('Oven appliance'), 'oven appliance submenu missing from the oven module');
  assert.ok(menuButton(api.dmMenuElement(), 'Edit module width…').disabled,
    'fixed-width appliance modules must not expose width editing');
  api.dmIslandSetFront('M1', 'door');
});

test('switching into Island canonicalizes legacy automatic door modes', () => {
  const api = sandbox.__kcsAppTest;
  sandbox.document.getElementById('workflowIsland').fire('click');
  api.dmLoadedRecipe().modules[3].doors = 'auto';

  sandbox.document.getElementById('workflowAuto').fire('click');
  sandbox.document.getElementById('workflowIsland').fire('click');

  const recipe = api.buildIslandRecipe();
  assert.strictEqual(recipe.category, 'Island');
  assert.strictEqual(recipe.modules[3].doors, 'single',
    'the Island preview/build payload must not leak doors:auto for a 600 mm door module');
});

test('Island keeps malformed drawer and shelf counts visible for validation', () => {
  const fresh = bootFreshSandbox('en-US');
  const api = fresh.__kcsAppTest;
  fresh.document.getElementById('workflowIsland').fire('click');

  const fractionalDrawer = api.normalizeIslandRecipe({ modules: [
    { id: 'M1', width: 600, front: 'drawers', drawers: 2.5, shelves: 0 }
  ] });
  assert.strictEqual(fractionalDrawer.modules[0].drawers, 2.5,
    'Island normalization truncated a fractional drawer count');
  api.dmLoadedRecipe().modules = fractionalDrawer.modules;
  assert.strictEqual(api.validateIsland(false), false,
    'Island validation accepted a fractional drawer count');

  const oversizedShelves = api.normalizeIslandRecipe({ modules: [
    { id: 'M1', width: 600, front: 'door', drawers: 0, shelves: 7 }
  ] });
  assert.strictEqual(oversizedShelves.modules[0].shelves, 7,
    'Island normalization clamped an oversized shelf count');
  api.dmLoadedRecipe().modules = oversizedShelves.modules;
  assert.strictEqual(api.validateIsland(false), false,
    'Island validation accepted an oversized shelf count');
});

test('Island browser preserves malformed recipe values instead of defaulting them', () => {
  const fresh = bootFreshSandbox('en-US');
  const api = fresh.__kcsAppTest;
  fresh.document.getElementById('workflowIsland').fire('click');

  const malformed = api.normalizeIslandRecipe({
    body_height: 'not-a-number',
    waterfall: 'front',
    waterfall_height: 'unknown',
    lamps: { enabled: true },
    modules: [{ id: 'M1', width: 'not-a-number', front: 'magic_front' }]
  });
  assert.strictEqual(malformed.body_height, 'not-a-number',
    'a malformed island dimension was silently replaced with a default');
  assert.strictEqual(malformed.waterfall, 'front',
    'an unknown waterfall side was silently replaced with both');
  assert.strictEqual(malformed.waterfall_height, 'unknown',
    'an invalid waterfall height was silently replaced with a derived value');
  assert.strictEqual(malformed.lamps.enabled, true,
    'an unknown lamp flag was silently replaced with false');
  assert.strictEqual(malformed.modules[0].width, 'not-a-number',
    'an invalid module width was silently replaced with 600 mm');
  assert.strictEqual(malformed.modules[0].front, 'magic_front',
    'an unknown module front was silently replaced with a door');

  const malformedEnums = api.normalizeIslandRecipe({
    modules: [{ id: 'M1', width: 600, front: 'door', hinge: 'center',
      doors: 'triple', open: 150 }]
  });
  assert.strictEqual(malformedEnums.modules[0].hinge, 'center',
    'an invalid hinge was silently replaced with left');
  assert.strictEqual(malformedEnums.modules[0].doors, 'triple',
    'an invalid door layout was silently replaced with single');
  assert.strictEqual(malformedEnums.modules[0].open, 150,
    'an out-of-range module opening was silently clamped');
  assert.strictEqual(malformedEnums.modules[0].__kcs_invalid_module, true,
    'invalid island module enums were not marked for validation');

  Object.assign(api.dmLoadedRecipe(), malformed);
  assert.strictEqual(api.validateIsland(false), false,
    'Island validation accepted malformed saved recipe data');

  const empty = api.normalizeIslandRecipe({ modules: [] });
  assert.strictEqual(empty.modules.length, 0,
    'an explicitly empty island module list was silently replaced with defaults');

  const missingModules = api.normalizeIslandRecipe({ name: 'Legacy island' });
  assert.ok(Array.isArray(missingModules.modules) && missingModules.modules.length > 0,
    'an omitted module list should retain the historical island defaults');
  const nullModules = api.normalizeIslandRecipe({ modules: null });
  assert.strictEqual(nullModules.__kcs_invalid_modules, true,
    'an explicit null module list was silently treated as omitted');
  Object.assign(api.dmLoadedRecipe(), nullModules);
  assert.strictEqual(api.validateIsland(false), false,
    'Island validation accepted an explicit null module list');

  const nullRecipe = api.normalizeIslandRecipe({ recipe: null });
  assert.strictEqual(nullRecipe.__kcs_invalid_payload, true,
    'an explicit null island recipe was silently treated as an omitted recipe');
  const nullOptions = api.normalizeIslandRecipe({ opts: null });
  assert.strictEqual(nullOptions.__kcs_invalid_payload, true,
    'an explicit null island options object was silently treated as omitted');
});

test('Island browser menus discover new actions from the universal registry', () => {
  const api = sandbox.__kcsAppTest;
  const changed = JSON.parse(JSON.stringify(CONTEXT_MENU_CONTRACT));
  changed.menu_actions.push({
    id: 'test.registry.notes', target: 'island_root', kind: 'item',
    label: 'Registry action sentinel', group: 'island_root_options',
    order: 999, command: 'open_notes'
  });
  assert.strictEqual(sandbox.CM.setContextMenuContract(changed), true);
  try {
    sandbox.document.getElementById('workflowIsland').fire('click');
    resetMenu(api);
    api.dmShowIslandViewportMenu(120, 120);
    assert.ok(normalizedMenuButtonLabels(api.dmMenuElement()).includes('Registry action sentinel'),
      'a new Island action did not come from the universal registry');
  } finally {
    assert.strictEqual(sandbox.CM.setContextMenuContract(CONTEXT_MENU_CONTRACT), true);
  }
});

test('universal registry additions reach every compatible browser menu', () => {
  const api = sandbox.__kcsAppTest;
  const changed = JSON.parse(JSON.stringify(CONTEXT_MENU_CONTRACT));
  changed.menu_actions.push({
    id: 'test.registry.cabinet.notes', target: 'cabinet', kind: 'item',
    label: 'Universal cabinet sentinel', group: 'cabinet_finishing',
    order: 59, command: 'open_notes'
  });
  changed.menu_actions.push({
    id: 'test.registry.kitchen.open', target: 'kitchen_root', kind: 'item',
    label: 'Universal kitchen sentinel', group: 'kitchen_root_cabinets',
    order: 39, command: 'kitchen.open_all'
  });
  assert.strictEqual(sandbox.CM.setContextMenuContract(changed), true);
  try {
    sandbox.document.getElementById('workflowCustom').fire('click');
    configureStandaloneCustom('Base', 'door');
    resetMenu(api);
    api.dmShowCustomViewportMenu(120, 120);
    assert.ok(normalizedMenuButtonLabels(api.dmMenuElement()).includes('Universal cabinet sentinel'),
      'Custom did not discover the shared cabinet action');

    sandbox.document.getElementById('workflowCatalog').fire('click');
    sandbox.CM.previewCard(standaloneCard('Base', false));
    resetMenu(api);
    api.dmShowCatalogViewportMenu(120, 120);
    assert.ok(normalizedMenuButtonLabels(api.dmMenuElement()).includes('Universal cabinet sentinel'),
      'Catalog did not discover the shared cabinet action');

    const host = loadConfiguratorHost('base');
    const configuratorMenu = showConfiguratorCabinetMenu(host.targetId);
    assert.ok(normalizedMenuButtonLabels(configuratorMenu).includes('Universal cabinet sentinel'),
      'Configurator did not discover the shared cabinet action');

    resetMenu(api);
    api.dmShowViewportMenu(120, 120);
    assert.ok(normalizedMenuButtonLabels(api.dmMenuElement()).includes('Universal kitchen sentinel'),
      'the kitchen viewer did not discover the shared root action');
  } finally {
    assert.strictEqual(sandbox.CM.setContextMenuContract(CONTEXT_MENU_CONTRACT), true);
  }
});

test('every Configurator edit uses the bounded history checkpoint helper', () => {
  const pushes = SOURCE.match(/_dmUndo\.push\s*\(/g) || [];
  assert.strictEqual(pushes.length, 1,
    'an edit route bypasses dmPushUndoSnapshot and can escape the 40-step history cap');
  assert.ok(/function dmPushUndoSnapshot[\s\S]*?_dmUndo\.length > DM_UNDO_LIMIT/.test(SOURCE),
    'the shared history checkpoint no longer enforces its documented cap');
});

test('Catalog, Custom and single-cabinet Configurator entry points delegate to one shared menu builder', () => {
  assert.ok(SOURCE.includes('function dmShowStandaloneViewportMenu(clientX, clientY, source, returnFocus)'),
    'the shared standalone cabinet menu builder is missing');
  assert.ok(SOURCE.includes('function dmBuildStandaloneCabinetMenu(menu, adapter)'),
    'the shared cabinet-menu renderer is missing');
  assert.ok(/function dmShowCustomViewportMenu\(clientX, clientY, returnFocus\)\s*\{\s*return dmShowStandaloneViewportMenu\(clientX, clientY, "custom", returnFocus\);\s*\}/m.test(SOURCE),
    'Custom does not delegate to the shared standalone menu builder');
  assert.ok(/function dmShowCatalogViewportMenu\(clientX, clientY, returnFocus\)\s*\{\s*return dmShowStandaloneViewportMenu\(clientX, clientY, "catalog", returnFocus\);\s*\}/m.test(SOURCE),
    'Catalog does not delegate to the shared standalone menu builder');
  const configuratorMenuAt = SOURCE.indexOf('function dmShowMenu(clientX, clientY, id, returnFocus)');
  const freeformAt = SOURCE.indexOf('function ffActive()', configuratorMenuAt);
  assert.ok(configuratorMenuAt >= 0 && freeformAt > configuratorMenuAt,
    'could not locate the Configurator menu implementation');
  const configuratorMenu = SOURCE.slice(configuratorMenuAt, freeformAt);
  assert.ok(/if \(count === 1 && entry\)\s*\{[\s\S]*?sharedConfiguratorAdapter\s*=\s*dmConfiguratorStandaloneAdapter\(id\);[\s\S]*?dmBuildStandaloneCabinetMenu\(menu,\s*(?:sharedConfiguratorAdapter|dmConfiguratorStandaloneAdapter\(id\))\);\s*\}/m.test(configuratorMenu),
    'a single Configurator cabinet bypasses the shared cabinet-menu renderer');
  assert.ok(configuratorMenu.includes('dmStandaloneMenuItem(') &&
    configuratorMenu.includes('dmStandaloneSubmenu('),
    'Configurator selection actions do not use the universal browser menu components');
  const islandMenu = SOURCE.slice(
    SOURCE.indexOf('function dmRenderUniversalIslandMenu('),
    SOURCE.indexOf('function dmShowIslandViewportMenu(',
      SOURCE.indexOf('function dmRenderUniversalIslandMenu(')));
  assert.ok(islandMenu.includes('dmStandaloneMenuItem(') &&
    islandMenu.includes('dmStandaloneSubmenu('),
    'Island does not use the universal browser menu components');
  const guideMenu = SOURCE.slice(
    SOURCE.indexOf('function dmShowFreeformGuideMenu('),
    SOURCE.indexOf('function dmShowMenu(',
      SOURCE.indexOf('function dmShowFreeformGuideMenu(')));
  assert.ok(guideMenu.includes('dmStandaloneMenuItem('),
    'free-design recommendation menus do not use the universal browser menu item');
});

test('Configurator context menus expose roles, bounded placement, keyboard travel and focus return', () => {
  const fresh = bootFreshSandbox('en-US');
  const api = fresh.__kcsAppTest;
  const menu = api.dmMenuElement();
  const invoker = makeEl('button');
  const first = makeEl('button');
  const second = makeEl('button');
  const disabled = makeEl('button');
  [first, second, disabled].forEach((button) => {
    button.setAttribute('role', 'menuitem');
    button.parentElement = menu;
    button.focus = function () { fresh.document.activeElement = button; };
  });
  disabled.disabled = true;
  let returned = false;
  invoker.focus = function () { returned = true; fresh.document.activeElement = invoker; };
  menu.querySelectorAll = function () { return [first, disabled, second]; };
  menu.contains = function (node) { return node === first || node === second || node === disabled; };
  fresh.document.activeElement = invoker;

  api.dmOpenMenuAt(menu, -200, -100, 'Test cabinet actions');
  assert.strictEqual(menu.hidden, false);
  assert.strictEqual(menu.getAttribute('role'), 'menu');
  assert.strictEqual(menu.getAttribute('aria-label'), 'Test cabinet actions');
  assert.strictEqual(menu.getAttribute('aria-hidden'), 'false');
  assert.deepStrictEqual([menu.style.left, menu.style.top], ['8px', '8px']);
  assert.strictEqual(fresh.document.activeElement, first,
    'opening a context menu did not focus its first available action');

  menu.fire('keydown', { key: 'ArrowDown' });
  assert.strictEqual(fresh.document.activeElement, second,
    'ArrowDown did not skip a disabled context-menu action');
  menu.fire('keydown', { key: 'Home' });
  assert.strictEqual(fresh.document.activeElement, first);
  menu.fire('keydown', { key: 'End' });
  assert.strictEqual(fresh.document.activeElement, second);
  menu.fire('keydown', { key: 'Escape' });
  assert.strictEqual(menu.hidden, true);
  assert.strictEqual(menu.getAttribute('aria-hidden'), 'true');
  assert.strictEqual(returned, true, 'Escape did not return focus to the invoking control');

  returned = false;
  fresh.document.activeElement = makeEl('button');
  api.dmOpenMenuAt(menu, 20, 20, 'Explicit invoker actions', invoker);
  menu.fire('keydown', { key: 'Escape' });
  assert.strictEqual(returned, true,
    'an explicitly supplied right-click invoker did not regain focus');
  assert.ok(SOURCE.includes('host.setAttribute("tabindex", "-1");') &&
      SOURCE.includes('dmShowMenu(ev.clientX, ev.clientY, id, host);'),
    'the synchronized 2D plan does not provide a focusable return target to the menu');

  fresh.innerWidth = 120;
  fresh.innerHeight = 60;
  api.dmShowFitHint({ blocked: true, atMax: false }, -100, -100);
  const fitHint = fresh.document.getElementById('dmFitHint');
  assert.deepStrictEqual([fitHint.style.left, fitHint.style.top], ['8px', '8px'],
    'the Configurator fit hint escaped a small viewport');

  const roleFresh = bootFreshSandbox('en-US');
  roleFresh.__kcsAppTest.dmShowCustomViewportMenu(120, 120);
  const roleMenu = roleFresh.__kcsAppTest.dmMenuElement();
  const queue = (roleMenu.childNodes || []).slice();
  const buttons = [];
  while (queue.length) {
    const node = queue.shift();
    if (node && node.tagName === 'BUTTON') buttons.push(node);
    (node && node.childNodes || []).forEach((child) => queue.push(child));
  }
  assert.ok(buttons.length > 0, 'the shared cabinet menu rendered no actions');
  buttons.forEach((button) => assert.strictEqual(button.getAttribute('role'), 'menuitem'));
});

function menuLabels(menu) {
  const labels = [];
  const collect = (node) => {
    if (!node) return;
    if (node.textContent) labels.push(node.textContent);
    (node.childNodes || []).forEach(collect);
  };
  (menu.childNodes || []).forEach(collect);
  return labels;
}

function menuButtonLabels(menu) {
  const labels = [];
  const collect = (node) => {
    if (!node) return;
    if (node.tagName === 'BUTTON') labels.push(String(node.textContent || ''));
    (node.childNodes || []).forEach(collect);
  };
  (menu.childNodes || []).forEach(collect);
  return labels;
}

function normalizedMenuButtonLabels(menu) {
  return menuButtonLabels(menu).map((label) => label
    .replace(/^\u2713\s*/, '')
    .replace(/\s+[\u25b8\u25be]$/, ''));
}

function menuButton(menu, text) {
  const queue = (menu.childNodes || []).slice();
  while (queue.length) {
    const node = queue.shift();
    if (node && node.tagName === 'BUTTON' && node.textContent === text) return node;
    (node && node.childNodes || []).forEach((child) => queue.push(child));
  }
  return null;
}

function menuButtons(menu, text) {
  const found = [];
  const queue = (menu.childNodes || []).slice();
  while (queue.length) {
    const node = queue.shift();
    if (node && node.tagName === 'BUTTON' && node.textContent === text) found.push(node);
    (node && node.childNodes || []).forEach((child) => queue.push(child));
  }
  return found;
}


function resetMenu(api) {
  api.dmMenuElement().childNodes.length = 0;
}

function chooseDetailedInteriors(win = sandbox) {
  win.CM.settingsDefaults({ interiors: true, appliances: true });
  const detail = win.document.getElementById('modelDetail');
  detail.value = 'detailed';
  detail.fire('change');
}

function configureStandaloneCustom(type, front, win = sandbox, selectDetailed = true) {
  const doc = win.document;
  if (selectDetailed) chooseDetailedInteriors(win);
  const typeEl = doc.getElementById('cType');
  const frontEl = doc.getElementById('cFront');
  typeEl.value = type;
  frontEl.value = front;
  doc.getElementById('cW').value = '60';
  doc.getElementById('cH').value = '80';
  doc.getElementById('cDcarc').value = type === 'Wall' ? '38.9' : '60';
  const frontValues = type === 'Wall'
    ? ['door', 'glass_door', 'wall_mounted_hood_598', 'hood_wall_low', 'hood_wall_high', 'custom']
    : ['door', 'drawers', 'glass_door', 'oven_housing', 'built_in_dishwasher_598',
      'pullout_waste_sorting_600', 'under_sink_waste_sorting_600', 'blind', 'custom'];
  frontEl.options = frontValues.map((value) =>
    ({ value, textContent: value, disabled: false, hidden: false }));

  const drawers = doc.getElementById('optDrawers');
  drawers.value = '3';
  drawers.disabled = false;
  drawers.options = CONTEXT_MENU_CONTRACT.drawer_counts.map((value) =>
    ({ value: String(value), textContent: String(value), disabled: false, hidden: false }));
  const shelves = doc.getElementById('optShelves');
  shelves.value = type === 'Wall' ? '2' : '1';
  shelves.disabled = false;
  shelves.options = CONTEXT_MENU_CONTRACT.shelf_counts.map((value) =>
    ({ value: String(value), textContent: String(value), disabled: false, hidden: false }));
  const hinge = doc.getElementById('optHinge');
  hinge.value = 'left';
  hinge.disabled = false;
  hinge.options = CONTEXT_MENU_CONTRACT.hinge_sides.map((item) =>
    ({ value: item.value, textContent: item.label, disabled: false, hidden: false }));
  const doors = doc.getElementById('optDoors');
  doors.value = 'auto';
  doors.disabled = false;
  doors.options = CONTEXT_MENU_CONTRACT.door_layouts.map((item) =>
    ({ value: item.value, textContent: item.label, disabled: false, hidden: false }));
  const worktop = doc.getElementById('optCountertop');
  worktop.checked = type === 'Base';
  worktop.disabled = type !== 'Base';
  const sink = doc.getElementById('optSink');
  sink.checked = false;
  sink.disabled = type !== 'Base';
  const upstand = doc.getElementById('optUpstand');
  upstand.checked = type === 'Base';
  upstand.disabled = type !== 'Base';
  const open = doc.getElementById('openAmt');
  open.value = '0';
  open.disabled = false;
}

function standaloneCard(type, user) {
  return {
    key: (user ? 'user_' : 'builtin_') + type.toLowerCase() + '_600',
    file: (user ? 'user_' : 'builtin_') + type.toLowerCase() + '_600',
    lib: user ? 1 : 0, user: !!user, name: (user ? 'Saved ' : '') + type + ' 600',
    category: type, build_category: type, front: 'door',
    wmm: 600, hmm: type === 'Wall' ? 800 : 880,
    dmm: type === 'Wall' ? 389 : 619, drawers: 0,
    shelves: type === 'Wall' ? 2 : 1,
    opts: user ? {
      countertop: type === 'Base', sink: false, upstand: type === 'Base',
      open: 0, hinge: 'left', doors: 'auto', shelves: type === 'Wall' ? 2 : 1
    } : undefined
  };
}

function configuratorHostRecipe(level) {
  const wall = level === 'wall';
  const targetId = wall ? 'W1' : 'B1';
  const target = {
    id: targetId, run_id: 'A', level: wall ? 'wall' : 'base', kind: 'storage',
    front: 'door', width_mm: 600, height_mm: wall ? 800 : 880,
    depth_mm: wall ? 389 : 619, drawers: 0, shelves: wall ? 3 : 2,
    hinge: 'left', doors: 'auto', open: 0
  };
  const baseIds = wall ? ['B-gap'] : [targetId, 'B-gap'];
  const wallIds = wall ? [targetId, 'W-gap'] : [];
  const modules = [target, {
    id: 'B-gap', run_id: 'A', level: 'base', kind: 'filler', front: 'open',
    width_mm: wall ? 1200 : 600, height_mm: 880, depth_mm: 619,
    drawers: 0, shelves: 0
  }];
  if (wall) {
    modules.push({
      id: 'W-gap', run_id: 'A', level: 'wall', kind: 'filler', front: 'open',
      width_mm: 600, height_mm: 800, depth_mm: 389, drawers: 0, shelves: 0
    });
  }
  const levels = {
    base: { cabinet_depth_mm: 619, module_ids_start_to_end: baseIds }
  };
  if (wall) {
    levels.wall = {
      cabinet_depth_mm: 389, mount_height_mm: 1480,
      module_ids_start_to_end: wallIds
    };
  }
  return {
    targetId,
    recipe: {
      schema_id: 'kcs.auto_layout_recipe', recipe_version: 2,
      name: wall ? 'Shared wall menu host' : 'Shared base menu host',
      runs: [{ id: 'A', kind: 'wall', clear_length_mm: 1200, levels }],
      modules,
      build_settings: {
        resolved_dimensions: {
          base_height_mm: 880, plinth_height_mm: 80, tall_height_mm: 2280,
          cabinet_depth_mm: 619, wall_cabinet_height_mm: 800,
          wall_cabinet_depth_mm: 389
        }
      }
    }
  };
}

function parallelAutoCollisionRecipe(deepOwnerAtEnd) {
  const ownerIds = deepOwnerAtEnd ? ['A-gap', 'A1'] : ['A1', 'A-gap'];
  return {
    schema_id: 'kcs.auto_layout_recipe', recipe_version: 2,
    name: 'Parallel physical edit fixture', display_label: 'galley', joins: [],
    runs: [
      { id: 'A', kind: 'wall', clear_length_mm: 1200,
        origin_mm: [0, 0], direction: [1, 0], room_facing_normal: [0, -1],
        levels: { base: { cabinet_depth_mm: 619,
          module_ids_start_to_end: ownerIds } } },
      { id: 'B', kind: 'wall', clear_length_mm: 1200,
        origin_mm: [0, 640], direction: [1, 0], room_facing_normal: [0, -1],
        levels: { base: { cabinet_depth_mm: 150,
          module_ids_start_to_end: ['B1', 'B-gap'] } } }
    ],
    modules: [
      { id: 'A1', run_id: 'A', level: 'base', kind: 'storage', front: 'door',
        width_mm: 600, height_mm: 880, depth_mm: deepOwnerAtEnd ? 659 : 619,
        drawers: 0, shelves: 1 },
      { id: 'A-gap', run_id: 'A', level: 'base', kind: 'filler', front: 'open',
        width_mm: 600, height_mm: 880, depth_mm: 619, drawers: 0, shelves: 0 },
      { id: 'B1', run_id: 'B', level: 'base', kind: 'storage', front: 'door',
        width_mm: 600, height_mm: 880, depth_mm: 150, drawers: 0, shelves: 1 },
      { id: 'B-gap', run_id: 'B', level: 'base', kind: 'filler', front: 'open',
        width_mm: 600, height_mm: 880, depth_mm: 150, drawers: 0, shelves: 0 }
    ],
    build_settings: { resolved_dimensions: {
      base_height_mm: 880, plinth_height_mm: 80, tall_height_mm: 2280,
      cabinet_depth_mm: 619, wall_cabinet_height_mm: 800,
      wall_cabinet_depth_mm: 389, worktop_thickness_mm: 38
    } }
  };
}

function structuralWallBlindRecipe() {
  return {
    schema_id: 'kcs.auto_layout_recipe', recipe_version: 2,
    name: 'Structural wall blind browser fixture', display_label: 'l',
    runs: [
      { id: 'A', kind: 'wall', clear_length_mm: 3600,
        origin_mm: [0, 0], direction: [1, 0], room_facing_normal: [0, -1],
        levels: {
          base: { cabinet_depth_mm: 619, module_ids_start_to_end: ['A-gap'] },
          wall: { cabinet_depth_mm: 389, mount_height_mm: 1500,
            spans_mm: [[2725, 3600]], module_ids_start_to_end: ['C1W'] }
        } },
      { id: 'B', kind: 'wall', clear_length_mm: 2400,
        origin_mm: [3600, 0], direction: [0, 1], room_facing_normal: [1, 0],
        levels: {
          base: { cabinet_depth_mm: 619, module_ids_start_to_end: ['B-gap'] },
          wall: { cabinet_depth_mm: 389, mount_height_mm: 1500,
            spans_mm: [[475, 705]], module_ids_start_to_end: ['BW1'] }
        } }
    ],
    joins: [{
      id: 'C1', type: 'inside_corner', run_ids: ['A', 'B'],
      run_ends: { A: 'end', B: 'start' },
      levels: {
        base: { solution: 'blind_corner', takeoff_mm: { A: 0, B: 619 } },
        wall: { solution: 'blind_corner', owner_run_id: 'A', module_id: 'C1W',
          corner_side_mm: 875, corner_projection_mm: 475,
          takeoff_mm: { A: 0, B: 475 } }
      }
    }],
    modules: [
      { id: 'A-gap', run_id: 'A', level: 'base', kind: 'filler', front: 'open',
        width_mm: 3600, height_mm: 880, depth_mm: 619, drawers: 0, shelves: 0 },
      { id: 'B-gap', run_id: 'B', level: 'base', kind: 'filler', front: 'open',
        width_mm: 1781, height_mm: 880, depth_mm: 619, drawers: 0, shelves: 0 },
      { id: 'C1W', run_id: 'A', level: 'wall', kind: 'blind_corner', front: 'blind',
        width_mm: 875, height_mm: 800, depth_mm: 389,
        blind_profile: 'wall_blind_corner_875_v2', corner_projection_mm: 475,
        drawers: 0, shelves: 3 },
      { id: 'BW1', run_id: 'B', level: 'wall', kind: 'storage', front: 'door',
        width_mm: 230, height_mm: 800, depth_mm: 389, drawers: 0, shelves: 1 }
    ],
    build_settings: { resolved_dimensions: {
      base_height_mm: 880, plinth_height_mm: 80, tall_height_mm: 2280,
      cabinet_depth_mm: 619, wall_cabinet_height_mm: 800,
      wall_cabinet_depth_mm: 389, wall_mount_height_mm: 1500,
      worktop_thickness_mm: 38
    } }
  };
}

function loadConfiguratorHost(level) {
  chooseDetailedInteriors();
  const host = configuratorHostRecipe(level);
  // The real dialog wraps these legacy hidden inputs in labels. The minimal
  // DOM intentionally has no parsed markup, so provide the parent style object
  // used by the selected-cabinet inspector before selecting the test host.
  ['dmInspWidth', 'dmInspHeight', 'dmInspDepth'].forEach((id) => {
    sandbox.document.getElementById(id).parentNode = makeEl('label');
  });
  sandbox.CM.loadAutoForEdit({
    recipe: host.recipe, run_length: 1200, shape: 'straight'
  });
  sandbox.__kcsAppTest.dmSelectOnly(host.targetId);
  return host;
}

function showConfiguratorCabinetMenu(id) {
  const api = sandbox.__kcsAppTest;
  resetMenu(api);
  api.dmSelectOnly(id);
  api.dmShowMenu(120, 120, id);
  return api.dmMenuElement();
}

function configuratorModule(recipe, id) {
  return recipe.modules.filter((entry) => entry.id === id)[0];
}

function plain(value) {
  return JSON.parse(JSON.stringify(value));
}

function assertNoStandaloneCameraOrCustomHandoff(labels, source) {
  ['Fit entire cabinet', 'Fit entire kitchen', 'Front elevation', '3D perspective',
    'Dimensions', 'Edit this cabinet in Custom…', 'Edit this cabinet in Custom']
    .forEach((label) => assert.ok(!labels.includes(label),
      source + ' menu exposes prohibited action: ' + label));
}

function assertContractFamilies(labels, families, source) {
  families.forEach((item) => {
    const label = typeof item === 'string' ? item : item.label;
    assert.ok(labels.some((actual) => actual.includes(label)),
      source + ' menu is missing shared-contract action: ' + label);
  });
}

test('Catalog and Custom expose the identical shared Base cabinet menu', () => {
  const api = sandbox.__kcsAppTest;
  sandbox.document.getElementById('workflowCustom').fire('click');
  configureStandaloneCustom('Base', 'door');
  resetMenu(api);
  api.dmShowCustomViewportMenu(120, 120);
  const customLabels = normalizedMenuButtonLabels(api.dmMenuElement());

  sandbox.document.getElementById('workflowCatalog').fire('click');
  sandbox.CM.previewCard(standaloneCard('Base', false));
  resetMenu(api);
  api.dmShowCatalogViewportMenu(120, 120);
  const catalogLabels = normalizedMenuButtonLabels(api.dmMenuElement());

  assert.deepStrictEqual(catalogLabels, customLabels,
    'Catalog and Custom Base previews drifted away from their shared menu contract');
  assertNoStandaloneCameraOrCustomHandoff(catalogLabels, 'Catalog/Custom Base');
  assertContractFamilies(catalogLabels, CONTEXT_MENU_CONTRACT.sinks, 'Base');
  assertContractFamilies(catalogLabels, CONTEXT_MENU_CONTRACT.cooktops, 'Base');
  assertContractFamilies(catalogLabels, CONTEXT_MENU_CONTRACT.base_replacements, 'Base');
  ['Change front', 'Door', '1 drawer', '5 drawers', 'Worktop',
    'Backsplash / upstand', 'Hinge side', 'Door layout',
    'Open cabinet', 'Close cabinet', 'Materials & hardware…',
    'Cabinet notes…']
    .forEach((label) => assert.ok(catalogLabels.some((actual) => actual.includes(label)),
      'Base shared menu is missing core setting: ' + label));
});

test('Catalog and Custom expose the identical shared Wall cabinet menu', () => {
  const api = sandbox.__kcsAppTest;
  sandbox.document.getElementById('workflowCustom').fire('click');
  configureStandaloneCustom('Wall', 'door');
  resetMenu(api);
  api.dmShowCustomViewportMenu(120, 120);
  const customLabels = normalizedMenuButtonLabels(api.dmMenuElement());

  sandbox.document.getElementById('workflowCatalog').fire('click');
  sandbox.CM.previewCard(standaloneCard('Wall', false));
  resetMenu(api);
  api.dmShowCatalogViewportMenu(120, 120);
  const catalogLabels = normalizedMenuButtonLabels(api.dmMenuElement());

  assert.deepStrictEqual(catalogLabels, customLabels,
    'Catalog and Custom Wall previews drifted away from their shared menu contract');
  assertNoStandaloneCameraOrCustomHandoff(catalogLabels, 'Catalog/Custom Wall');
  assertContractFamilies(catalogLabels, CONTEXT_MENU_CONTRACT.wall_hoods, 'Wall');
  ['Interior shelves', '0 shelves', '6 shelves', 'Open shelf', 'Hinge side', 'Door layout',
    'Open cabinet', 'Close cabinet', 'Materials & hardware…']
    .forEach((label) => assert.ok(catalogLabels.some((actual) => actual.includes(label)),
      'Wall shared menu is missing core setting: ' + label));
});

test('Configurator begins with the identical shared menu for one selected Base cabinet', () => {
  const api = sandbox.__kcsAppTest;
  assert.strictEqual(typeof api.dmConfiguratorStandaloneAdapter, 'function',
    'the Configurator has no adapter for the shared cabinet menu');

  const host = loadConfiguratorHost('base');
  const configuratorLabels = normalizedMenuButtonLabels(
    showConfiguratorCabinetMenu(host.targetId));

  sandbox.document.getElementById('workflowCatalog').fire('click');
  sandbox.CM.previewCard(standaloneCard('Base', false));
  resetMenu(api);
  api.dmShowCatalogViewportMenu(120, 120);
  const catalogLabels = normalizedMenuButtonLabels(api.dmMenuElement());

  assert.deepStrictEqual(configuratorLabels.slice(0, catalogLabels.length), catalogLabels,
    'the single-cabinet Configurator core drifted from Catalog/Custom');
  assert.ok(configuratorLabels.length > catalogLabels.length,
    'Configurator lost its kitchen-only organization and selection actions');
  assertContractFamilies(configuratorLabels, CONTEXT_MENU_CONTRACT.cooktops,
    'Configurator Base');
  assertContractFamilies(configuratorLabels, CONTEXT_MENU_CONTRACT.base_replacements,
    'Configurator Base');
});

test('Configurator omits the cross-run copy action', () => {
  const api = sandbox.__kcsAppTest;
  const host = loadConfiguratorHost('base');
  host.recipe.runs.push({ id: 'B', kind: 'wall', clear_length_mm: 1200,
    levels: { base: { module_ids_start_to_end: ['B-gap'] } } });
  const labels = normalizedMenuButtonLabels(showConfiguratorCabinetMenu(host.targetId));
  assert.ok(!labels.some((label) => label === 'Copy to…' || label === 'Run B'),
    'the Configurator must not expose a cross-run copy action');
});

test('wall Open shelf right-click action preserves the cabinet and shelf family', () => {
  const api = sandbox.__kcsAppTest;
  const host = loadConfiguratorHost('wall');
  let menu = showConfiguratorCabinetMenu(host.targetId);
  const action = menuButton(menu, 'Open shelf');
  assert.ok(action && !action.disabled, 'wall cabinets must expose Open shelf');
  action.fire('click');

  const entry = configuratorModule(host.recipe, host.targetId);
  assert.deepStrictEqual(
    [entry.kind, entry.level, entry.front, entry.shelves, entry.drawers],
    ['storage', 'wall', 'open_shelf', 3, 0]
  );

  menu = showConfiguratorCabinetMenu(host.targetId);
  const labels = normalizedMenuButtonLabels(menu);
  assert.ok(labels.includes('Interior shelves'));
  assert.ok(!labels.includes('Hinge side'),
    'an open-shelf cabinet must not expose door hinge settings');
  assert.ok(!labels.includes('Door layout'),
    'an open-shelf cabinet must not expose door layout settings');
});

test('Configurator sink menu toggles preserve custom front rows', () => {
  const host = loadConfiguratorHost('base');
  const target = configuratorModule(host.recipe, host.targetId);
  const rows = [
    { type: 'door', height: 300, shelves: 0 },
    { type: 'drawer', height: 500 }
  ];
  target.front = 'custom';
  target.rows = plain(rows);

  let menu = showConfiguratorCabinetMenu(host.targetId);
  const addSink = menuButton(menu, 'Apron ceramic sink');
  assert.ok(addSink && !addSink.disabled,
    'a compatible custom base cabinet cannot add a sink');
  addSink.fire('click');
  assert.strictEqual(target.kind, 'sink');
  assert.deepStrictEqual(target.rows, rows,
    'adding a sink discarded the custom front sections');

  menu = showConfiguratorCabinetMenu(host.targetId);
  const removeSink = menuButton(menu, '\u2713 Apron ceramic sink');
  assert.ok(removeSink && !removeSink.disabled,
    'the fitted sink has no checked off-toggle');
  removeSink.fire('click');
  assert.strictEqual(target.kind, 'storage');
  assert.deepStrictEqual(target.rows, rows,
    'removing a sink discarded the custom front sections');
});

test('Configurator begins with the identical shared menu for one selected Wall cabinet', () => {
  const api = sandbox.__kcsAppTest;
  const host = loadConfiguratorHost('wall');
  const configuratorLabels = normalizedMenuButtonLabels(
    showConfiguratorCabinetMenu(host.targetId));

  sandbox.document.getElementById('workflowCatalog').fire('click');
  sandbox.CM.previewCard(standaloneCard('Wall', false));
  resetMenu(api);
  api.dmShowCatalogViewportMenu(120, 120);
  const catalogLabels = normalizedMenuButtonLabels(api.dmMenuElement());

  assert.deepStrictEqual(configuratorLabels.slice(0, catalogLabels.length), catalogLabels,
    'the single-cabinet Configurator Wall core drifted from Catalog/Custom');
  assert.ok(configuratorLabels.length > catalogLabels.length,
    'Configurator Wall lost its kitchen-only organization and selection actions');
  assertContractFamilies(configuratorLabels, CONTEXT_MENU_CONTRACT.wall_hoods,
    'Configurator Wall');
});

test('one contract label change reaches Catalog, Custom and Configurator menus', () => {
  const api = sandbox.__kcsAppTest;
  const changed = JSON.parse(JSON.stringify(CONTEXT_MENU_CONTRACT));
  const sentinel = 'Contract-driven test cooktop';
  changed.cooktops[0].label = sentinel;
  assert.strictEqual(sandbox.CM.setContextMenuContract(changed), true);

  try {
    const host = loadConfiguratorHost('base');
    assert.ok(normalizedMenuButtonLabels(showConfiguratorCabinetMenu(host.targetId)).includes(sentinel),
      'Configurator hardcodes the cooktop label instead of reading the shared contract');

    sandbox.document.getElementById('workflowCatalog').fire('click');
    sandbox.CM.previewCard(standaloneCard('Base', false));
    resetMenu(api);
    api.dmShowCatalogViewportMenu(120, 120);
    assert.ok(normalizedMenuButtonLabels(api.dmMenuElement()).includes(sentinel),
      'Catalog did not receive the changed shared-contract label');

    sandbox.document.getElementById('workflowCustom').fire('click');
    configureStandaloneCustom('Base', 'door');
    resetMenu(api);
    api.dmShowCustomViewportMenu(120, 120);
    assert.ok(normalizedMenuButtonLabels(api.dmMenuElement()).includes(sentinel),
      'Custom did not receive the changed shared-contract label');
  } finally {
    assert.strictEqual(sandbox.CM.setContextMenuContract(CONTEXT_MENU_CONTRACT), true);
  }
});

test('one contract cooktop reaction reaches Catalog, Custom and Configurator', () => {
  const api = sandbox.__kcsAppTest;
  const changed = JSON.parse(JSON.stringify(CONTEXT_MENU_CONTRACT));
  const action = changed.cooktops[0];
  action.label = 'Contract reaction cooktop';
  action.forces.shelves = 4;
  assert.ok(action.clears.includes('sink'));
  assert.strictEqual(sandbox.CM.setContextMenuContract(changed), true);

  try {
    sandbox.document.getElementById('workflowCatalog').fire('click');
    const card = standaloneCard('Base', false);
    sandbox.CM.previewCard(card);
    api.dmSetCatalogPreviewOptions({
      sink: true, sink_model: 'apron_ceramic', countertop: true, shelves: 1
    });
    resetMenu(api);
    api.dmShowCatalogViewportMenu(120, 120);
    let button = menuButton(api.dmMenuElement(), action.label);
    assert.ok(button && !button.disabled,
      'Catalog did not apply the changed cooktop eligibility');
    button.fire('click');
    let options = api.dmCatalogPreviewOptions(card);
    assert.strictEqual(options.sink, false,
      'Catalog ignored the contract cooktop sink-clear reaction');
    assert.strictEqual(options.shelves, 4,
      'Catalog ignored the changed contract force');
    assert.strictEqual(options.cooktop_model.id, action.model);

    sandbox.document.getElementById('workflowCustom').fire('click');
    configureStandaloneCustom('Base', 'door');
    sandbox.document.getElementById('optSink').checked = true;
    sandbox.document.getElementById('sinkModel').value = 'apron_ceramic';
    resetMenu(api);
    api.dmShowCustomViewportMenu(120, 120);
    button = menuButton(api.dmMenuElement(), action.label);
    assert.ok(button && !button.disabled,
      'Custom did not apply the changed cooktop eligibility');
    button.fire('click');
    assert.strictEqual(sandbox.document.getElementById('optSink').checked, false,
      'Custom ignored the contract cooktop sink-clear reaction');
    assert.strictEqual(String(sandbox.document.getElementById('optShelves').value), '4',
      'Custom ignored the changed contract force');

    const host = loadConfiguratorHost('base');
    let menu = showConfiguratorCabinetMenu(host.targetId);
    menuButton(menu, changed.sinks[0].label).fire('click');
    assert.strictEqual(configuratorModule(host.recipe, host.targetId).kind, 'sink');
    menu = showConfiguratorCabinetMenu(host.targetId);
    button = menuButton(menu, action.label);
    assert.ok(button && !button.disabled,
      'Configurator did not apply the changed cooktop eligibility');
    button.fire('click');
    const configured = configuratorModule(host.recipe, host.targetId);
    assert.strictEqual(configured.kind, 'storage',
      'Configurator ignored the contract cooktop sink-clear reaction');
    assert.strictEqual(configured.fixture_model, undefined);
    assert.strictEqual(configured.shelves, 4,
      'Configurator ignored the changed contract force');
    assert.strictEqual(configured.cooktop_model.id, action.model);
  } finally {
    assert.strictEqual(sandbox.CM.setContextMenuContract(CONTEXT_MENU_CONTRACT), true);
  }
});

test('contract toggle false prevents an active product from becoming an off-toggle everywhere', () => {
  const api = sandbox.__kcsAppTest;
  const changed = plain(CONTEXT_MENU_CONTRACT);
  const action = changed.cooktops[0];
  action.label = 'Non-removable contract cooktop';
  action.model = 'contract_non_removable_cooktop';
  action.toggle = false;
  assert.strictEqual(sandbox.CM.setContextMenuContract(changed), true);

  try {
    sandbox.document.getElementById('workflowCatalog').fire('click');
    const card = standaloneCard('Base', false);
    sandbox.CM.previewCard(card);
    resetMenu(api);
    api.dmShowCatalogViewportMenu(120, 120);
    menuButton(api.dmMenuElement(), action.label).fire('click');
    api.dmShowCatalogViewportMenu(120, 120);
    let checked = menuButton(api.dmMenuElement(), '\u2713 ' + action.label);
    assert.ok(checked && checked.disabled,
      'Catalog exposes a forbidden off-toggle when contract toggle is false');
    checked.fire('click');
    assert.strictEqual(api.dmCatalogPreviewOptions(card).cooktop_model.id, action.model);

    sandbox.document.getElementById('workflowCustom').fire('click');
    configureStandaloneCustom('Base', 'door');
    resetMenu(api);
    api.dmShowCustomViewportMenu(120, 120);
    menuButton(api.dmMenuElement(), action.label).fire('click');
    api.dmShowCustomViewportMenu(120, 120);
    checked = menuButton(api.dmMenuElement(), '\u2713 ' + action.label);
    assert.ok(checked && checked.disabled,
      'Custom exposes a forbidden off-toggle when contract toggle is false');
    checked.fire('click');
    assert.strictEqual(api.dmCustomStandaloneAdapter().state().opts.cooktop_model.id,
      action.model);

    const host = loadConfiguratorHost('base');
    let menu = showConfiguratorCabinetMenu(host.targetId);
    menuButton(menu, action.label).fire('click');
    menu = showConfiguratorCabinetMenu(host.targetId);
    checked = menuButton(menu, '\u2713 ' + action.label);
    assert.ok(checked && checked.disabled,
      'Configurator exposes a forbidden off-toggle when contract toggle is false');
    checked.fire('click');
    assert.strictEqual(configuratorModule(host.recipe, host.targetId).cooktop_model.id,
      action.model);
  } finally {
    assert.strictEqual(sandbox.CM.setContextMenuContract(CONTEXT_MENU_CONTRACT), true);
  }
});

test('changed requirements and arbitrary contract payload fields run identically everywhere', () => {
  const api = sandbox.__kcsAppTest;
  const changed = plain(CONTEXT_MENU_CONTRACT);
  const action = changed.cooktops[0];
  action.label = 'Fully declarative contract cooktop';
  action.model = 'contract_declarative_cooktop';
  action.requirements.required_width_mm = 601;
  action.requirements.width_tolerance_mm = 0;
  assert.strictEqual(sandbox.CM.setContextMenuContract(changed), true);

  try {
    sandbox.document.getElementById('workflowCatalog').fire('click');
    const card = standaloneCard('Base', false);
    sandbox.CM.previewCard(card);
    resetMenu(api);
    api.dmShowCatalogViewportMenu(120, 120);
    assert.ok(menuButton(api.dmMenuElement(), action.label).disabled,
      'Catalog ignored the changed width requirement');

    sandbox.document.getElementById('workflowCustom').fire('click');
    configureStandaloneCustom('Base', 'door');
    resetMenu(api);
    api.dmShowCustomViewportMenu(120, 120);
    assert.ok(menuButton(api.dmMenuElement(), action.label).disabled,
      'Custom ignored the changed width requirement');

    const host = loadConfiguratorHost('base');
    let menu = showConfiguratorCabinetMenu(host.targetId);
    assert.ok(menuButton(menu, action.label).disabled,
      'Configurator ignored the changed width requirement');

    action.requirements.required_width_mm = 600;
    action.activate = {
      kind: 'storage', front: 'glass_door', width_mm: 610,
      shelves: 5, hinge: 'right', probe_activate: 'from-activate'
    };
    action.forces.probe_force = 'from-force';
    action.clears.push('probe_clear');
    action.references = {
      probe_reference: { id: 'contract-reference', source: 'contract-test' }
    };
    assert.strictEqual(sandbox.CM.setContextMenuContract(changed), true);

    sandbox.CM.previewCard(card);
    api.dmSetCatalogPreviewOptions({ probe_clear: 'remove-me' });
    resetMenu(api);
    api.dmShowCatalogViewportMenu(120, 120);
    let button = menuButton(api.dmMenuElement(), action.label);
    assert.ok(button && !button.disabled,
      'enabled Catalog action missing; state=' + JSON.stringify(api.dmCatalogStandaloneAdapter().state()));
    button.fire('click');
    const catalog = api.dmCatalogStandaloneAdapter().state();
    assert.strictEqual(catalog.front, 'glass_door');
    assert.strictEqual(catalog.width, 610);
    assert.strictEqual(catalog.opts.shelves, 5);
    assert.strictEqual(catalog.opts.hinge, 'right');
    assert.strictEqual(catalog.opts.probe_activate, 'from-activate');
    assert.strictEqual(catalog.opts.probe_force, 'from-force');
    assert.strictEqual(catalog.opts.probe_clear, null);
    assert.deepStrictEqual(plain(catalog.opts.probe_reference), {
      id: 'contract-reference', version: 1, source: 'contract-test'
    });
    api.dmShowCatalogViewportMenu(120, 120);
    assert.ok(!menuButton(api.dmMenuElement(), '\u2713 ' + action.label).disabled,
      'the active Catalog action disappeared after its contract changed the host geometry');

    const customAdapter = api.dmCustomStandaloneAdapter();
    customAdapter.setOptions({ probe_clear: 'remove-me' });
    resetMenu(api);
    api.dmShowCustomViewportMenu(120, 120);
    button = menuButton(api.dmMenuElement(), action.label);
    assert.ok(button && !button.disabled,
      'enabled Custom action missing; state=' + JSON.stringify(api.dmCustomStandaloneAdapter().state()));
    button.fire('click');
    const custom = api.dmCustomStandaloneAdapter().state();
    assert.strictEqual(custom.front, 'glass_door');
    assert.strictEqual(custom.width, 610);
    assert.strictEqual(custom.opts.shelves, 5);
    assert.strictEqual(custom.opts.hinge, 'right');
    assert.strictEqual(custom.opts.probe_activate, 'from-activate');
    assert.strictEqual(custom.opts.probe_force, 'from-force');
    assert.strictEqual(custom.opts.probe_clear, null);
    assert.deepStrictEqual(plain(custom.opts.probe_reference), {
      id: 'contract-reference', version: 1, source: 'contract-test'
    });
    api.dmShowCustomViewportMenu(120, 120);
    assert.ok(!menuButton(api.dmMenuElement(), '\u2713 ' + action.label).disabled,
      'the active Custom action disappeared after its contract changed the host geometry');

    const configuredBefore = configuratorModule(host.recipe, host.targetId);
    configuredBefore.probe_clear = 'remove-me';
    menu = showConfiguratorCabinetMenu(host.targetId);
    button = menuButton(menu, action.label);
    assert.ok(button && !button.disabled,
      'enabled Configurator action missing; entry=' + JSON.stringify(configuredBefore));
    button.fire('click');
    const configured = configuratorModule(host.recipe, host.targetId);
    assert.strictEqual(configured.front, 'glass_door');
    assert.strictEqual(configured.width_mm, 610);
    assert.strictEqual(configured.shelves, 5);
    assert.strictEqual(configured.hinge, 'right');
    assert.strictEqual(configured.probe_activate, 'from-activate');
    assert.strictEqual(configured.probe_force, 'from-force');
    assert.strictEqual(configured.probe_clear, undefined);
    assert.deepStrictEqual(plain(configured.probe_reference), {
      id: 'contract-reference', version: 1, source: 'contract-test'
    });
    menu = showConfiguratorCabinetMenu(host.targetId);
    assert.ok(!menuButton(menu, '\u2713 ' + action.label).disabled,
      'the active Configurator action disappeared after its contract changed the host geometry');
  } finally {
    assert.strictEqual(sandbox.CM.setContextMenuContract(CONTEXT_MENU_CONTRACT), true);
  }
});

test('fixed replacements restore the exact Catalog, Custom and Configurator host state', () => {
  const api = sandbox.__kcsAppTest;
  const replacement = CONTEXT_MENU_CONTRACT.base_replacements
    .filter((item) => item.front === 'freestanding_washing_machine_600')[0];
  assert.ok(replacement && replacement.restore === 'host_snapshot');

  sandbox.document.getElementById('workflowCatalog').fire('click');
  const card = standaloneCard('Base', false);
  card.front = 'glass_door';
  card.hmm = 910;
  card.dmm = 645;
  card.shelves = 4;
  sandbox.CM.previewCard(card);
  api.dmSetCatalogPreviewOptions({
    shelves: 4, hinge: 'right', doors: 'double', open: 100,
    countertop: true, upstand: true, probe_host: { surface: 'catalog' }
  });
  const catalogBefore = plain({
    spec: api.catalogPreviewState().spec,
    opts: api.dmCatalogPreviewOptions(card)
  });
  resetMenu(api);
  api.dmShowCatalogViewportMenu(120, 120);
  menuButton(api.dmMenuElement(), 'Replace with ' + replacement.label).fire('click');
  api.dmShowCatalogViewportMenu(120, 120);
  let checked = menuButton(api.dmMenuElement(), '\u2713 ' + replacement.label);
  assert.ok(checked && !checked.disabled,
    'fixed Catalog replacement vanished after changing category and dimensions');
  checked.fire('click');
  assert.deepStrictEqual(plain({
    spec: api.catalogPreviewState().spec,
    opts: api.dmCatalogPreviewOptions(card)
  }), catalogBefore, 'Catalog did not restore its exact preview host');

  sandbox.document.getElementById('workflowCustom').fire('click');
  configureStandaloneCustom('Base', 'glass_door');
  sandbox.document.getElementById('cH').value = '83';
  sandbox.document.getElementById('cDcarc').value = '61';
  sandbox.document.getElementById('cPlinth').value = '9';
  sandbox.document.getElementById('optShelves').value = '4';
  sandbox.document.getElementById('optHinge').value = 'right';
  sandbox.document.getElementById('optDoors').value = 'double';
  sandbox.document.getElementById('openAmt').value = '100';
  sandbox.document.getElementById('hideInterior').checked = true;
  sandbox.document.getElementById('optBase').value = 'legs';
  sandbox.document.getElementById('optCountertop').checked = true;
  sandbox.document.getElementById('optUpstand').checked = true;
  sandbox.document.getElementById('leftSidePanel').value = 'end';
  sandbox.document.getElementById('rightSidePanel').value = 'cover';
  api.dmCustomStandaloneAdapter().setOptions({
    probe_host: { surface: 'custom' }
  });
  function customSnapshot() {
    const state = api.dmCustomStandaloneAdapter().state();
    return plain({
      category: state.category, front: state.front,
      width: state.width, height: state.height, depth: state.depth,
      drawers: state.drawers, shelves: state.shelves,
      hinge: state.hinge, doors: state.doors, open: state.open, opts: state.opts
    });
  }
  const customBefore = customSnapshot();
  resetMenu(api);
  api.dmShowCustomViewportMenu(120, 120);
  menuButton(api.dmMenuElement(), 'Replace with ' + replacement.label).fire('click');
  api.dmShowCustomViewportMenu(120, 120);
  checked = menuButton(api.dmMenuElement(), '\u2713 ' + replacement.label);
  assert.ok(checked && !checked.disabled,
    'fixed Custom replacement vanished after changing category and dimensions');
  checked.fire('click');
  assert.deepStrictEqual(customSnapshot(), customBefore,
    'Custom did not restore its exact form and option host');

  const host = loadConfiguratorHost('base');
  const configuredHost = configuratorModule(host.recipe, host.targetId);
  configuredHost.front = 'glass_door';
  configuredHost.shelves = 4;
  configuredHost.hinge = 'right';
  configuredHost.doors = 'double';
  configuredHost.open = 100;
  configuredHost.finishing_parts = {
    left_side: 'end', right_side: 'cover', upstand: true,
    panel_thickness_mm: 22
  };
  configuredHost.probe_host = { surface: 'configurator', nested: [1, 2, 3] };
  const configuredSnapshot = plain(configuredHost);
  let menu = showConfiguratorCabinetMenu(host.targetId);
  menuButton(menu, 'Replace with ' + replacement.label).fire('click');
  menu = showConfiguratorCabinetMenu(host.targetId);
  checked = menuButton(menu, '\u2713 ' + replacement.label);
  assert.ok(checked && !checked.disabled,
    'fixed Configurator replacement vanished after changing category and dimensions');
  checked.fire('click');
  assert.deepStrictEqual(plain(configuratorModule(host.recipe, host.targetId)),
    configuredSnapshot, 'Configurator did not restore its exact module host');
});

test('Configurator replacement toggles restore the exact Base cabinet host', () => {
  const baseFronts = [
    'built_in_dishwasher_598',
    'pullout_waste_sorting_600',
    'under_sink_waste_sorting_600',
    'freestanding_washing_machine_600',
    'freestanding_cooker_600'
  ];
  baseFronts.forEach((front) => {
    const replacement = CONTEXT_MENU_CONTRACT.base_replacements
      .filter((item) => item.front === front)[0];
    assert.ok(replacement, 'missing test replacement in the shared contract: ' + front);
    const host = loadConfiguratorHost('base');
    let menu = showConfiguratorCabinetMenu(host.targetId);
    const add = menuButton(menu, 'Replace with ' + replacement.label);
    assert.ok(add && !add.disabled,
      'Configurator replacement is unavailable: ' + replacement.label);
    add.fire('click');
    assert.strictEqual(configuratorModule(host.recipe, host.targetId).front, front,
      'Configurator did not apply replacement: ' + replacement.label);

    menu = showConfiguratorCabinetMenu(host.targetId);
    const remove = menuButton(menu, '\u2713 ' + replacement.label);
    assert.ok(remove && !remove.disabled,
      'active Configurator replacement is not a checked off-toggle: ' + replacement.label);
    remove.fire('click');

    const restored = configuratorModule(host.recipe, host.targetId);
    assert.deepStrictEqual(
      [restored.level, restored.kind, restored.front, restored.width_mm,
        restored.height_mm, restored.depth_mm, restored.drawers, restored.shelves],
      ['base', 'storage', 'door', 600, 880, 619, 0, 2],
      'turning off ' + replacement.label + ' did not restore the original Base cabinet'
    );
  });
});

test('Undo clears a replacement host snapshot before later host edits', () => {
  const replacement = CONTEXT_MENU_CONTRACT.base_replacements
    .find((item) => item.front === 'built_in_dishwasher_598');
  const host = loadConfiguratorHost('base');
  const api = sandbox.__kcsAppTest;
  let menu = showConfiguratorCabinetMenu(host.targetId);
  menuButton(menu, 'Replace with ' + replacement.label).fire('click');
  assert.strictEqual(configuratorModule(host.recipe, host.targetId).front,
    'built_in_dishwasher_598');

  api.dmUndoStep();
  assert.strictEqual(configuratorModule(host.recipe, host.targetId).front, 'door');
  api.dmConfiguratorStandaloneAdapter(host.targetId).setFront('drawers', 4);
  assert.deepStrictEqual(
    [configuratorModule(host.recipe, host.targetId).front,
      configuratorModule(host.recipe, host.targetId).drawers],
    ['drawers', 4]
  );

  menu = showConfiguratorCabinetMenu(host.targetId);
  menuButton(menu, 'Replace with ' + replacement.label).fire('click');
  menu = showConfiguratorCabinetMenu(host.targetId);
  menuButton(menu, '\u2713 ' + replacement.label).fire('click');
  assert.deepStrictEqual(
    [configuratorModule(host.recipe, host.targetId).front,
      configuratorModule(host.recipe, host.targetId).drawers],
    ['drawers', 4],
    'a stale pre-Undo host snapshot overwrote the later drawer-front edit'
  );
});

test('clearing a Configurator document also clears fixed-product host snapshots', () => {
  const fresh = bootFreshSandbox('en-US');
  const api = fresh.__kcsAppTest;
  ['dmInspWidth', 'dmInspHeight', 'dmInspDepth'].forEach((id) => {
    fresh.document.getElementById(id).parentNode = makeEl('label');
  });
  const host = configuratorHostRecipe('base');
  assert.strictEqual(fresh.CM.loadAutoForEdit({ recipe: host.recipe }), true);
  const replacement = CONTEXT_MENU_CONTRACT.base_replacements
    .find((item) => item.front === 'built_in_dishwasher_598');
  assert.strictEqual(api.dmConfiguratorStandaloneAdapter(host.targetId)
    .applyProduct(replacement, true), true);
  assert.deepStrictEqual(Array.from(api.menuRestoreIds()), [host.targetId]);

  api.dmClearHistory();
  assert.deepStrictEqual(Array.from(api.menuRestoreIds()), [],
    'a discarded document left a same-id appliance host snapshot armed');
});

test('Configurator integrated and exterior hood toggles restore the exact Wall cabinet host', () => {
  const integrated = CONTEXT_MENU_CONTRACT.wall_hoods
    .filter((item) => item.mode === 'attachment')[0];
  const exterior = CONTEXT_MENU_CONTRACT.wall_hoods
    .filter((item) => item.mode === 'fixed')[0];
  assert.ok(integrated && exterior, 'the shared contract must contain both hood modes');

  let host = loadConfiguratorHost('wall');
  let menu = showConfiguratorCabinetMenu(host.targetId);
  let add = menuButton(menu, integrated.label);
  assert.ok(add && !add.disabled, 'Configurator integrated hood is unavailable');
  add.fire('click');
  assert.strictEqual(configuratorModule(host.recipe, host.targetId).hood_model.id,
    integrated.model);
  menu = showConfiguratorCabinetMenu(host.targetId);
  let remove = menuButton(menu, '\u2713 ' + integrated.label);
  assert.ok(remove && !remove.disabled,
    'active integrated hood is not a checked off-toggle');
  remove.fire('click');
  let restored = configuratorModule(host.recipe, host.targetId);
  assert.strictEqual(restored.hood_model, undefined,
    'turning off the integrated hood left its model attached');
  assert.deepStrictEqual(
    [restored.level, restored.kind, restored.front, restored.width_mm,
      restored.height_mm, restored.depth_mm, restored.shelves],
    ['wall', 'storage', 'door', 600, 800, 389, 3],
    'turning off the integrated hood did not restore its Wall cabinet host'
  );

  host = loadConfiguratorHost('wall');
  menu = showConfiguratorCabinetMenu(host.targetId);
  add = menuButton(menu, 'Replace with ' + exterior.label);
  assert.ok(add && !add.disabled, 'Configurator exterior hood is unavailable');
  add.fire('click');
  assert.strictEqual(configuratorModule(host.recipe, host.targetId).front, exterior.front);
  menu = showConfiguratorCabinetMenu(host.targetId);
  remove = menuButton(menu, '\u2713 ' + exterior.label);
  assert.ok(remove && !remove.disabled,
    'active exterior hood is not a checked off-toggle');
  remove.fire('click');
  restored = configuratorModule(host.recipe, host.targetId);
  assert.deepStrictEqual(
    [restored.level, restored.kind, restored.front, restored.width_mm,
      restored.height_mm, restored.depth_mm, restored.shelves],
    ['wall', 'storage', 'door', 600, 800, 389, 3],
    'turning off the exterior hood did not restore its Wall cabinet host'
  );
});

test('saved user Catalog cards receive the same shared right-click menu', () => {
  const api = sandbox.__kcsAppTest;
  sandbox.document.getElementById('workflowCatalog').fire('click');
  configureStandaloneCustom('Base', 'door');

  sandbox.CM.previewCard(standaloneCard('Base', false));
  resetMenu(api);
  api.dmShowCatalogViewportMenu(120, 120);
  const builtinLabels = normalizedMenuButtonLabels(api.dmMenuElement());

  sandbox.CM.previewCard(standaloneCard('Base', true));
  resetMenu(api);
  api.dmShowCatalogViewportMenu(120, 120);
  const userLabels = normalizedMenuButtonLabels(api.dmMenuElement());

  assert.deepStrictEqual(userLabels, builtinLabels,
    'a saved user card does not receive the built-in card menu contract');
  assertContractFamilies(userLabels, CONTEXT_MENU_CONTRACT.base_replacements,
    'saved user Catalog card');
});

test('Catalog base preview exposes direct actions, sink toggle and no Custom handoff', () => {
  const api = sandbox.__kcsAppTest;
  chooseDetailedInteriors();
  sandbox.document.getElementById('workflowCatalog').fire('click');
  const card = {
    key: 'base_600_2drawer', file: 'base_600_2drawer', lib: 0,
    name: 'Base 600', category: 'Base', build_category: 'Base', front: 'drawers',
    wmm: 600, hmm: 880, dmm: 619, drawers: 2, shelves: 0
  };
  resetMenu(api);
  sandbox.CM.previewCard(card);
  api.dmShowCatalogViewportMenu(120, 120);
  let menu = api.dmMenuElement();
  let labels = normalizedMenuButtonLabels(menu);
  ['Door', '1 drawer', '2 drawers', '5 drawers', 'Open cabinet', 'Close cabinet',
    'Worktop', 'Apron ceramic sink', 'Double quartz sink',
    '600 mm three-burner gas hob', '780 mm three-burner gas hob',
    '600 mm four-zone cooktop', '400 mm two-zone cooktop', 'Replace with Integrated dishwasher',
    'Replace with 40 L pull-out waste sorter', 'Replace with Under-sink waste sorter',
    'Replace with 10 kg washing machine', 'Replace with Freestanding cooker']
    .forEach((label) => assert.ok(labels.some((text) => text === label),
      'missing Catalog base action: ' + label));
  assert.ok(!labels.includes('Edit this cabinet in Custom…'),
    'the removed Catalog Custom handoff is still present');

  const sink = menuButton(menu, 'Apron ceramic sink');
  assert.ok(sink && !sink.disabled, 'eligible sink action is unavailable');
  sink.fire('click');
  let state = api.catalogPreviewState();
  assert.strictEqual(state.dirty, true);
  assert.strictEqual(state.overrides.sink, true);
  assert.strictEqual(state.overrides.countertop, true);
  assert.strictEqual(state.overrides.sink_model, 'apron_ceramic');

  api.dmShowCatalogViewportMenu(120, 120);
  menu = api.dmMenuElement();
  labels = menuLabels(menu);
  assert.ok(labels.includes('✓ Apron ceramic sink'),
    'fitted sink is not checked on the reopened menu');
  menuButton(menu, '✓ Apron ceramic sink').fire('click');
  state = api.catalogPreviewState();
  assert.strictEqual(state.overrides.sink, false,
    'clicking the checked sink did not remove it');
});

test('Catalog cooktop selection forces a supporting worktop', () => {
  const api = sandbox.__kcsAppTest;
  sandbox.document.getElementById('workflowCatalog').fire('click');
  const card = {
    key: 'base_600_door', file: 'base_600_door', lib: 0,
    category: 'Base', build_category: 'Base', front: 'door',
    wmm: 600, hmm: 880, dmm: 619, dw: 600, dh: 880, dd: 619,
    drawers: 0, shelves: 1
  };
  resetMenu(api);
  sandbox.CM.previewCard(card);
  api.dmShowCatalogViewportMenu(120, 120);
  const stove = menuButton(api.dmMenuElement(), '600 mm three-burner gas hob');
  assert.ok(stove && !stove.disabled, 'eligible 600 mm gas hob is unavailable');
  stove.fire('click');
  const options = api.dmCatalogPreviewOptions(card);
  assert.strictEqual(options.countertop, true,
    'a catalog cooktop can be shown/placed without a worktop');
  assert.strictEqual(options.cooktop_model.id, 'generic_gas_hob_600');
});

test('Catalog appliance replacements are checked toggles', () => {
  const api = sandbox.__kcsAppTest;
  sandbox.document.getElementById('workflowCatalog').fire('click');
  [
    ['Replace with Integrated dishwasher', '✓ Integrated dishwasher', 'built_in_dishwasher_598'],
    ['Replace with 40 L pull-out waste sorter', '✓ 40 L pull-out waste sorter', 'pullout_waste_sorting_600'],
    ['Replace with Under-sink waste sorter', '✓ Under-sink waste sorter', 'under_sink_waste_sorting_600'],
    ['Replace with 10 kg washing machine', '✓ 10 kg washing machine', 'freestanding_washing_machine_600'],
    ['Replace with Freestanding cooker', '✓ Freestanding cooker', 'freestanding_cooker_600']
  ].forEach(([replaceLabel, checkedLabel, expectedFront]) => {
    const card = {
      key: 'base_600_toggle_' + expectedFront, file: 'base_600_toggle_' + expectedFront,
      lib: 0, category: 'Base', build_category: 'Base', front: 'door',
      wmm: 600, hmm: 880, dmm: 619, drawers: 0, shelves: 1
    };
    resetMenu(api);
    sandbox.CM.previewCard(card);
    api.dmShowCatalogViewportMenu(120, 120);
    const replace = menuButton(api.dmMenuElement(), replaceLabel);
    assert.ok(replace && !replace.disabled, 'replacement is unavailable: ' + replaceLabel);
    replace.fire('click');
    assert.strictEqual(api.catalogPreviewState().spec.front, expectedFront,
      'replacement did not update the preview front: ' + replaceLabel);

    api.dmShowCatalogViewportMenu(120, 120);
    const checked = menuButton(api.dmMenuElement(), checkedLabel);
    assert.ok(checked && !checked.disabled, 'active replacement is not a checked toggle: ' + checkedLabel);
    checked.fire('click');
    assert.strictEqual(api.catalogPreviewState().spec.front, 'door',
      'checked replacement did not restore the host cabinet: ' + checkedLabel);
    assert.strictEqual(api.catalogPreviewState().spec.category, 'Base',
      'checked replacement did not restore the host category: ' + checkedLabel);
  });
});

test('Custom appliance replacements use the same checked toggle to restore their host', () => {
  const api = sandbox.__kcsAppTest;
  sandbox.document.getElementById('workflowCustom').fire('click');
  CONTEXT_MENU_CONTRACT.base_replacements.forEach((replacement) => {
    configureStandaloneCustom('Base', 'door');
    resetMenu(api);
    api.dmShowCustomViewportMenu(120, 120);
    const replaceLabel = 'Replace with ' + replacement.label;
    const replace = menuButton(api.dmMenuElement(), replaceLabel);
    assert.ok(replace && !replace.disabled,
      'Custom replacement is unavailable: ' + replaceLabel);
    replace.fire('click');

    api.dmShowCustomViewportMenu(120, 120);
    const checkedLabel = '✓ ' + replacement.label;
    const checked = menuButton(api.dmMenuElement(), checkedLabel);
    assert.ok(checked && !checked.disabled,
      'Custom replacement is not a checked off-toggle: ' + checkedLabel);
    checked.fire('click');
    assert.strictEqual(String(sandbox.document.getElementById('cType').value), 'Base');
    assert.strictEqual(String(sandbox.document.getElementById('cFront').value), 'door');
  });
});

test('Custom sink, cooktop and integrated hood actions uncheck themselves', () => {
  const api = sandbox.__kcsAppTest;
  sandbox.document.getElementById('workflowCustom').fire('click');

  configureStandaloneCustom('Base', 'door');
  resetMenu(api);
  api.dmShowCustomViewportMenu(120, 120);
  menuButton(api.dmMenuElement(), 'Apron ceramic sink').fire('click');
  api.dmShowCustomViewportMenu(120, 120);
  let active = menuButton(api.dmMenuElement(), '✓ Apron ceramic sink');
  assert.ok(active && !active.disabled, 'the Custom sink has no checked off-toggle');
  active.fire('click');
  assert.strictEqual(sandbox.document.getElementById('optSink').checked, false);

  configureStandaloneCustom('Base', 'door');
  resetMenu(api);
  api.dmShowCustomViewportMenu(120, 120);
  menuButton(api.dmMenuElement(), '600 mm three-burner gas hob').fire('click');
  api.dmShowCustomViewportMenu(120, 120);
  active = menuButton(api.dmMenuElement(), '✓ 600 mm three-burner gas hob');
  assert.ok(active && !active.disabled, 'the Custom cooktop has no checked off-toggle');
  active.fire('click');
  api.dmShowCustomViewportMenu(120, 120);
  assert.ok(menuButton(api.dmMenuElement(), '600 mm three-burner gas hob'),
    'clicking the checked Custom cooktop did not remove it');

  configureStandaloneCustom('Wall', 'door');
  resetMenu(api);
  api.dmShowCustomViewportMenu(120, 120);
  menuButton(api.dmMenuElement(), 'Integrated hood').fire('click');
  api.dmShowCustomViewportMenu(120, 120);
  active = menuButton(api.dmMenuElement(), '✓ Integrated hood');
  assert.ok(active && !active.disabled, 'the Custom hood has no checked off-toggle');
  active.fire('click');
  api.dmShowCustomViewportMenu(120, 120);
  assert.ok(menuButton(api.dmMenuElement(), 'Integrated hood'),
    'clicking the checked Custom hood did not remove it');
});

test('Catalog oven host does not offer an enabled sink', () => {
  const api = sandbox.__kcsAppTest;
  sandbox.document.getElementById('workflowCatalog').fire('click');
  const card = {
    key: 'base_600_oven', file: 'base_600_oven', lib: 0,
    category: 'Base', build_category: 'Base', front: 'oven_housing',
    appliance_model: 'generic_oven_600', wmm: 600, hmm: 880, dmm: 619,
    drawers: 1, shelves: 0
  };
  resetMenu(api);
  sandbox.CM.previewCard(card);
  api.dmShowCatalogViewportMenu(120, 120);
  const sink = menuButton(api.dmMenuElement(), 'Apron ceramic sink');
  assert.ok(sink && sink.disabled,
    'an oven housing incorrectly accepts a fitted sink');
  const labels = menuLabels(api.dmMenuElement());
  assert.ok(labels.includes('✓ Standard built-in oven'));
  assert.ok(labels.includes('Built-In 44 L combi microwave'));
});

test('Catalog wall preview exposes shelves and both hood actions', () => {
  const api = sandbox.__kcsAppTest;
  sandbox.document.getElementById('workflowCatalog').fire('click');
  const card = {
    key: 'wall_600_800', file: 'wall_600_800', lib: 0,
    category: 'Wall', build_category: 'Wall', front: 'door',
    wmm: 600, hmm: 800, dmm: 389, drawers: 0, shelves: 2
  };
  resetMenu(api);
  sandbox.CM.previewCard(card);
  api.dmShowCatalogViewportMenu(120, 120);
  const labels = menuLabels(api.dmMenuElement());
  ['0 shelves', '2 shelves', '6 shelves', 'Integrated hood',
    'Replace with 598 mm exterior hood']
    .forEach((label) => assert.ok(normalizedMenuButtonLabels(api.dmMenuElement()).includes(label),
      'missing Catalog wall action: ' + label));
  const integrated = menuButton(api.dmMenuElement(), 'Integrated hood');
  assert.ok(integrated && !integrated.disabled, 'eligible wall hood is unavailable');
  integrated.fire('click');
  api.dmShowCatalogViewportMenu(120, 120);
  assert.ok(menuLabels(api.dmMenuElement()).includes('✓ Integrated hood'),
    'integrated hood is not checked after adding it');
  menuButton(api.dmMenuElement(), '✓ Integrated hood').fire('click');
  assert.strictEqual(api.dmCatalogPreviewOptions(card).hood_model, null,
    'clicking the checked integrated hood did not remove it');
});

test('Catalog preview edits are the exact payload sent by Place', () => {
  const api = sandbox.__kcsAppTest;
  sandbox.document.getElementById('workflowCatalog').fire('click');
  const card = {
    key: 'base_600_door', file: 'base_600_door', lib: 0,
    category: 'Base', build_category: 'Base', front: 'door',
    wmm: 600, hmm: 880, dmm: 619, drawers: 0, shelves: 1
  };
  sandbox.CM.previewCard(card);
  api.dmSetCatalogPreviewOptions({
    countertop: true,
    cooktop_model: { id: 'generic_gas_hob_600', version: 1 }
  });

  const placeSource = SOURCE.match(/function placeThis\(\) \{[\s\S]*?\n    \}/)[0];
  assert.ok(placeSource.includes('var opts = dmCatalogPreviewOptions(c);'));
  assert.ok(placeSource.includes('JSON.stringify(_previewSpec)'));
  assert.ok(placeSource.includes('JSON.stringify(opts)'));
  const options = api.dmCatalogPreviewOptions(card);
  assert.strictEqual(options.countertop, true);
  assert.strictEqual(options.cooktop_model.id, 'generic_gas_hob_600');
});

test('Custom 3D viewer keeps edit actions but omits camera shortcuts', () => {
  const api = sandbox.__kcsAppTest;
  chooseDetailedInteriors();
  const type = sandbox.document.getElementById('cType');
  const front = sandbox.document.getElementById('cFront');
  const drawers = sandbox.document.getElementById('optDrawers');
  const open = sandbox.document.getElementById('openAmt');
  type.value = 'Base';
  front.value = 'door';
  front.options = [
    { value: 'door', textContent: 'Door(s)', disabled: false, hidden: false },
    { value: 'drawers', textContent: 'Drawers', disabled: false, hidden: false }
  ];
  drawers.value = '3';
  drawers.options = [1, 2, 3, 4, 5].map((value) =>
    ({ value: String(value), textContent: String(value), disabled: false, hidden: false }));
  open.value = '0';
  sandbox.document.getElementById('workflowCustom').fire('click');
  resetMenu(api);
  api.dmShowCustomViewportMenu(120, 120);
  const menu = api.dmMenuElement();
  const labels = menuLabels(menu);
  assert.strictEqual(menu.hidden, false);
  assert.ok(labels.includes('Cabinet settings'));
  assert.ok(labels.includes('Materials & hardware…'));
  assertNoStandaloneCameraOrCustomHandoff(labels, 'Custom');
  api.dmSetCustomOpenAmount(100);
  assert.strictEqual(String(open.value), '100');
  api.dmSetCustomOpenAmount(0);
  assert.strictEqual(String(open.value), '0');
});

test('Custom appliance/service state remains available from right-click', () => {
  const api = sandbox.__kcsAppTest;
  const type = sandbox.document.getElementById('cType');
  const front = sandbox.document.getElementById('cFront');
  const worktop = sandbox.document.getElementById('optCountertop');
  const sink = sandbox.document.getElementById('optSink');
  const sinkModel = sandbox.document.getElementById('sinkModel');
  type.value = 'Base';
  front.value = 'door';
  front.options = [
    { value: 'door', textContent: 'Door(s)', disabled: false, hidden: false },
    { value: 'drawers', textContent: 'Drawers', disabled: false, hidden: false },
    { value: 'oven_housing', textContent: 'Oven base (oven + drawer)', disabled: false, hidden: false },
    { value: 'built_in_dishwasher_598', textContent: 'Fully integrated dishwasher', disabled: false, hidden: false },
    { value: 'pullout_waste_sorting_600', textContent: 'Pull-out waste sorting · 40 L', disabled: false, hidden: false }
  ];
  worktop.disabled = false;
  worktop.checked = true;
  sink.disabled = false;
  sink.checked = true;
  sinkModel.disabled = false;
  sinkModel.value = 'apron_ceramic';
  sinkModel.options = [
    { value: 'apron_ceramic', textContent: 'Apron ceramic', disabled: false, hidden: false },
    { value: 'quartz_double_760', textContent: 'Double quartz', disabled: false, hidden: false }
  ];
  resetMenu(api);
  api.dmShowCustomViewportMenu(120, 120);
  const menu = api.dmMenuElement();
  const labels = menuLabels(menu);
  assert.strictEqual(menu.hidden, false);
  assert.ok(labels.includes('Appliances & services'));
  assert.ok(labels.includes('Appliances ▸'));
  assert.ok(labels.includes('Sinks ▸'));
  assert.ok(labels.includes('✓ Apron ceramic sink'));
  assert.ok(labels.includes('Materials & hardware…'));
  assertNoStandaloneCameraOrCustomHandoff(labels, 'Custom');
});

// Reaching the end matters as much as not throwing: the Ruby side calls these
// by name, and a mid-file crash would leave them undefined.
const REQUIRED_GLOBALS = ['setPreviewMesh', 'previewMeshError', 'CM'];
test('the bridge entry points Ruby calls are exported', () => {
  REQUIRED_GLOBALS.forEach((name) => {
    assert.ok(sandbox[name] !== undefined,
      'window.' + name + ' is missing — app.js stopped before the end');
  });
});

const PREVIEW_FUNCTIONS = ['glResetView', 'previewMeshError', 'glInit', 'glInitWebGL',
  'glResize', 'glGetTexture', 'setPreviewMesh', 'glDraw', 'glDrawWebGL'];
test('the preview renderer has one implementation of each entry point', () => {
  PREVIEW_FUNCTIONS.forEach((name) => {
    const declarations = SOURCE.match(new RegExp('function\\s+' + name + '\\s*\\(', 'g')) || [];
    assert.strictEqual(declarations.length, 1,
      name + ' should have one live implementation, not shadowed duplicates');
  });
});

// Every bridge callback main.rb invokes by name must exist, or that feature is
// dead on arrival with no error anyone sees.
const RUBY_CALLBACKS = ['load', 'loadForEdit', 'loadAutoForEdit', 'loadIslandForEdit',
  'receiveAutoRecipe', 'autoRecipeError', 'setStyles', 'setContextMenuContract', 'setSelectionAvailable',
  'setSelectedLineData', 'finishUploaded', 'flashError', 'toast', 'catalogError', 'setUnits', 'loadConfiguratorConfig',
  'invalidateAutoEditTarget', 'autoBuildProgress', 'autoBuildFinished'];

test('every CM callback main.rb calls is defined', () => {
  const missing = RUBY_CALLBACKS.filter((name) => typeof sandbox.CM[name] !== 'function');
  assert.deepStrictEqual(missing, [],
    'main.rb calls these but app.js never defines them: ' + missing.join(', '));
});

// The exact shape of the B172 crash: start-up ran setWorkflow, which reaches the
// 3D selection state, before any preview had ever been rendered.
test('feeding the catalog in does not throw', () => {
  sandbox.document.getElementById('cType').value = 'Base';
  sandbox.document.getElementById('cFront').value = 'door';
  sandbox.CM.load([{
    key: 'base_600_door', name: 'Base 600', category: 'Base', front: 'door',
    wmm: 600, hmm: 880, dmm: 619, unit: 'cm', ufactor: 10, udec: 1, drawers: 3
  }]);
});

test('an empty or failed catalog exposes Retry and can recover without reopening', () => {
  const fresh = bootFreshSandbox('en-US');
  const api = fresh.__kcsAppTest;
  let readyCalls = 0;
  fresh.sketchup = { cm_ready() { readyCalls++; } };

  assert.strictEqual(fresh.CM.load([]), false,
    'an empty native payload was accepted as a delivered catalog');
  assert.deepStrictEqual(JSON.parse(JSON.stringify(api.catalogState())),
    { received: false, stalled: true });
  let empty = fresh.document.getElementById('empty');
  let retry = empty.childNodes.filter((node) => node.textContent === 'Retry').pop();
  assert.ok(retry, 'catalog failure did not expose an in-dialog Retry button');
  retry.fire('click');
  assert.strictEqual(readyCalls, 1, 'Retry did not ask Ruby for the catalog again');

  assert.strictEqual(fresh.CM.load([{
    key: 'base_600_door', name: 'Base 600', category: 'Base', front: 'door',
    wmm: 600, hmm: 880, dmm: 619, unit: 'mm', ufactor: 1, udec: 0
  }]), true);
  assert.deepStrictEqual(JSON.parse(JSON.stringify(api.catalogState())),
    { received: true, stalled: false });

  assert.strictEqual(fresh.CM.catalogError('Catalog refresh failed.'), true);
  assert.deepStrictEqual(JSON.parse(JSON.stringify(api.catalogState())),
    { received: false, stalled: true });
  empty = fresh.document.getElementById('empty');
  retry = empty.childNodes.filter((node) => node.textContent === 'Retry').pop();
  assert.ok(retry, 'a post-load catalog failure did not re-enable Retry');
});

test('an explicit catalog error pauses ready pings until the user presses Retry', () => {
  const timers = Object.create(null);
  let nextTimer = 1;
  const fresh = bootFreshSandbox('en-US', (pending) => {
    pending.setTimeout = function (fn, delay) {
      const id = nextTimer++;
      timers[id] = { fn, delay: Number(delay) || 0 };
      return id;
    };
    pending.clearTimeout = function (id) { delete timers[id]; };
  });
  let readyCalls = 0;
  fresh.sketchup = { cm_ready() { readyCalls++; } };
  const takeTimer = function (delay) {
    const id = Object.keys(timers).find((key) => timers[key].delay === delay);
    assert.ok(id, 'expected a ' + delay + ' ms ready timer');
    const timer = timers[id];
    delete timers[id];
    return timer.fn;
  };

  takeTimer(60)();
  takeTimer(400)();
  assert.strictEqual(readyCalls, 2,
    'transient startup still needs to retry before Ruby reports an error');
  const staleReady = takeTimer(400);
  fresh.CM.catalogError('Persistent catalog read failure.');
  staleReady();
  assert.strictEqual(readyCalls, 2,
    'catalogError left an already-queued ready callback hammering Ruby');
  assert.strictEqual(Object.keys(timers).some((id) => timers[id].delay === 400), false,
    'catalogError scheduled another automatic catalog retry');

  const empty = fresh.document.getElementById('empty');
  const retry = empty.childNodes.filter((node) => node.textContent === 'Retry').pop();
  assert.ok(retry, 'catalogError did not leave an explicit recovery action');
  retry.fire('click');
  assert.strictEqual(readyCalls, 3, 'explicit Retry did not resume the ready handshake');
  assert.strictEqual(Object.keys(timers).some((id) => timers[id].delay === 400), true,
    'explicit Retry did not restore transient background retries');
});

test('a permanently missing native bridge eventually exposes catalog Retry', () => {
  const timers = Object.create(null);
  let nextTimer = 1;
  const fresh = bootFreshSandbox('en-US', (pending) => {
    pending.setTimeout = function (fn, delay) {
      const id = nextTimer++;
      timers[id] = { fn, delay: Number(delay) || 0 };
      return id;
    };
    pending.clearTimeout = function (id) { delete timers[id]; };
  });
  const api = fresh.__kcsAppTest;
  const takeUnwiredTimer = function () {
    const id = Object.keys(timers).find((key) => timers[key].delay === 60);
    assert.ok(id, 'missing bridge stopped the unwired ready timer');
    const timer = timers[id];
    delete timers[id];
    return timer.fn;
  };

  let attempts = 0;
  while (!api.catalogState().stalled && attempts < 100) {
    takeUnwiredTimer()();
    attempts++;
  }

  assert.strictEqual(api.catalogState().stalled, true,
    'an absent cm_ready bridge left the catalog loading forever');
  assert.ok(attempts >= 70,
    'the missing-bridge warning appeared before the startup grace period');
  const empty = fresh.document.getElementById('empty');
  const retry = empty.childNodes.filter((node) => node.textContent === 'Retry').pop();
  assert.ok(retry, 'the missing bridge did not expose an in-dialog Retry action');
});

test('the first catalog load seeds every Configurator length in model units only once', () => {
  const mm = bootFreshSandbox('en-US');
  mm.document.getElementById('cType').value = 'Base';
  mm.document.getElementById('cFront').value = 'door';
  const mmCard = {
    key: 'base_600_door', name: 'Base 600', category: 'Base', front: 'door',
    wmm: 600, hmm: 880, dmm: 619, unit: 'mm', ufactor: 1, udec: 0
  };
  mm.CM.load([mmCard]);
  assert.deepStrictEqual([
    mm.document.getElementById('autoRunLength').value,
    mm.document.getElementById('autoLegB').value,
    mm.document.getElementById('autoLegC').value,
    mm.document.getElementById('autoPeninsulaLength').value
  ], ['3000', '0', '2600', '1000']);

  mm.document.getElementById('autoRunLength').value = '3456';
  mm.CM.load([mmCard]);
  assert.strictEqual(mm.document.getElementById('autoRunLength').value, '3456',
    'refreshing the catalog reset the active Configurator draft');

  const shape = mm.document.getElementById('autoShape');
  shape.value = 'g';
  mm.document.getElementById('autoLegB').value = '0';
  mm.document.getElementById('autoLegC').value = '0';
  mm.document.getElementById('autoPeninsulaLength').value = '0';
  shape.fire('input');
  assert.deepStrictEqual([
    mm.document.getElementById('autoLegB').value,
    mm.document.getElementById('autoLegC').value,
    mm.document.getElementById('autoPeninsulaLength').value
  ], ['2600', '2600', '1000'], 'shape defaults were still centimetre literals');

  const inches = bootFreshSandbox('en-US');
  inches.CM.load([Object.assign({}, mmCard, {
    unit: 'in', ufactor: 25.4, udec: 2
  })]);
  assert.deepStrictEqual([
    inches.document.getElementById('autoRunLength').value,
    inches.document.getElementById('autoLegC').value,
    inches.document.getElementById('autoPeninsulaLength').value
  ].map(Number), [3000, 2600, 1000].map(mm => mm / 25.4));
});

test('localized labels never put decimal commas into number inputs', () => {
  const de = bootFreshSandbox('de-DE');
  de.CM.load([{
    key: 'base_600_door', name: 'Base 600', category: 'Base', front: 'door',
    wmm: 600, hmm: 880, dmm: 619, unit: 'cm', ufactor: 10, udec: 1
  }]);
  const recipe = {
    schema_id: 'kcs.auto_layout_recipe', recipe_version: 2, name: 'Locale input',
    runs: [{ id: 'A', kind: 'wall', clear_length_mm: 2545,
      levels: { base: { module_ids_start_to_end: ['A1'] } } }],
    modules: [{ id: 'A1', run_id: 'A', level: 'base', kind: 'storage', front: 'door',
      width_mm: 2545, height_mm: 880, depth_mm: 619, drawers: 0, shelves: 1 }],
    build_settings: { resolved_dimensions: { base_height_mm: 880, plinth_height_mm: 80,
      tall_height_mm: 2000, cabinet_depth_mm: 619,
      wall_cabinet_height_mm: 800, wall_cabinet_depth_mm: 389 } }
  };
  de.CM.loadAutoForEdit({ recipe, run_length: 2545, leg_b_length: 2605,
    leg_c_length: 2605, peninsula_length: 1005, shape: 'g' });
  assert.deepStrictEqual([
    de.document.getElementById('autoRunLength').value,
    de.document.getElementById('autoLegB').value,
    de.document.getElementById('autoLegC').value,
    de.document.getElementById('autoPeninsulaLength').value
  ], ['254.5', '260.5', '260.5', '100.5']);
  assert.strictEqual(de.__kcsAppTest.formatLengthMm(2545), '254,5 cm',
    'visible text should remain locale-aware while number values stay invariant');
});

test('the original Base blind card is visible but selects a planner-owned corner instead of dragging', () => {
  const fresh = bootFreshSandbox('en-US');
  const blindCard = {
    key: 'base_blind_1270', name: 'Blind corner base cabinet',
    category: 'Base', front: 'blind', wmm: 1270, hmm: 880, dmm: 619,
    unit: 'cm', ufactor: 10, udec: 1
  };
  fresh.CM.load([blindCard]);
  const recipe = {
    schema_id: 'kcs.auto_layout_recipe', recipe_version: 2, name: 'Blind selection',
    runs: [{ id: 'A', kind: 'wall', clear_length_mm: 1270,
      levels: { base: { module_ids_start_to_end: ['BC1'] } } }],
    modules: [{ id: 'BC1', run_id: 'A', level: 'base',
      kind: 'blind_corner', front: 'blind', handedness: 'left',
      width_mm: 1270, height_mm: 880, depth_mm: 619, drawers: 0, shelves: 1 }],
    build_settings: { resolved_dimensions: { base_height_mm: 880,
      plinth_height_mm: 80, tall_height_mm: 2000, cabinet_depth_mm: 619,
      wall_cabinet_height_mm: 800, wall_cabinet_depth_mm: 389 } }
  };
  fresh.CM.loadAutoForEdit({ recipe, run_length: 1270, shape: 'straight' });
  ['dmInspWidth', 'dmInspHeight', 'dmInspDepth'].forEach((id) => {
    fresh.document.getElementById(id).parentNode = makeEl('label');
  });
  fresh.__kcsAppTest.dmRenderCatalogRail();
  const rail = fresh.document.getElementById('autoCatalogList');
  const item = rail.childNodes.filter((node) =>
    String(node.className || '').includes('structural-product')).pop();
  assert.ok(item, 'the original blind Base family is absent from the rail');
  assert.strictEqual(item.draggable, false,
    'a structural blind corner can still be dragged in as normal storage');
  item.fire('click');
  assert.deepStrictEqual(Array.from(fresh.__kcsAppTest.selection()), ['BC1']);
});

test('profiled drawer-over-door Base blinds remain exact draggable products', () => {
  const fresh = bootFreshSandbox('en-US');
  const api = fresh.__kcsAppTest;
  function card(profile, shelves, nested) {
    const productData = {
      blind_profile: profile,
      blind_door_width: 600,
      system_depth_mm: 600,
      body_depth_mm: 665,
      rail_depth_mm: 675,
      clearance_width_mm: 75,
      shelf_width_mm: 1229,
      shelf_depth_mm: 575
    };
    const result = {
      key: shelves ? 'base_blind_1275_drawer_door_shelf' :
        'base_blind_1275_drawer_door_pullout',
      name: shelves ? 'Blind corner · drawer, door and shelf' :
        'Blind corner · drawer, door and pull-out',
      category: 'Base', front: 'blind',
      wmm: 1275, hmm: 880, dmm: 675,
      drawers: 1, shelves,
      unit: 'cm', ufactor: 10, udec: 1
    };
    if (nested) result.opts = productData;
    else Object.assign(result, productData);
    return result;
  }
  const cards = [
    card('base_blind_drawer_door_shelf_1275_v1', 1, false),
    card('base_blind_drawer_door_pullout_1275_v1', 0, true)
  ];
  fresh.CM.load(cards);

  function assertProductSpec(spec, product, shelves) {
    const data = product.opts || product;
    assert.deepStrictEqual([
      spec.category, spec.front, spec.width, spec.height, spec.depth,
      spec.drawers, spec.shelves, spec.plinth_h,
      spec.blind_door_width, spec.system_depth, spec.body_depth,
      spec.rail_depth, spec.clearance_width, spec.shelf_width,
      spec.shelf_depth, spec.blind_profile, spec.product_model
    ], [
      'Base', 'blind', 1275, 880, 675, 1, shelves, 80,
      600, 600, 665, 675, 75, 1229, 575,
      data.blind_profile, data.product_model
    ]);
  }

  const host = configuratorHostRecipe('base').recipe;
  host.build_settings.resolved_dimensions.base_height_mm = 910;
  host.build_settings.resolved_dimensions.cabinet_depth_mm = 710;
  cards.forEach((product, index) => {
    assert.strictEqual(Object.prototype.hasOwnProperty.call(
      product.opts || product, 'product_model'), false,
      'the neutral catalog profile unexpectedly depends on product_model');
    assert.strictEqual(api.dmCardIsExplicitBaseBlindProduct(product), true);
    assert.strictEqual(api.dmCardIsStructuralBlind(product), false,
      product.blind_profile || product.opts.blind_profile);
    assert.strictEqual(api.dmCardIsListed(product), true);
    assert.strictEqual(api.dmCardIsDroppable(product), true);
    const entry = api.dmModuleFromCard(host, product);
    const data = product.opts || product;
    assert.deepStrictEqual([
      entry.kind, entry.level, entry.front,
      entry.width_mm, entry.height_mm, entry.depth_mm,
      entry.drawers, entry.shelves,
      entry.blind_profile, entry.product_model,
      entry.blind_door_width_mm, entry.system_depth_mm,
      entry.body_depth_mm, entry.rail_depth_mm,
      entry.clearance_width_mm, entry.shelf_width_mm, entry.shelf_depth_mm
    ], [
      'blind_corner', 'base', 'blind', 1275, 880, 675, 1, index ? 0 : 1,
      data.blind_profile, data.product_model, 600, 600, 665, 675, 75, 1229, 575
    ]);

    fresh.CM.previewCard(product);
    assertProductSpec(api.catalogPreviewState().spec, product, index ? 0 : 1);
    assert.ok(api.frontLabel(product).includes('top drawer + lower door'));
    const dimensionsCopy = api.dimsLine(product);
    assert.ok(dimensionsCopy.includes('67.5') && dimensionsCopy.includes('60'));
    assert.ok(dimensionsCopy.includes('KCS control/rear-rail depth'));
    assert.ok(dimensionsCopy.includes('access-module depth'));
    assert.ok(!dimensionsCopy.includes('system depth') &&
      !dimensionsCopy.includes('installed envelope'));
    const silhouette = api.cardSilhouette(product);
    assert.ok(silhouette.includes('data-front-rows-mm="200,600"'),
      'the 200/600 access-front seam is absent for ' + data.blind_profile);
    assert.ok(silhouette.includes('data-filler-gap-mm="50"'),
      'the inherited 50 mm corner-filler clearance is absent for ' + data.blind_profile);
    assert.ok(silhouette.includes('data-filler-board-mm="70"'),
      'the inherited 70 mm filler face is absent for ' + data.blind_profile);
    assert.ok(silhouette.includes('data-fitting-clearance-mm="5"'),
      'the 5 mm fitting tolerance is absent for ' + data.blind_profile);

    // Catalog Edit uses the shared Custom form. The product envelope is fixed,
    // but handing remains live and travels in the options payload.
    api.loadCardIntoBuilder(product);
    assert.deepStrictEqual([
      fresh.document.getElementById('cType').value,
      fresh.document.getElementById('cFront').value,
      fresh.document.getElementById('cW').value,
      fresh.document.getElementById('cH').value,
      fresh.document.getElementById('cDcarc').value,
      fresh.document.getElementById('cPlinth').value
    ], ['Base', 'blind', 60, 80, 67.5, 8]);
    ['cW', 'cH', 'cDcarc', 'cPlinth'].forEach((id) =>
      assert.strictEqual(fresh.document.getElementById(id).readOnly, true,
        id + ' is not locked for ' + data.blind_profile));
    assert.strictEqual(fresh.document.getElementById('cDLabel').textContent,
      'KCS control/rear-rail depth');
    const baseBlindBreakdown = fresh.document.getElementById('builderSizeBreakdown').textContent;
    assert.ok(baseBlindBreakdown.includes('access-module depth'));
    assert.ok(baseBlindBreakdown.includes('KCS control/rear-rail depth'));
    assert.ok(!baseBlindBreakdown.includes('system depth'));
    if (index === 0) {
      const fixedDepthField = fresh.document.getElementById('cDcarc');
      const fixedDepthMin = fixedDepthField.min;
      const fixedDepthMax = fixedDepthField.max;
      // Bypass the generic HTML range message so this assertion reaches the
      // fixed-profile validation copy itself.
      fixedDepthField.min = '';
      fixedDepthField.max = '';
      fixedDepthField.value = '67';
      assert.strictEqual(api.validateBuilder(false), false);
      const validationCopy = fresh.document.getElementById('builderValidation').textContent;
      assert.ok(validationCopy.includes('access-module depth'));
      assert.ok(validationCopy.includes('KCS control/rear-rail depth'));
      assert.ok(!validationCopy.includes('system depth') &&
        !validationCopy.includes('installed envelope'));
      fixedDepthField.min = fixedDepthMin;
      fixedDepthField.max = fixedDepthMax;
      fixedDepthField.value = '67.5';
      assert.strictEqual(api.validateBuilder(false), true);
    }
    assert.strictEqual(fresh.document.getElementById('optHinge').disabled, false,
      'fixed product unexpectedly locked its reversible hinge');
    assert.strictEqual(api.customBlindIdentity().baseProfile, data.blind_profile);
    assertProductSpec(api.buildCustomSpec(), product, index ? 0 : 1);
    fresh.document.getElementById('optHinge').value = 'right';
    api.scheduleCustomPreview();
    assertProductSpec(api.catalogPreviewState().spec, product, index ? 0 : 1);
    const beforeBuild = fresh.__bridgeCalls.length;
    fresh.document.getElementById('cCreate').fire('click');
    const buildCall = fresh.__bridgeCalls.slice(beforeBuild)
      .filter((call) => call[0] === 'build').pop();
    assert.ok(buildCall, 'Catalog Edit did not dispatch cm_build');
    assertProductSpec(JSON.parse(buildCall[1]), product, index ? 0 : 1);
    assert.strictEqual(JSON.parse(buildCall[5]).hinge, 'right');

    // A stamped placed cabinet uses the same identity carrier for both Update
    // selected and Create as new.
    const placed = Object.assign({
      category: 'Base', front: 'blind', width: 1275, height: 880, depth: 675,
      plinth_h: 80, drawers: 1, shelves: index ? 0 : 1,
      hinge: 'left', doors: 'auto', front_thickness: 19
    }, {
      blind_profile: data.blind_profile,
      product_model: data.product_model,
      blind_door_width: 600, system_depth: 600, body_depth: 665,
      rail_depth: 675, clearance_width: 75,
      shelf_width: 1229, shelf_depth: 575
    });
    fresh.CM.loadForEdit(placed, 1);
    assertProductSpec(api.buildCustomSpec(), product, index ? 0 : 1);
    const beforeUpdate = fresh.__bridgeCalls.length;
    fresh.document.getElementById('cUpdate').fire('click');
    const updateCall = fresh.__bridgeCalls.slice(beforeUpdate)
      .filter((call) => call[0] === 'update').pop();
    assert.ok(updateCall, 'placed-selection Edit did not dispatch cm_update');
    assertProductSpec(JSON.parse(updateCall[1]), product, index ? 0 : 1);

    // Free Design builds its placement with the shared scene module first;
    // app.js then restores this fixed product's catalog envelope before either
    // the drag ghost or the actual drop is used.
    const freeEntry = fresh.KCSFreeform.placementFromCard({
      schema_id: 'kcs.freeform_scene', scene_version: 1,
      build_settings: { resolved_dimensions: {
        base_height_mm: 910, cabinet_depth_mm: 710,
        wall_cabinet_height_mm: 800, wall_cabinet_depth_mm: 389
      } },
      runs: [], placements: [], joins: []
    }, product, 'F' + (index + 1));
    api.dmPreserveExplicitBaseBlindProductEnvelope(freeEntry, product);
    assert.deepStrictEqual([
      freeEntry.kind, freeEntry.width_mm, freeEntry.height_mm, freeEntry.depth_mm,
      freeEntry.drawers, freeEntry.shelves, freeEntry.blind_profile
    ], ['blind_corner', 1275, 880, 675, 1, index ? 0 : 1, data.blind_profile]);
  });

  // Catalog replacement used to bypass the drag/drop envelope repair and
  // inherit the active band's 910 x 710 defaults. Exercise the real Free
  // Design transaction with the neutral (no product_model) shelf card.
  const hostileSource = configuratorHostRecipe('base').recipe;
  hostileSource.runs[0].clear_length_mm = 2550;
  hostileSource.runs[0].levels.base.cabinet_depth_mm = 710;
  hostileSource.build_settings.resolved_dimensions.base_height_mm = 910;
  hostileSource.build_settings.resolved_dimensions.cabinet_depth_mm = 710;
  let replacementScene = fresh.KCSFreeform.sceneFromRecipe(hostileSource);
  const hostileHost = fresh.KCSFreeform.placementFromCard(replacementScene, {
    category: 'Base', front: 'door', wmm: 1275, hmm: 880, dmm: 675,
    drawers: 0, shelves: 1
  }, 'F-replace');
  assert.deepStrictEqual([hostileHost.height_mm, hostileHost.depth_mm], [910, 710],
    'the hostile fixture no longer exercises Free Design band defaults');
  replacementScene = fresh.KCSFreeform.insert(
    replacementScene, hostileHost, 'A', 0
  );
  assert.ok(replacementScene);
  ['dmInspWidth', 'dmInspHeight', 'dmInspDepth'].forEach((id) => {
    fresh.document.getElementById(id).parentNode = makeEl('label');
  });
  assert.strictEqual(fresh.CM.loadAutoForEdit({ recipe: replacementScene }), true);
  assert.strictEqual(api.dmApplyCatalogReplacement(
    'F-replace', cards[0], 'Replacing with neutral blind product'
  ), true);
  const replaced = api.dmLoadedRecipe().placements.find(
    (entry) => entry.id === 'F-replace'
  );
  assert.deepStrictEqual([
    replaced.kind, replaced.width_mm, replaced.height_mm, replaced.depth_mm,
    replaced.drawers, replaced.shelves, replaced.blind_profile
  ], [
    'blind_corner', 1275, 880, 675, 1, 1,
    'base_blind_drawer_door_shelf_1275_v1'
  ]);
  assert.strictEqual(Object.prototype.hasOwnProperty.call(replaced, 'product_model'), false,
    'Free Design replacement invented a product_model for a neutral card');

  // Recommendation acceptance is a separate placementFromCard consumer. It
  // must cross the same app-owned boundary before the scene insert.
  const recommendationScene = fresh.KCSFreeform.sceneFromRecipe(hostileSource);
  assert.strictEqual(fresh.CM.loadAutoForEdit({ recipe: recommendationScene }), true);
  api.ffAcceptGuide({
    run_id: 'A', level: 'base', position_mm: 0, width_mm: 1275
  }, cards[1]);
  const accepted = api.dmLoadedRecipe().placements[0];
  assert.deepStrictEqual([
    accepted.width_mm, accepted.height_mm, accepted.depth_mm,
    accepted.blind_profile, accepted.shelves
  ], [
    1275, 880, 675, 'base_blind_drawer_door_pullout_1275_v1', 0
  ]);
  assert.strictEqual(Object.prototype.hasOwnProperty.call(accepted, 'product_model'), false);

  assert.strictEqual(
    (SOURCE.match(/KCSFreeform\.placementFromCard\s*\(/g) || []).length, 1,
    'an app.js Free Design placement path bypasses dmFreeformPlacementFromCard'
  );

  api.dmRenderCatalogRail();
  const items = fresh.document.getElementById('autoCatalogList').childNodes
    .filter((node) => String(node.className || '').indexOf('dm-rail-item') >= 0);
  assert.ok(items.length >= 2, 'both explicit blind products must stay in the rail');
  items.forEach((item) => {
    assert.strictEqual(item.draggable, true);
    assert.ok(!String(item.className || '').includes('structural-product'));
  });
  assert.ok(!api.cardSilhouette({
    category: 'Base', front: 'blind', wmm: 1270, hmm: 880, dmm: 619
  }).includes('data-front-rows-mm="200,600"'),
  'the generic planner-owned blind was given the drawer-over-door seam');
});

test('300 and 400 mm wall blind cards are equal structural Configurator variants', () => {
  const fresh = bootFreshSandbox('en-US');
  const api = fresh.__kcsAppTest;
  function wallBlindCard(doorWidth) {
    return {
      key: doorWidth === 300 ? 'wall_blind_300' : 'wall_me3002',
      name: 'Wall blind corner · ' + doorWidth + ' mm door',
      category: 'Wall', front: 'blind', wall: true,
      wmm: 875, hmm: 800, dmm: 389,
      blind_profile: 'wall_blind_corner_875_v2',
      product_model: '875 mm Wall Blind-Corner Assembly',
      blind_door_width: doorWidth,
      cover_panel_fixed_cut_width_mm: 800 - doorWidth - 2,
      unit: 'cm', ufactor: 10, udec: 1
    };
  }
  const narrow = wallBlindCard(300);
  const standard = wallBlindCard(400);
  fresh.CM.load([narrow, standard]);
  [narrow, standard].forEach((card) => {
    assert.strictEqual(api.dmCardIsStructuralBlind(card), true,
      card.blind_door_width + ' mm wall blind was not recognized as structural');
    assert.strictEqual(api.dmCardIsListed(card), true,
      card.blind_door_width + ' mm wall blind is absent from the Configurator catalog');
    assert.strictEqual(api.dmCardIsDroppable(card), false,
      card.blind_door_width + ' mm wall blind can be detached from its planner-owned join');
  });

  const recipe = structuralWallBlindRecipe();
  const corner = configuratorModule(recipe, 'C1W');
  Object.assign(corner, {
    handedness: 'right', product_model: '875 mm Wall Blind-Corner Assembly',
    blind_door_width_mm: 400, system_depth_mm: 370, frame_width_mm: 800,
    corner_setback_mm: 75, cover_panel_stock_width_mm: 620,
    cover_panel_fixed_width_mm: 398, filler_depth_mm: 85,
    fitting_clearance_mm: 1
  });
  ['dmInspWidth', 'dmInspHeight', 'dmInspDepth'].forEach((id) => {
    fresh.document.getElementById(id).parentNode = makeEl('label');
  });
  assert.strictEqual(fresh.CM.loadAutoForEdit({ recipe, shape: 'l' }), true);
  api.dmRenderCatalogRail();
  const structuralItems = fresh.document.getElementById('autoCatalogList').childNodes
    .filter((node) => String(node.className || '').includes('structural-product') &&
      String(node.title || '').includes('structural wall corner'));
  assert.ok(structuralItems.length >= 2,
    'the Configurator did not expose both wall blind door variants');
  const structuralCopy = structuralItems.map((item) => item.childNodes
    .map((node) => String(node.textContent || '')).join(' ')).join(' ');
  assert.ok(structuralCopy.includes('30') && structuralCopy.includes('40'),
    'the wall blind rail did not distinguish the 300 and 400 mm door variants');
  structuralItems.forEach((item) => assert.strictEqual(item.draggable, false));

  api.dmSelectOnly('C1W');
  assert.strictEqual(api.dmUseStructuralBlindCard(narrow), true);
  assert.deepStrictEqual([
    corner.blind_door_width_mm, corner.cover_panel_fixed_width_mm,
    corner.width_mm, corner.height_mm, corner.depth_mm,
    corner.corner_projection_mm, corner.handedness, corner.run_id
  ], [300, 498, 875, 800, 389, 475, 'right', 'A']);
  assert.deepStrictEqual(JSON.parse(JSON.stringify(api.historyDepths())),
    { undo: 1, redo: 0 }, 'switching to the 300 mm variant was not undoable');

  assert.strictEqual(api.dmUseStructuralBlindCard(standard), true);
  assert.deepStrictEqual([
    corner.blind_door_width_mm, corner.cover_panel_fixed_width_mm,
    corner.width_mm, corner.depth_mm, corner.corner_projection_mm,
    corner.handedness, corner.run_id
  ], [400, 398, 875, 389, 475, 'right', 'A']);
  assert.deepStrictEqual(JSON.parse(JSON.stringify(api.historyDepths())),
    { undo: 2, redo: 0 }, 'switching back to the 400 mm variant was not undoable');
  assert.strictEqual(api.dmUseStructuralBlindCard(standard), true);
  assert.deepStrictEqual(JSON.parse(JSON.stringify(api.historyDepths())),
    { undo: 2, redo: 0 }, 're-selecting the active wall blind variant added false history');
});

test('keyboard activation replaces with ordinary and accessory catalog cards', () => {
  function replaceByKeyboard(card, expectedFront, expectedKind) {
    const fresh = bootFreshSandbox('en-US');
    const api = fresh.__kcsAppTest;
    fresh.CM.load([card]);
    const host = configuratorHostRecipe('base');
    ['dmInspWidth', 'dmInspHeight', 'dmInspDepth'].forEach((id) => {
      fresh.document.getElementById(id).parentNode = makeEl('label');
    });
    assert.strictEqual(fresh.CM.loadAutoForEdit({
      recipe: host.recipe, run_length: 1200, shape: 'straight'
    }), true);
    api.dmSetReplaceMode(host.targetId);
    const rail = fresh.document.getElementById('autoCatalogList');
    const items = rail.childNodes.filter((node) =>
      String(node.className || '').indexOf('dm-rail-item') >= 0);
    const item = items[items.length - 1];
    assert.ok(item, 'the replacement card was not rendered in the Configurator rail');
    assert.strictEqual(item.getAttribute('role'), 'button');
    assert.strictEqual(item.getAttribute('tabindex'), '0');
    assert.ok(item._listeners && item._listeners.keydown,
      'the replacement card has no keyboard activation listener');
    item.fire('keydown', { key: 'Enter' });
    const replaced = configuratorModule(api.dmLoadedRecipe(), host.targetId);
    assert.strictEqual(replaced.front, expectedFront);
    assert.strictEqual(replaced.kind, expectedKind);
  }

  replaceByKeyboard({
    key: 'base_drawers_keyboard', name: 'Keyboard drawers', category: 'Base',
    front: 'drawers', wmm: 600, hmm: 880, dmm: 619,
    drawers: 3, shelves: 0, unit: 'cm', ufactor: 10, udec: 1
  }, 'drawers', 'storage');
  replaceByKeyboard({
    key: 'washing_machine_keyboard', name: 'Keyboard washing machine',
    category: 'Accessories', front: 'freestanding_washing_machine_600',
    wmm: 600, hmm: 850, dmm: 659, drawers: 0, shelves: 0,
    unit: 'cm', ufactor: 10, udec: 1
  }, 'freestanding_washing_machine_600', 'laundry');
});

test('native replacement handoff uses the Catalog grid when the retired rail is absent', () => {
  const fresh = bootFreshSandbox('en-US');
  const api = fresh.__kcsAppTest;
  const retiredIds = new Set([
    'autoAddModule', 'autoCatalogCount', 'autoCatalogFilter', 'autoCatalogList',
    'autoDetailed3dEnabled', 'autoDetailed3dLive', 'autoDetailed3dStatus',
    'autoFinishMini', 'autoFlipRoomSide', 'autoModuleCount', 'autoModuleList',
    'autoPlanSketch', 'autoPreviewControls', 'autoPreviewOpacity',
    'autoPreviewOpacityLabel', 'autoRefreshDetailed3d', 'autoViewportPreview',
    'dmDeleteBtn', 'dmInspDepth', 'dmInspHeight', 'dmInspWidth', 'dmMenu',
    'dmRail', 'dmRailResizer', 'dmRailToggle', 'dmSelectionInfo', 'islandLamps'
  ]);
  const realGetElementById = fresh.document.getElementById.bind(fresh.document);
  // app_load_test deliberately gives every id a stub for legacy coverage. This
  // scenario models the current dialog contract, where the retired rail nodes
  // genuinely do not exist.
  fresh.document.getElementById = (id) =>
    retiredIds.has(id) ? null : realGetElementById(id);

  fresh.CM.load([{
    key: 'native_grid_drawers', name: 'Native grid drawers', category: 'Base',
    front: 'drawers', wmm: 600, hmm: 880, dmm: 619,
    drawers: 3, shelves: 0, unit: 'cm', ufactor: 10, udec: 1
  }]);
  const host = configuratorHostRecipe('base');
  assert.strictEqual(fresh.CM.loadAutoForEdit({ recipe: host.recipe }), true);

  api.dmSetReplaceMode(host.targetId);
  assert.strictEqual(api.workflow(), 'catalog',
    'a native replacement request did not open the live Catalog chooser');
  const grid = fresh.document.getElementById('grid');
  const banner = (grid.childNodes || []).find((node) =>
    String(node.className || '').includes('catalog-replacement-banner'));
  assert.ok(banner, 'Catalog replacement mode has no persistent instruction banner');
  const card = (grid.childNodes || []).find((node) =>
    String(node.className || '') === 'card');
  assert.ok(card, 'Catalog replacement mode did not render an eligible card');
  card.fire('click');

  assert.strictEqual(configuratorModule(api.dmLoadedRecipe(), host.targetId).front,
    'drawers', 'clicking a Catalog card did not replace the selected cabinet');
  assert.strictEqual(api.workflow(), 'auto',
    'a completed replacement did not return to native Settings');
  assert.strictEqual(api.transientManipulationState().replaceTarget, null,
    'completed Catalog replacement left its target armed');
});

test('native replacement handoff keeps the Free Design scene transaction', () => {
  const fresh = bootFreshSandbox('en-US');
  const api = fresh.__kcsAppTest;
  const retiredIds = new Set([
    'autoAddModule', 'autoCatalogCount', 'autoCatalogFilter', 'autoCatalogList',
    'autoDetailed3dEnabled', 'autoDetailed3dLive', 'autoDetailed3dStatus',
    'autoFinishMini', 'autoFlipRoomSide', 'autoModuleCount', 'autoModuleList',
    'autoPlanSketch', 'autoPreviewControls', 'autoPreviewOpacity',
    'autoPreviewOpacityLabel', 'autoRefreshDetailed3d', 'autoViewportPreview',
    'dmDeleteBtn', 'dmInspDepth', 'dmInspHeight', 'dmInspWidth', 'dmMenu',
    'dmRail', 'dmRailResizer', 'dmRailToggle', 'dmSelectionInfo', 'islandLamps'
  ]);
  const realGetElementById = fresh.document.getElementById.bind(fresh.document);
  fresh.document.getElementById = (id) =>
    retiredIds.has(id) ? null : realGetElementById(id);

  fresh.CM.load([{
    key: 'native_freeform_drawers', name: 'Free Design drawers', category: 'Base',
    front: 'drawers', wmm: 600, hmm: 880, dmm: 619,
    drawers: 3, shelves: 0, unit: 'cm', ufactor: 10, udec: 1
  }]);
  const source = configuratorHostRecipe('base').recipe;
  let scene = fresh.KCSFreeform.sceneFromRecipe(source);
  const host = fresh.KCSFreeform.placementFromCard(scene, {
    category: 'Base', front: 'door', wmm: 600, hmm: 880, dmm: 619,
    drawers: 0, shelves: 1
  }, 'F1');
  scene = fresh.KCSFreeform.insert(scene, host, 'A', 0);
  assert.ok(scene);
  assert.strictEqual(fresh.CM.loadAutoForEdit({ recipe: scene }), true);

  api.dmSetReplaceMode('F1');
  assert.strictEqual(api.workflow(), 'catalog');
  const card = (fresh.document.getElementById('grid').childNodes || []).find((node) =>
    String(node.className || '') === 'card');
  assert.ok(card, 'Free Design replacement did not render an eligible Catalog card');
  card.fire('click');

  const replaced = api.dmLoadedRecipe().placements.find((entry) => entry.id === 'F1');
  assert.strictEqual(replaced.front, 'drawers',
    'the live Catalog chooser routed a Free Design replacement through Auto logic');
  assert.strictEqual(api.workflow(), 'auto');
});

test('U-layout refrigerator replacement extends the run and keeps the appliance reservation valid', () => {
  const fresh = bootFreshSandbox('en-US');
  const api = fresh.__kcsAppTest;
  const recipe = {
    schema_id: 'kcs.auto_layout_recipe', recipe_version: 2, name: 'Fridge replacement diagnostic',
    display_label: 'u', joins: [],
    runs: [
      { id: 'A', kind: 'wall', clear_length_mm: 2600,
        origin_mm: [0, 0], direction: [0, 1], room_facing_normal: [1, 0],
        levels: {
          base: { cabinet_depth_mm: 619, module_ids_start_to_end: ['A1', 'A2', 'A3', 'AF', 'F1'] },
          wall: { cabinet_depth_mm: 389, mount_height_mm: 1500, spans_mm: [[0, 2000]],
            module_ids_start_to_end: ['AW1', 'AW2', 'AW3', 'AW4'] }
        } },
      { id: 'B', kind: 'wall', clear_length_mm: 3000,
        origin_mm: [2000, 0], direction: [1, 0], room_facing_normal: [0, -1],
        levels: {
          base: { cabinet_depth_mm: 619, module_ids_start_to_end: ['B1', 'B2', 'B3', 'BG'] },
          wall: { cabinet_depth_mm: 389, mount_height_mm: 1500, spans_mm: [[0, 3000]],
            module_ids_start_to_end: ['BW1', 'BW2', 'BW3'] }
        } },
      { id: 'C', kind: 'wall', clear_length_mm: 2600,
        origin_mm: [5000, 0], direction: [0, 1], room_facing_normal: [1, 0],
        levels: {
          base: { cabinet_depth_mm: 619, module_ids_start_to_end: ['C1', 'C2', 'C3', 'C4'] },
          wall: { cabinet_depth_mm: 389, mount_height_mm: 1500, spans_mm: [[0, 2600]],
            module_ids_start_to_end: ['CW1', 'CW2', 'CW3'] }
        } }
    ],
    modules: [
      { id: 'A1', run_id: 'A', level: 'base', kind: 'storage', front: 'door', width_mm: 300, height_mm: 880, depth_mm: 619 },
      { id: 'A2', run_id: 'A', level: 'base', kind: 'storage', front: 'door', width_mm: 400, height_mm: 880, depth_mm: 619 },
      { id: 'A3', run_id: 'A', level: 'base', kind: 'storage', front: 'door', width_mm: 1270, height_mm: 880, depth_mm: 619 },
      { id: 'AF', run_id: 'A', level: 'base', kind: 'filler', front: 'open', width_mm: 30, height_mm: 880, depth_mm: 619 },
      { id: 'F1', run_id: 'A', level: 'tall', occupies_levels: ['base', 'wall'],
        kind: 'refrigeration', front: 'fridge_freezer', width_mm: 600,
        height_mm: 2080, depth_mm: 619, drawers: 0, shelves: 0 },
      { id: 'AW1', run_id: 'A', level: 'wall', kind: 'storage', front: 'door', width_mm: 600, height_mm: 800, depth_mm: 389 },
      { id: 'AW2', run_id: 'A', level: 'wall', kind: 'storage', front: 'door', width_mm: 600, height_mm: 800, depth_mm: 389 },
      { id: 'AW3', run_id: 'A', level: 'wall', kind: 'storage', front: 'door', width_mm: 600, height_mm: 800, depth_mm: 389 },
      { id: 'AW4', run_id: 'A', level: 'wall', kind: 'storage', front: 'door', width_mm: 200, height_mm: 800, depth_mm: 389 },
      { id: 'B1', run_id: 'B', level: 'base', kind: 'storage', front: 'door', width_mm: 1000, height_mm: 880, depth_mm: 619 },
      { id: 'B2', run_id: 'B', level: 'base', kind: 'storage', front: 'door', width_mm: 600, height_mm: 880, depth_mm: 619 },
      { id: 'B3', run_id: 'B', level: 'base', kind: 'storage', front: 'door', width_mm: 600, height_mm: 880, depth_mm: 619 },
      { id: 'BG', run_id: 'B', level: 'base', kind: 'filler', front: 'open', width_mm: 800, height_mm: 880, depth_mm: 619 },
      { id: 'BW1', run_id: 'B', level: 'wall', kind: 'storage', front: 'door', width_mm: 1000, height_mm: 800, depth_mm: 389 },
      { id: 'BW2', run_id: 'B', level: 'wall', kind: 'storage', front: 'door', width_mm: 1000, height_mm: 800, depth_mm: 389 },
      { id: 'BW3', run_id: 'B', level: 'wall', kind: 'storage', front: 'door', width_mm: 1000, height_mm: 800, depth_mm: 389 },
      { id: 'C1', run_id: 'C', level: 'base', kind: 'storage', front: 'door', width_mm: 1000, height_mm: 880, depth_mm: 619 },
      { id: 'C2', run_id: 'C', level: 'base', kind: 'storage', front: 'door', width_mm: 600, height_mm: 880, depth_mm: 619 },
      { id: 'C3', run_id: 'C', level: 'base', kind: 'storage', front: 'door', width_mm: 400, height_mm: 880, depth_mm: 619 },
      { id: 'C4', run_id: 'C', level: 'base', kind: 'oven', front: 'oven_housing', width_mm: 600, height_mm: 880, depth_mm: 619 },
      { id: 'CW1', run_id: 'C', level: 'wall', kind: 'storage', front: 'door', width_mm: 1000, height_mm: 800, depth_mm: 389 },
      { id: 'CW2', run_id: 'C', level: 'wall', kind: 'storage', front: 'door', width_mm: 1000, height_mm: 800, depth_mm: 389 },
      { id: 'CW3', run_id: 'C', level: 'wall', kind: 'storage', front: 'door', width_mm: 600, height_mm: 800, depth_mm: 389 }
    ],
    build_settings: { resolved_dimensions: { base_height_mm: 880, tall_height_mm: 2280,
      cabinet_depth_mm: 619, wall_cabinet_height_mm: 800, wall_cabinet_depth_mm: 389 } }
  };
  fresh.CM.load([{ key: 'top_freezer', name: 'Top freezer', category: 'Accessories',
    front: 'freestanding_fridge_top_freezer_700', wmm: 700, hmm: 1845, dmm: 725,
    drawers: 0, shelves: 0, unit: 'cm', ufactor: 10, udec: 1 }]);
  const loaded = fresh.CM.loadAutoForEdit({ recipe });
  assert.strictEqual(loaded, true);
  const activeRecipe = api.dmLoadedRecipe();
  ['dmInspWidth', 'dmInspHeight', 'dmInspDepth'].forEach((id) => {
    fresh.document.getElementById(id).parentNode = makeEl('label');
  });
  api.dmSelectOnly('F1');
  assert.strictEqual(fresh.document.getElementById('dmInspReplace').disabled, false,
    'a tall refrigerator in a U layout must expose replacement');
  api.dmSetReplaceMode('F1', 'refrigeration');
  const rail = fresh.document.getElementById('autoCatalogList');
  const cards = rail.childNodes.filter((node) => String(node.className || '').split(' ').includes('dm-rail-item'));
  const cardText = (node) => (node.childNodes || []).map((child) => child.textContent || '').join(' ');
  const card = cards.filter((node) => /top-freezer/i.test(cardText(node)))[0] || cards[cards.length - 1];
  assert.ok(card && /top-freezer/i.test(cardText(card)),
    'wrong refrigerator cards rendered: ' + cards.map(cardText).join(' | '));
  assert.ok(card, 'the replacement refrigerator was not rendered in the Configurator rail');
  card.fire('click');
  assert.strictEqual(fresh.document.getElementById('dmExtendExtension').textContent, '+20 cm');
  assert.strictEqual(typeof fresh.document.getElementById('dmExtendYes').onclick, 'function',
    'a wider replacement should offer to extend the U run');
  fresh.document.getElementById('dmExtendYes').onclick();
  const replaced = activeRecipe.modules.find((entry) => entry.id === 'F1');
  assert.strictEqual(replaced.front, 'freestanding_fridge_top_freezer_700');
  assert.strictEqual(replaced.width_mm, 800,
    'the top-freezer replacement must include its 50 mm planning gap on each side');
  assert.strictEqual(replaced.height_mm, 1845);
  assert.strictEqual(replaced.depth_mm, 725);
  assert.strictEqual(activeRecipe.runs[0].clear_length_mm, 2800);
  const reservation = api.dmTallIntervals(activeRecipe, activeRecipe.runs[0])[0].interval_mm;
  activeRecipe.runs[0].levels.wall.spans_mm.forEach((span) => {
    const overlap = Math.min(span[1], reservation[1]) - Math.max(span[0], reservation[0]);
    assert.ok(overlap <= 0.5, 'the U wall span crossed the replacement refrigerator');
  });
  assert.strictEqual(api.transientManipulationState().replaceTarget, null,
    'replacement mode should close after the fridge swap');
});

test('the main refrigerator selector stays changeable for edited L and U layouts', () => {
  function recipeFor(shape) {
    const runs = [
      { id: 'A', source_run_id: 'A', kind: 'wall', clear_length_mm: 2400,
        levels: { base: { module_ids_start_to_end: ['F1', 'A-gap'] } } },
      { id: 'B', source_run_id: 'B', kind: 'wall', clear_length_mm: 2600,
        levels: { base: { module_ids_start_to_end: ['B-gap'] } } }
    ];
    if (shape === 'u') runs.push({ id: 'C', source_run_id: 'C', kind: 'wall', clear_length_mm: 2400,
      levels: { base: { module_ids_start_to_end: ['C-gap'] } } });
    const modules = [
      { id: 'F1', run_id: 'A', level: 'tall', occupies_levels: ['base', 'wall'],
        kind: 'refrigeration', front: 'fridge_freezer', width_mm: 600,
        height_mm: 2280, depth_mm: 619, drawers: 0, shelves: 0 },
      { id: 'A-gap', run_id: 'A', level: 'base', kind: 'filler', front: 'open',
        width_mm: 1800, height_mm: 880, depth_mm: 619, drawers: 0, shelves: 0 },
      { id: 'B-gap', run_id: 'B', level: 'base', kind: 'filler', front: 'open',
        width_mm: 2600, height_mm: 880, depth_mm: 619, drawers: 0, shelves: 0 }
    ];
    if (shape === 'u') modules.push({ id: 'C-gap', run_id: 'C', level: 'base', kind: 'filler', front: 'open',
      width_mm: 2400, height_mm: 880, depth_mm: 619, drawers: 0, shelves: 0 });
    return {
      schema_id: 'kcs.auto_layout_recipe', recipe_version: 2,
      display_label: shape, runs, modules,
      build_settings: { resolved_dimensions: { base_height_mm: 880, tall_height_mm: 2280,
        cabinet_depth_mm: 619, wall_cabinet_height_mm: 800, wall_cabinet_depth_mm: 389 } }
    };
  }

  ['l', 'u'].forEach((shape) => {
    const fresh = bootFreshSandbox('en-US');
    const calls = [];
    fresh.CM.load([{ key: 'base_600', name: 'Base 600', category: 'Base', front: 'door',
      wmm: 600, hmm: 880, dmm: 619, unit: 'cm', ufactor: 10, udec: 1 }]);
    fresh.confirm = () => true;
    fresh.setTimeout = (fn) => { fn(); return 1; };
    fresh.sketchup = { cm_plan_auto_layout(...args) { calls.push(args); } };
    assert.strictEqual(fresh.CM.loadAutoForEdit({ recipe: recipeFor(shape) }), true);

    const model = fresh.document.getElementById('autoFridgeModel');
    assert.strictEqual(model.disabled, false,
      shape.toUpperCase() + ' layouts must keep the main refrigerator choice enabled');
    model.value = 'top_freezer_700';
    model.fire('change');
    assert.strictEqual(calls.length, 1,
      shape.toUpperCase() + ' refrigerator changes must request a fresh recommendation');
    const request = JSON.parse(calls[0][0]);
    assert.strictEqual(request.shape, shape);
    assert.strictEqual(request.fridge_model, 'top_freezer_700');
  });
});

test('L-layout refrigerator replacement keeps the selected run and width contract', () => {
  const fresh = bootFreshSandbox('en-US');
  fresh.CM.load([{ key: 'top_freezer', name: 'Top freezer', category: 'Accessories',
    front: 'freestanding_fridge_top_freezer_700', wmm: 700, hmm: 1845, dmm: 725,
    drawers: 0, shelves: 0, unit: 'cm', ufactor: 10, udec: 1 }]);
  const recipe = {
    schema_id: 'kcs.auto_layout_recipe', recipe_version: 2,
    display_label: 'l',
    runs: [
      { id: 'A', source_run_id: 'A', kind: 'wall', clear_length_mm: 2400,
        levels: { base: { module_ids_start_to_end: ['F1', 'A1', 'A-gap'] } } },
      { id: 'B', source_run_id: 'B', kind: 'wall', clear_length_mm: 2400,
        levels: { base: { module_ids_start_to_end: ['B-gap'] } } }
    ],
    modules: [
      { id: 'F1', run_id: 'A', level: 'tall', occupies_levels: ['base', 'wall'],
        kind: 'refrigeration', front: 'fridge_freezer', width_mm: 600,
        height_mm: 2280, depth_mm: 619, drawers: 0, shelves: 0 },
      { id: 'A1', run_id: 'A', level: 'base', kind: 'storage', front: 'door',
        width_mm: 600, height_mm: 880, depth_mm: 619, drawers: 0, shelves: 1 },
      { id: 'A-gap', run_id: 'A', level: 'base', kind: 'filler', front: 'open',
        width_mm: 1200, height_mm: 880, depth_mm: 619, drawers: 0, shelves: 0 },
      { id: 'B-gap', run_id: 'B', level: 'base', kind: 'filler', front: 'open',
        width_mm: 2400, height_mm: 880, depth_mm: 619, drawers: 0, shelves: 0 }
    ],
    build_settings: { resolved_dimensions: { base_height_mm: 880, tall_height_mm: 2280,
      cabinet_depth_mm: 619, wall_cabinet_height_mm: 800, wall_cabinet_depth_mm: 389 } }
  };
  ['dmInspWidth', 'dmInspHeight', 'dmInspDepth'].forEach((id) => {
    fresh.document.getElementById(id).parentNode = makeEl('label');
  });
  const api = fresh.__kcsAppTest;
  assert.strictEqual(fresh.CM.loadAutoForEdit({ recipe }), true);
  api.dmSelectOnly('F1');
  assert.strictEqual(fresh.document.getElementById('dmInspReplace').disabled, false);
  api.dmSetReplaceMode('F1', 'refrigeration');
  const rail = fresh.document.getElementById('autoCatalogList');
  const card = rail.childNodes.filter((node) =>
    String(node.className || '').split(' ').includes('dm-rail-item'))[0];
  assert.ok(card, 'the L-layout replacement refrigerator was not rendered');
  card.fire('click');
  const replaced = recipe.modules.find((entry) => entry.id === 'F1');
  assert.strictEqual(replaced.front, 'freestanding_fridge_top_freezer_700');
  assert.strictEqual(replaced.width_mm, 800);
  assert.strictEqual(recipe.runs[0].clear_length_mm, 2400,
    'an L replacement with available filler should not change the run length');
  assert.strictEqual(api.transientManipulationState().replaceTarget, null);
});

test('the persisted collapsed catalog rail restores matching aria-expanded state', () => {
  const fresh = bootFreshSandbox('en-US', (pending) => {
    pending.localStorage.setItem('kcs_rail', '0');
    const classes = Object.create(null);
    pending.document.getElementById('dmRail').classList = {
      add(name) { classes[name] = true; },
      remove(name) { delete classes[name]; },
      contains(name) { return !!classes[name]; },
      toggle(name, force) {
        const value = arguments.length > 1 ? !!force : !classes[name];
        if (value) classes[name] = true;
        else delete classes[name];
        return value;
      }
    };
  });
  assert.strictEqual(
    fresh.document.getElementById('dmRailToggle').getAttribute('aria-expanded'),
    'false', 'the restored collapsed rail was announced as expanded'
  );
});

test('editing a saved preset restores its finish and hardware choices', () => {
  const api = sandbox.__kcsAppTest;
  const style = sandbox.document.getElementById('stylePick');
  style.options = [{ value: 'slab' }, { value: 'shaker' }];
  api.restoreCardBuilderState({
    user: true, category: 'Base', front: 'door', style: 'shaker',
    ftype: 'color', fvalue: '#336699', shelves: 1,
    opts: {
      hinge: 'right', doors: 'double', handle_style: 'knob',
      handle_size: 64, handle_color: '#aabbcc',
      handle_orientation: 'horizontal', finish_scope: 'fronts_only',
      countertop: 'false', sink: '0', upstand: ' YES ', plinth_feet: 'no'
    }
  }, function (id, value) {
    sandbox.document.getElementById(id).value = value;
  });
  assert.deepStrictEqual([
    sandbox.document.getElementById('optHinge').value,
    sandbox.document.getElementById('optDoors').value,
    sandbox.document.getElementById('handleStyle').value,
    sandbox.document.getElementById('handleSize').value,
    sandbox.document.getElementById('handleColor').value,
    sandbox.document.getElementById('handleOrientation').value
  ], ['right', 'double', 'knob', '64', '#aabbcc', 'horizontal']);
  assert.strictEqual(api.finishState().style, 'shaker');
  assert.strictEqual(api.finishState().finish.type, 'color');
  assert.strictEqual(api.finishState().finish.value, '#336699');
  assert.strictEqual(api.finishState().finish.color, '#336699');
  assert.strictEqual(sandbox.document.getElementById('optCountertop').checked, false,
    'a saved "false" countertop flag was treated as enabled');
  assert.strictEqual(sandbox.document.getElementById('optSink').checked, false,
    'a saved zero sink flag was treated as enabled');
  assert.strictEqual(sandbox.document.getElementById('optUpstand').checked, true,
    'a saved yes upstand flag was not restored');
  assert.strictEqual(sandbox.document.getElementById('plinthFeet').checked, false,
    'a saved no plinth-feet flag was treated as enabled');
});

test('loading a placed cabinet normalizes legacy boolean stamps', () => {
  const fresh = bootFreshSandbox('en-US');
  fresh.CM.loadForEdit({
    category: 'Base', front: 'door', width: 600, height: 880, depth: 619,
    plinth_h: 80, front_thickness: 19, shelves: 1, hinge: 'left',
    doors: 'single', drawers: 3, finish_ui_managed: 'false',
    panel_direction: '0', countertop: 'FALSE', sink: '1', upstand: 'yes',
    plinth_feet: '0', ftype: 'color', fvalue: '#F5F2ED'
  }, 1);
  assert.strictEqual(fresh.document.getElementById('optCountertop').checked, false);
  assert.strictEqual(fresh.document.getElementById('optSink').checked, true);
  assert.strictEqual(fresh.document.getElementById('optUpstand').checked, true);
  assert.strictEqual(fresh.document.getElementById('plinthFeet').checked, false);
  assert.strictEqual(fresh.document.getElementById('panelDirection').checked, false);
  assert.strictEqual(fresh.__kcsAppTest.finishState().finish.type, 'color');
});

test('changing model units preserves the real dimensions in the editor', () => {
  const width = sandbox.document.getElementById('cW');
  const autoLength = sandbox.document.getElementById('autoRunLength');
  const leftArm = sandbox.document.getElementById('autoLegB');
  const rightArm = sandbox.document.getElementById('autoLegC');
  const peninsula = sandbox.document.getElementById('autoPeninsulaLength');
  const freeBack = sandbox.document.getElementById('freeformBackRun');
  const freeLeg = sandbox.document.getElementById('freeformLeg');
  const freeRight = sandbox.document.getElementById('freeformRightArm');
  const freePeninsula = sandbox.document.getElementById('freeformPeninsula');
  leftArm.value = '260';
  rightArm.value = '260';
  peninsula.value = '100';
  freeBack.value = '300';
  freeLeg.value = '260';
  freeRight.value = '240';
  freePeninsula.value = '90';
  assert.strictEqual(Number(width.value), 60);
  assert.strictEqual(autoLength.value, '300');
  sandbox.CM.setUnits(25.4, 'in', 0);
  const controls = [width, autoLength, leftArm, rightArm, peninsula,
    freeBack, freeLeg, freeRight, freePeninsula];
  assert.deepStrictEqual(controls.map(control => Number(control.value)),
    [600, 3000, 2600, 2600, 1000, 3000, 2600, 2400, 900].map(mm => mm / 25.4));
  assert.strictEqual(Number(width.min), 100 / 25.4);
  assert.strictEqual(Number(rightArm.min), 1800 / 25.4);
  assert.strictEqual(Number(peninsula.min), 300 / 25.4);
  sandbox.CM.setUnits(10, 'cm', 1);
  assert.strictEqual(Number(width.value), 60);
  assert.strictEqual(Number(autoLength.value), 300);
  assert.strictEqual(Number(leftArm.value), 260);
  assert.strictEqual(Number(rightArm.value), 260);
  assert.strictEqual(Number(peninsula.value), 100);
  assert.strictEqual(Number(freeBack.value), 300);
  assert.strictEqual(Number(freeLeg.value), 260);
  assert.strictEqual(Number(freeRight.value), 240);
  assert.strictEqual(Number(freePeninsula.value), 90);
});

test('project-unit formatters and live descriptions update together', () => {
  const api = sandbox.__kcsAppTest;
  const cornerBase = sandbox.document.getElementById('cornerBaseOption');
  const cornerWall = sandbox.document.getElementById('cornerWallOption');
  const quartz = sandbox.document.getElementById('sinkQuartzOption');
  const aisle = sandbox.document.getElementById('autoAisleEuropeanOption');
  const freeformCopy = sandbox.document.getElementById('freeformUnitCopy');
  const sinkHint = sandbox.document.getElementById('sinkModelHint');
  const frontBadge = sandbox.document.getElementById('doorThickBadge');
  const builderSummary = sandbox.document.getElementById('builderSizeSummary');
  const builderBreakdown = sandbox.document.getElementById('builderSizeBreakdown');
  const heightBreakdown = sandbox.document.getElementById('heightBreakdown');
  const handleSizes = sandbox.document.getElementById('handleSize');
  handleSizes.options = [
    { value: '64', textContent: '' },
    { value: '128', textContent: '' },
    { value: '480', textContent: '' }
  ];

  sandbox.CM.setUnits(1, 'mm', 0);
  assert.strictEqual(api.formatLengthMm(598), '598 mm');
  assert.strictEqual(api.formatDimensionsMm([598, 471]), '598 × 471 mm');
  assert.strictEqual(api.formatRangeMm(630, 995), '630–995 mm');
  assert.strictEqual(api.formatDiameterMm(150), 'Ø150 mm');
  assert.strictEqual(api.formatRadiusMm(15), 'R15 mm');
  assert.strictEqual(cornerBase.textContent, 'Base · 880 × 880 mm');
  assert.strictEqual(
    cornerWall.textContent,
    'Wall · 875 mm Wall Blind-Corner Assembly · 875 mm span × 475 mm projection × 800 mm H · 370 mm system depth'
  );
  assert.strictEqual(quartz.textContent, 'Double sink · 760 mm');
  assert.strictEqual(aisle.textContent, 'European metric · 1200 mm aisle');
  assert.ok(freeformCopy.textContent.includes('standard 600 mm recommendations'));
  assert.ok(sinkHint.textContent.includes('530 × 470 mm'));
  assert.ok(sinkHint.textContent.includes('600 mm+'));
  assert.strictEqual(frontBadge.textContent, '+ 19 mm fronts');
  assert.strictEqual(builderSummary.textContent, '600 × 880 × 619 mm');
  assert.strictEqual(builderBreakdown.textContent,
    'Body 800 + plinth 80 · carcass 600 + front 19');
  assert.ok(heightBreakdown.innerHTML.includes('880 mm'));
  assert.deepStrictEqual(handleSizes.options.map((option) => option.textContent),
    ['Mini · 64 mm', 'Standard · 128 mm', 'Appliance · 480 mm']);

  sandbox.CM.setUnits(1000, 'm', 3);
  assert.strictEqual(api.formatLengthMm(598), '0.598 m');
  assert.strictEqual(api.formatDimensionsMm([598, 471]), '0.598 × 0.471 m');
  assert.strictEqual(api.formatRangeMm(630, 995), '0.63–0.995 m');
  assert.strictEqual(cornerBase.textContent, 'Base · 0.88 × 0.88 m');
  assert.strictEqual(quartz.textContent, 'Double sink · 0.76 m');
  assert.strictEqual(aisle.textContent, 'European metric · 1.2 m aisle');
  assert.ok(freeformCopy.textContent.includes('standard 0.6 m recommendations'));
  assert.ok(sinkHint.textContent.includes('0.53 × 0.47 m'));
  assert.strictEqual(frontBadge.textContent, '+ 0.019 m fronts');
  assert.strictEqual(builderSummary.textContent, '0.6 × 0.88 × 0.619 m');
  assert.strictEqual(builderBreakdown.textContent,
    'Body 0.8 + plinth 0.08 · carcass 0.6 + front 0.019');
  assert.ok(heightBreakdown.innerHTML.includes('0.88 m'));
  assert.deepStrictEqual(handleSizes.options.map((option) => option.textContent),
    ['Mini · 0.064 m', 'Standard · 0.128 m', 'Appliance · 0.48 m']);

  const hood = {
    category: 'Accessories', build_category: 'Wall',
    front: 'wall_mounted_hood_598'
  };
  assert.strictEqual(api.catalogDisplayName(hood),
    '0.598 m wall-mounted extractor hood');

  // Restore the shared harness state for the interaction tests below.
  sandbox.CM.setUnits(10, 'cm', 1);
});

// setWorkflow is a closure variable, not a global, so this drives it the way a
// user does — through the tab buttons. Going through the real listeners is the
// point: a test that quietly skipped because it guessed the wrong name would
// have reported coverage it did not have.
test('clicking every workflow tab does not throw', () => {
  const tabs = ['workflowCatalog', 'workflowCustom', 'workflowAuto', 'workflowIsland',
    'workflowCatalog'];
  let fired = 0;
  tabs.forEach((id) => { fired += sandbox.document.getElementById(id).fire('click'); });
  assert.ok(fired >= tabs.length,
    'workflow tabs are not wired — only ' + fired + ' handlers ran');
});

test('loading a Configurator root does not overwrite private Island defaults', () => {
  const fresh = bootFreshSandbox('en-US');
  const recipe = configuratorHostRecipe('base').recipe;
  recipe.build_settings.builder_options = {
    base: 'plinth', countertop_profile: 'bullnose'
  };
  assert.strictEqual(fresh.CM.loadAutoForEdit({ recipe, run_length: 1200 }), true);
  assert.strictEqual(fresh.document.getElementById('optBase').value, 'plinth');
  assert.strictEqual(fresh.document.getElementById('countertopProfile').value, 'bullnose');

  fresh.document.getElementById('workflowIsland').fire('click');
  assert.strictEqual(fresh.document.getElementById('optBase').value, 'island_base',
    'an Auto cabinet base leaked into a new Island');
  assert.strictEqual(fresh.document.getElementById('countertopProfile').value, 'bevel',
    'an Auto worktop profile leaked into a new Island');
});

test('opening a Configurator root from Island keeps the root construction choices', () => {
  const fresh = bootFreshSandbox('en-US');
  fresh.document.getElementById('workflowIsland').fire('click');
  assert.strictEqual(fresh.document.getElementById('optBase').value, 'island_base');
  const recipe = configuratorHostRecipe('base').recipe;
  recipe.build_settings.builder_options = {
    base: 'legs', countertop_profile: 'square'
  };

  assert.strictEqual(fresh.CM.loadAutoForEdit({ recipe, run_length: 1200 }), true);
  assert.strictEqual(fresh.document.getElementById('optBase').value, 'legs',
    'leaving Island overwrote the opened Auto root base');
  assert.strictEqual(fresh.document.getElementById('countertopProfile').value, 'square',
    'leaving Island overwrote the opened Auto root worktop profile');
});

test('Configurator edit payload preserves seed zero in saved planning controls', () => {
  const fresh = bootFreshSandbox('en-US');
  const recipe = configuratorHostRecipe('base').recipe;
  let saved = null;
  fresh.sketchup = { cm_save_config(raw) { saved = JSON.parse(raw); } };
  assert.strictEqual(fresh.CM.loadAutoForEdit({
    recipe, run_length: 1200, leg_b_length: 0, leg_c_length: 0,
    peninsula_length: 0, shape: 'straight', seed: 0
  }), true);
  assert.strictEqual(fresh.document.getElementById('autoSeed').value, '0');
  fresh.document.getElementById('autoSaveConfig').fire('click');
  assert.ok(saved, 'the loaded Configurator root could not be saved');
  assert.strictEqual(saved.request.seed, 0,
    'seed zero was silently rewritten and would regenerate a different kitchen');
});

test('legacy placed Auto roots rebuild omitted controls instead of leaking prior UI state', () => {
  const fresh = bootFreshSandbox('en-US');
  const recipe = configuratorHostRecipe('base').recipe;
  recipe.provenance = { request_seed: 0 };
  recipe.runs[0].clear_length_mm = 1200;

  fresh.document.getElementById('autoRunLength').value = '999';
  fresh.document.getElementById('autoLegB').value = '888';
  fresh.document.getElementById('autoSeed').value = '77';
  fresh.document.getElementById('autoSinkGap').value = 'one_cabinet';
  fresh.document.getElementById('autoOvenGap').value = 'adjacent';
  assert.strictEqual(fresh.CM.loadAutoForEdit({
    recipe, edit_target_token: 'legacy-root', oven_sink_gap: 'adjacent'
  }), true);

  assert.strictEqual(fresh.document.getElementById('autoRunLength').value, '120');
  assert.strictEqual(fresh.document.getElementById('autoLegB').value, '0');
  assert.strictEqual(fresh.document.getElementById('autoSeed').value, '0');
  assert.strictEqual(fresh.document.getElementById('autoSinkGap').value, 'adjacent');
  assert.strictEqual(fresh.document.getElementById('autoOvenGap').value, 'one_cabinet');
});

test('picked G Free Design restores its semantic P peninsula length', () => {
  const fresh = bootFreshSandbox('en-US');
  const scene = {
    schema_id: 'kcs.freeform_scene', scene_version: 1, shape: 'g',
    runs: [
      { id: 'A', kind: 'wall', clear_length_mm: 2200, origin_mm: [0, 0],
        direction: [0, 1], room_facing_normal: [1, 0], levels: { base: {} } },
      { id: 'B', kind: 'wall', clear_length_mm: 3200, origin_mm: [3200, 0],
        direction: [-1, 0], room_facing_normal: [0, 1], levels: { base: {} } },
      { id: 'C', kind: 'wall', clear_length_mm: 2400, origin_mm: [3200, 2400],
        direction: [0, -1], room_facing_normal: [-1, 0], levels: { base: {} } },
      { id: 'P', kind: 'peninsula', clear_length_mm: 1350, origin_mm: [1850, 2400],
        direction: [1, 0], room_facing_normal: [0, -1], levels: { base: {} } }
    ],
    joins: [{ id: 'P1', type: 'peninsula_terminal', run_ids: ['C', 'P'],
      run_ends: { C: 'start', P: 'end' },
      levels: { base: { takeoff_mm: { C: 0, P: 0 } } } }],
    placements: [],
    build_settings: { resolved_dimensions: { base_height_mm: 880,
      cabinet_depth_mm: 619, wall_cabinet_height_mm: 800,
      wall_cabinet_depth_mm: 389 } }
  };

  assert.strictEqual(fresh.CM.loadAutoForEdit({
    recipe: scene, edit_target_token: 'picked-g-root'
  }), true);
  assert.strictEqual(fresh.document.getElementById('freeformPeninsula').value, 135,
    'the picked P peninsula was replaced by the typed-G fallback length');
});

test('canceling a destructive Free Design reshape restores the visible room controls', () => {
  const fresh = bootFreshSandbox('en-US');
  const source = configuratorHostRecipe('base').recipe;
  let scene = fresh.KCSFreeform.sceneFromRecipe(source);
  scene = fresh.KCSFreeform.insert(scene,
    fresh.KCSFreeform.placementFromCard(scene, {
      category: 'Base', front: 'door', wmm: 600, name: 'Base 600'
    }, 'F1'), 'A', 0);
  assert.ok(scene);
  assert.strictEqual(fresh.CM.loadAutoForEdit({
    recipe: scene, edit_target_token: 'reshape-root'
  }), true);
  const shape = fresh.document.getElementById('freeformShape');
  shape.value = 'l';
  shape.fire('change');
  fresh.confirm = function () { return false; };
  fresh.document.getElementById('freeformApplyShape').fire('click');

  assert.strictEqual(fresh.__kcsAppTest.dmLoadedRecipe(), scene,
    'canceling the reshape replaced the authoritative scene');
  assert.strictEqual(shape.value, 'straight',
    'the canceled shape remained visible even though Generate would use the old room');
});

test('Free Design shape validation uses visible fields and never turns zero into a default', () => {
  const fresh = bootFreshSandbox('en-US');
  let saved = null;
  fresh.sketchup = { cm_save_config(raw) { saved = JSON.parse(raw); } };
  const scene = fresh.KCSFreeform.sceneFromRecipe(configuratorHostRecipe('base').recipe);
  assert.strictEqual(fresh.CM.loadAutoForEdit({
    recipe: scene, edit_target_token: 'shape-validation-root'
  }), true);

  const shape = fresh.document.getElementById('freeformShape');
  const back = fresh.document.getElementById('freeformBackRun');
  const leg = fresh.document.getElementById('freeformLeg');
  const right = fresh.document.getElementById('freeformRightArm');
  const peninsula = fresh.document.getElementById('freeformPeninsula');
  const apply = fresh.document.getElementById('freeformApplyShape');

  shape.value = 'straight';
  back.value = '0';
  apply.fire('click');
  assert.strictEqual(fresh.__kcsAppTest.dmLoadedRecipe(), scene,
    'a visible zero length silently became the default room length');
  assert.match(fresh.document.getElementById('toast').textContent, /must be positive/i);

  shape.value = 'l';
  shape.fire('change');
  back.value = '300';
  leg.value = '260';
  right.value = '-5';
  peninsula.value = '-5';
  apply.fire('click');
  const reshaped = fresh.__kcsAppTest.dmLoadedRecipe();
  assert.strictEqual(reshaped.shape, 'l');
  assert.deepStrictEqual(Array.from(reshaped.runs).map((run) => run.clear_length_mm),
    [3000, 2600], 'hidden G/U dimensions blocked an otherwise valid L shape');
  fresh.document.getElementById('autoSaveConfig').fire('click');
  assert.ok(saved, 'the reshaped Free Design scene was not saved');
  assert.deepStrictEqual(
    [saved.request.shape, saved.request.run_length, saved.request.leg_b_length],
    ['l', 3000, 2600],
    'Save configuration paired the reshaped scene with stale hidden Auto dimensions'
  );
});

test('Free Design refuses a shape whose corner clearances consume the run', () => {
  const fresh = bootFreshSandbox('en-US');
  const scene = fresh.KCSFreeform.sceneFromRecipe(configuratorHostRecipe('base').recipe);
  assert.strictEqual(fresh.CM.loadAutoForEdit({ recipe: scene }), true);
  const shape = fresh.document.getElementById('freeformShape');
  shape.value = 'u';
  shape.fire('change');
  fresh.document.getElementById('freeformBackRun').value = '120';
  fresh.document.getElementById('freeformLeg').value = '260';
  fresh.document.getElementById('freeformRightArm').value = '260';
  fresh.document.getElementById('freeformApplyShape').fire('click');

  assert.strictEqual(fresh.__kcsAppTest.dmLoadedRecipe(), scene,
    'an impossible U room replaced the last valid Free Design document');
  assert.match(fresh.document.getElementById('toast').textContent,
    /too short for its corner clearances/i);
});

test('Free Design lock protects keyboard removal, Clear placed, and dismissed-region limits', () => {
  const fresh = bootFreshSandbox('en-US');
  let scene = fresh.KCSFreeform.sceneFromRecipe(configuratorHostRecipe('base').recipe);
  const locked = fresh.KCSFreeform.placementFromCard(scene, {
    category: 'Base', front: 'door', wmm: 600, name: 'Locked base'
  }, 'F-locked');
  locked.locked = true;
  scene = fresh.KCSFreeform.insert(scene, locked, 'A', 0);
  scene = fresh.KCSFreeform.insert(scene,
    fresh.KCSFreeform.placementFromCard(scene, {
      category: 'Base', front: 'drawers', wmm: 600, name: 'Editable base'
    }, 'F-editable'), 'A', 600);
  assert.ok(scene);
  assert.strictEqual(fresh.CM.loadAutoForEdit({
    recipe: scene, edit_target_token: 'locked-freeform-root'
  }), true);
  const api = fresh.__kcsAppTest;

  api.setSelection(['F-locked']);
  api.dmApplyRemoval();
  assert.deepStrictEqual(Array.from(api.dmLoadedRecipe().placements).map((entry) => entry.id),
    ['F-locked', 'F-editable'], 'Delete removed a locked Free Design cabinet');
  assert.deepStrictEqual(JSON.parse(JSON.stringify(api.historyDepths())),
    { undo: 0, redo: 0 }, 'a refused locked removal polluted Undo history');

  fresh.document.getElementById('freeformClear').fire('click');
  assert.deepStrictEqual(Array.from(api.dmLoadedRecipe().placements).map((entry) => entry.id),
    ['F-locked'], 'Clear placed removed a locked Free Design cabinet');

  const retained = api.dmLoadedRecipe();
  retained.open_regions = Array.from({ length: fresh.KCSFreeform.MAX_OPEN_REGIONS }, (_unused, index) => ({
    run_id: 'A', level: 'base', position_mm: index + 1, width_mm: 0.5,
    source_guide_id: 'existing-' + index
  }));
  api.ffLeaveGuidesOpen([{
    id: 'new-guide', source_guide_id: 'new-guide', run_id: 'A', level: 'base',
    position_mm: 0, width_mm: 1
  }]);
  assert.strictEqual(api.dmLoadedRecipe(), retained,
    'an over-limit dismissed guide replaced the authoritative scene');
  assert.strictEqual(retained.open_regions.length, fresh.KCSFreeform.MAX_OPEN_REGIONS);
  assert.match(fresh.document.getElementById('toast').textContent,
    /at most 2000 dismissed recommendation regions/i);
});

test('Free Design open-position search respects the run safety ceiling and end clearance', () => {
  const fresh = bootFreshSandbox('en-US');
  const scene = fresh.KCSFreeform.reshape(
    fresh.KCSFreeform.sceneFromRecipe(configuratorHostRecipe('base').recipe),
    'straight', { back: fresh.KCSFreeform.MAX_RUN_LENGTH_MM }
  );
  const run = scene.runs[0];
  run.end_clearance_mm = 100;
  const entry = fresh.KCSFreeform.placementFromCard(scene, {
    category: 'Base', front: 'door', wmm: 600, name: 'Base 600'
  }, 'F-boundary');

  assert.strictEqual(fresh.__kcsAppTest.ffOpenPosition(
    scene, entry, run, fresh.KCSFreeform.MAX_RUN_LENGTH_MM - 700
  ), fresh.KCSFreeform.MAX_RUN_LENGTH_MM - 700,
  'an exact cabinet-plus-clearance fit was refused');
  assert.strictEqual(fresh.__kcsAppTest.ffOpenPosition(
    scene, entry, run, fresh.KCSFreeform.MAX_RUN_LENGTH_MM - 680
  ), null, 'the search returned a position outside the Free Design scene contract');

  run.end_clearance_mm = 0;
  const wideBlocker = fresh.KCSFreeform.placementFromCard(scene, {
    category: 'Base', front: 'door', wmm: 20000, name: 'Long blocker'
  }, 'F-long');
  const occupied = fresh.KCSFreeform.insert(scene, wideBlocker, run.id, 0);
  assert.strictEqual(fresh.__kcsAppTest.ffOpenPosition(
    occupied, entry, occupied.runs[0], 0
  ), 20000, 'the open-position search stopped at its obsolete 15 m attempt limit');

  const oddBlocker = fresh.KCSFreeform.placementFromCard(scene, {
    category: 'Base', front: 'door', wmm: 610, name: 'Odd-width blocker'
  }, 'F-odd');
  const oddOccupied = fresh.KCSFreeform.insert(scene, oddBlocker, run.id, 0);
  assert.strictEqual(fresh.__kcsAppTest.ffOpenPosition(
    oddOccupied, entry, oddOccupied.runs[0], 610
  ), 625, 'the search returned a point that insert would snap back into an overlap');
});

test('native kitchen Settings retires detailed 3D and keeps the overlay explicit', () => {
  const fresh = bootFreshSandbox('en-US');
  const nativePayloads = [];
  let detailedPreviews = 0;
  fresh.setTimeout = function (fn) { fn(); return 1; };
  fresh.clearTimeout = function () {};
  fresh.sketchup = {
    cm_line_preview_update(raw) { nativePayloads.push(JSON.parse(raw)); },
    cm_preview_auto_layout() { detailedPreviews++; }
  };
  fresh.document.getElementById('autoSeed').value = '7';
  fresh.CM.setSelectedLineData({
    display_label: 'linear', topology: { label: null }, tolerances: {},
    runs: [{ id: 'A', clear_length_mm: 3600, origin_mm: [0, 0],
      direction: [1, 0], room_facing_normal: [0, -1],
      room_facing_normal_status: 'inferred' }]
  });

  const api = fresh.__kcsAppTest;
  assert.strictEqual(api.previewPolicy().viewport, false);
  assert.strictEqual(api.previewPolicy().detailedEnabled, false);
  assert.strictEqual(api.previewPolicy().detailedLive, false);
  assert.strictEqual(detailedPreviews, 0,
    'highlighting selected lines rebuilt the detailed viewer before Load selection');
  assert.strictEqual(nativePayloads.length, 0,
    'Configurator changes started the independent native overlay');

  fresh.document.getElementById('viewFlipRoomSide').fire('click');
  assert.strictEqual(
    api.selectedLineData().topology.room_side_flipped,
    true,
    'Flip side did not update the selected-line room-side state'
  );
  fresh.CM.setSelectedLineData({
    display_label: 'linear', topology: { label: null }, tolerances: {},
    runs: [{ id: 'A', clear_length_mm: 3600, origin_mm: [0, 0],
      direction: [1, 0], room_facing_normal: [0, -1],
      room_facing_normal_status: 'inferred' }]
  });
  assert.strictEqual(
    fresh.__kcsAppTest.selectedLineData().topology.room_side_flipped,
    true,
    'a repeated selection callback reset the Configurator room-side flip'
  );

  const seedBefore = Number(fresh.document.getElementById('autoSeed').value);
  assert.strictEqual(fresh.CM.linePreviewToolbarAction('next'), true);
  assert.strictEqual(Number(fresh.document.getElementById('autoSeed').value), seedBefore + 1);
  assert.strictEqual(detailedPreviews, 0,
    'toolbar variant navigation built detailed 3D before Load selection');

  assert.strictEqual(fresh.CM.linePreviewToolbarAction('enable'), true);
  const payload = nativePayloads[nativePayloads.length - 1];
  assert.strictEqual(payload.enabled, true);
  assert.ok(payload.planning_payload && payload.planning_payload.selected_line_data,
    'the explicitly enabled native tool did not receive the pending selected-line graph');
  assert.strictEqual(
    payload.planning_payload.selected_line_data.topology.room_side_flipped,
    true,
    'Flip side did not reach the explicitly enabled native planning request'
  );
  assert.strictEqual(fresh.CM.linePreviewToolbarAction('disable'), true);
  assert.strictEqual(nativePayloads[nativePayloads.length - 1].enabled, false,
    'disabling the native tool did not clear its overlay');
});

test('completed selected-line generation clears the native viewport preview', () => {
  const fresh = bootFreshSandbox('en-US');
  const nativePayloads = [];
  const plans = [];
  const builds = [];
  const pendingTimers = [];
  const queuedPreviewTimers = [];
  fresh.setTimeout = function (fn, delay) {
    if (Number(delay) === 330000) {
      pendingTimers.push({ fn, delay });
      return pendingTimers.length;
    }
    if (Number(delay) === 90) {
      queuedPreviewTimers.push({ fn, delay });
      return queuedPreviewTimers.length;
    }
    fn();
    return pendingTimers.length + queuedPreviewTimers.length + 1;
  };
  fresh.clearTimeout = function () {};
  fresh.sketchup = {
    cm_line_preview_update(raw) { nativePayloads.push(JSON.parse(raw)); },
    cm_plan_auto_layout(...args) { plans.push(args); },
    cm_build_auto_layout(...args) { builds.push(args); }
  };
  const create = fresh.document.getElementById('autoCreate');
  create.click = function () { this.fire('click'); };

  fresh.CM.setSelectedLineData({
    display_label: 'linear', topology: {}, tolerances: {},
    runs: [{ id: 'A', clear_length_mm: 1800, origin_mm: [0, 0],
      direction: [1, 0], room_facing_normal: [0, -1],
      room_facing_normal_status: 'inferred' }]
  });
  assert.strictEqual(fresh.CM.linePreviewToolbarAction('enable'), true);
  const initialPreviewTimer = queuedPreviewTimers.shift();
  assert.ok(initialPreviewTimer, 'enabling the native preview did not schedule a refresh');
  initialPreviewTimer.fn();
  assert.strictEqual(nativePayloads[nativePayloads.length - 1].enabled, true);

  assert.strictEqual(fresh.CM.linePreviewToolbarAction('generate_selection'), true);
  assert.strictEqual(plans.length, 1, 'Generate did not request the selected-line recipe');
  const recipe = JSON.parse(JSON.stringify(configuratorHostRecipe('base').recipe));
  recipe.runs[0].clear_length_mm = 1800;
  recipe.modules.find((entry) => entry.id === 'B-gap').width_mm = 1200;
  assert.strictEqual(fresh.CM.receiveAutoRecipe(recipe, plans[0][3], { counts: {} }, false), true);
  assert.strictEqual(builds.length, 1, 'the selected-line recipe did not dispatch its build');

  const buildToken = builds[0][5];
  assert.strictEqual(fresh.CM.autoBuildFinished(buildToken), true);
  assert.strictEqual(fresh.__kcsAppTest.previewPolicy().viewport, false,
    'the native preview remained enabled after generation completed');
  assert.strictEqual(nativePayloads[nativePayloads.length - 1].enabled, false,
    'generation completion did not send the native preview disable message');
  const payloadCount = nativePayloads.length;
  queuedPreviewTimers.forEach((timer) => timer.fn());
  assert.strictEqual(nativePayloads.length, payloadCount,
    'a queued native preview refresh revived the overlay after generation');
});

test('keyboard style navigation shows the human-readable style name briefly', () => {
  const fresh = bootFreshSandbox('en-US');
  const stylePick = fresh.document.getElementById('stylePick');
  stylePick.options = [
    { value: 'scandi', textContent: 'Scandi (J-pull handleless)' },
    { value: 'smooth', textContent: 'Smooth (flat panel)' },
    { value: 'shaker', textContent: 'Shaker (frame & panel)' }
  ];
  stylePick.value = 'scandi';
  fresh.CM.setSelectedLineData({
    display_label: 'linear', topology: { label: null }, tolerances: {},
    runs: [{ id: 'A', clear_length_mm: 3600, origin_mm: [0, 0],
      direction: [1, 0], room_facing_normal: [0, -1],
      room_facing_normal_status: 'inferred' }]
  });

  assert.strictEqual(fresh.CM.linePreviewToolbarAction('next_style'), true);
  assert.strictEqual(fresh.document.getElementById('autoKitchenStyle').value, 'smooth');
  assert.strictEqual(stylePick.value, 'scandi');
  assert.strictEqual(fresh.document.getElementById('toast').textContent,
    'Preview style: Smooth (flat panel)');
  assert.strictEqual(fresh.document.getElementById('toast').hidden, false,
    'the style name notification was hidden immediately instead of being brief');
});

test('selected SketchUp line data waits for Load selection and builds room-facing geometry', () => {
  const calls = [];
  let builtPayload = null;
  let savedLineConfig = null;
  const previousTimeout = sandbox.setTimeout;
  sandbox.sketchup = {
    cm_plan_auto_layout(...args) { calls.push(args); },
    cm_build_auto_layout(raw) { builtPayload = JSON.parse(raw); },
    cm_save_config(raw) { savedLineConfig = JSON.parse(raw); }
  };
  sandbox.setTimeout = function (fn) { fn(); return 1; };
  try {
    sandbox.document.getElementById('autoSeed').value = '7';
    sandbox.CM.setSelectedLineData({
      display_label: 'linear', topology: { label: null }, tolerances: {},
      runs: [{ id: 'A', clear_length_mm: 3600, origin_mm: [120, 240],
        direction: [0, 1], room_facing_normal: [-1, 0],
        room_facing_normal_status: 'inferred' }]
    });
    assert.strictEqual(sandbox.__kcsAppTest.workflow(), 'auto');
    assert.strictEqual(sandbox.document.getElementById('autoRunLength').value, '360');
    assert.strictEqual(sandbox.document.getElementById('autoRunLength').disabled, true,
      'line-owned geometry must not become a disconnected typed dimension');
    assert.strictEqual(calls.length, 0,
      'highlighting a line must not trigger a planner or 3D load');
    const loadSelectedLines = sandbox.document.getElementById('loadSelectedLines');
    assert.strictEqual(loadSelectedLines.hidden, false,
      'the 3D viewer did not expose Load selection for the highlighted line');
    loadSelectedLines.fire('click');
    assert.strictEqual(calls.length, 1, 'Load selection should trigger one planner request');
    const payload = JSON.parse(calls[0][0]);
    assert.strictEqual(payload.selected_line_data.runs[0].clear_length_mm, 3600);
    assert.deepStrictEqual(Array.from(payload.selected_line_data.runs[0].origin_mm), [120, 240]);
    assert.strictEqual(payload.selected_line_data.runs[0].room_facing_normal_status, 'user_confirmed');

    sandbox.document.getElementById('autoRegenerate').fire('click');
    assert.strictEqual(calls.length, 2, 'Regenerate should replan the selected geometry');
    const regenerated = JSON.parse(calls[1][0]);
    assert.ok(regenerated.selected_line_data, 'Regenerate discarded the selected lines');
    assert.strictEqual(regenerated.seed, 8, 'Regenerate did not advance the selected-line seed');

    sandbox.CM.receiveAutoRecipe({
      schema_id: 'kcs.auto_layout_recipe', recipe_version: 2, display_label: 'linear',
      runs: [{ id: 'A', source_run_id: 'A', kind: 'wall', clear_length_mm: 3600,
        levels: { base: { module_ids_start_to_end: ['A1'] } } }],
      modules: [{ id: 'A1', run_id: 'A', level: 'base', kind: 'storage', front: 'door',
        width_mm: 3600, height_mm: 880, depth_mm: 619, drawers: 0, shelves: 1 }],
      build_settings: { resolved_dimensions: { base_height_mm: 880, tall_height_mm: 2000,
        cabinet_depth_mm: 619, wall_cabinet_height_mm: 600, wall_cabinet_depth_mm: 389 } }
    }, sandbox.__kcsAppTest.autoPlanRequest(), { counts: {} }, false);
    assert.strictEqual(sandbox.document.getElementById('autoCreate').disabled, false,
      'Generate should be available once the loaded recipe is ready');
    sandbox.__kcsAppTest.autoMarkManual(false, 'local');
    sandbox.CM.setSelectedLineData(null);
    assert.ok(sandbox.__kcsAppTest.selectedLineData(),
      'deselecting SketchUp geometry discarded the edited line provenance');
    sandbox.document.getElementById('autoCreate').fire('click');
    assert.ok(builtPayload && builtPayload.selected_line_data,
      'Generate bypassed the selected-line build gate by sending only the preview recipe');
    assert.strictEqual(
      builtPayload.selected_line_data.runs[0].room_facing_normal_status,
      'user_confirmed'
    );
    assert.strictEqual(builtPayload.exact_recipe, true,
      'Generate sent the visible selected-line kitchen through the planner again');
    assert.ok(builtPayload.recipe && Array.isArray(builtPayload.recipe.modules),
      'the exact build payload lost the visible cabinet lineup');
    sandbox.document.getElementById('autoSaveConfig').fire('click');
    assert.ok(savedLineConfig && savedLineConfig.selected_line_data,
      'a saved selected-line configuration lost its source geometry');
    assert.strictEqual(savedLineConfig.line_room_side_confirmed, true);
    assert.strictEqual(sandbox.CM.loadConfiguratorConfig(savedLineConfig), true);
    assert.ok(sandbox.__kcsAppTest.selectedLineData(),
      'loading the saved configuration did not restore selected-line geometry');
    assert.strictEqual(
      sandbox.__kcsAppTest.selectedLineData().runs[0].room_facing_normal_status,
      'user_confirmed'
    );

    sandbox.CM.setSelectedLineData({
      display_label: 'u', topology: { label: 'u' }, tolerances: {},
      runs: [3600, 2400, 2200].map((length, index) => ({
        id: String.fromCharCode(65 + index), clear_length_mm: length,
        origin_mm: [0, 0], direction: index === 0 ? [1, 0] : [0, 1],
        room_facing_normal: [0, -1], room_facing_normal_status: 'inferred'
      }))
    });
    assert.strictEqual(sandbox.document.getElementById('autoShape').value, 'u');
    assert.strictEqual(sandbox.document.getElementById('autoLegC').value, '220');
    assert.strictEqual(calls.length, 2,
      'changing the highlighted graph must wait for Load selection');
    loadSelectedLines.fire('click');
    assert.strictEqual(calls.length, 3,
      'Load selection did not plan the newly highlighted U graph');
    assert.strictEqual(JSON.parse(calls[calls.length - 1][0]).selected_line_data.topology.label, 'u');
    const uDraft = sandbox.__kcsAppTest.dmPlanDraftRecipe();
    assert.strictEqual(uDraft.runs.length, 3,
      'the immediate U plan collapsed to a straight fallback while planning');
    assert.deepStrictEqual(Array.from(uDraft.runs).map((run) => run.clear_length_mm),
      [3600, 2400, 2200]);

    sandbox.CM.setSelectedLineData({
      display_label: 'galley', topology: { label: 'galley' }, tolerances: {},
      runs: [3500, 3300].map((length, index) => ({
        id: String.fromCharCode(65 + index), clear_length_mm: length,
        origin_mm: [0, index * 1800], direction: [1, 0],
        room_facing_normal: [0, index ? 1 : -1], room_facing_normal_status: 'inferred'
      }))
    });
    assert.strictEqual(sandbox.document.getElementById('autoShape').value, 'galley');
    assert.strictEqual(sandbox.document.getElementById('autoLegB').value, '330');
    assert.strictEqual(calls.length, 3,
      'changing the highlighted galley must wait for Load selection');
    loadSelectedLines.fire('click');
    assert.strictEqual(calls.length, 4,
      'Load selection did not plan the newly highlighted galley');
    assert.strictEqual(JSON.parse(calls[calls.length - 1][0]).selected_line_data.topology.label, 'galley');
    assert.strictEqual(sandbox.__kcsAppTest.dmPlanDraftRecipe().runs.length, 2,
      'the immediate galley plan collapsed to a straight fallback while planning');

    sandbox.CM.setSelectedLineData(null);
    assert.strictEqual(sandbox.document.getElementById('autoShape').value, 'straight');
    assert.ok(calls.length >= 5, 'clearing a picked-only shape left the planner stalled');
  } finally {
    sandbox.setTimeout = previousTimeout;
  }
});

test('a failed selected-line Generate cannot leak into a new graph Load', () => {
  const fresh = bootFreshSandbox('en-US');
  const plans = [];
  let builds = 0;
  fresh.setTimeout = function (fn) { fn(); return 1; };
  fresh.clearTimeout = function () {};
  fresh.sketchup = {
    cm_plan_auto_layout(...args) { plans.push(args); },
    cm_build_auto_layout() { builds++; }
  };

  fresh.CM.setSelectedLineData({
    display_label: 'linear', topology: { label: 'linear' }, tolerances: {},
    runs: [{ id: 'A', clear_length_mm: 3600, origin_mm: [0, 0],
      direction: [1, 0], room_facing_normal: [0, -1] }]
  });
  assert.strictEqual(fresh.CM.linePreviewToolbarAction('generate_selection'), true);
  assert.strictEqual(plans.length, 1, 'Generate did not dispatch the first selected-line plan');
  assert.strictEqual(fresh.CM.autoRecipeError(
    'Synthetic selected-line planning failure', plans[0][3]), true);
  assert.strictEqual(builds, 0);

  // Highlighting a different graph is a document boundary. Loading this graph
  // asks only for an editable preview; it must not inherit the earlier failed
  // graph's one-shot Generate intent.
  fresh.CM.setSelectedLineData({
    display_label: 'linear', topology: { label: 'linear' }, tolerances: {},
    runs: [{ id: 'B', clear_length_mm: 4200, origin_mm: [500, 250],
      direction: [0, 1], room_facing_normal: [-1, 0] }]
  });
  assert.strictEqual(plans.length, 1,
    'the newly highlighted graph planned before Load selection');
  fresh.document.getElementById('loadSelectedLines').fire('click');
  assert.strictEqual(plans.length, 2, 'Load did not dispatch the replacement graph');

  const recipe = JSON.parse(JSON.stringify(configuratorHostRecipe('base').recipe));
  recipe.runs[0].id = 'B';
  recipe.runs[0].clear_length_mm = 4200;
  recipe.modules.forEach((entry) => { entry.run_id = 'B'; });
  recipe.modules.filter((entry) => entry.id === 'B-gap')[0].width_mm = 3600;
  // triggerAutoGenerateFromPreview uses the real DOM click method. Make the
  // minimal DOM harness dispatch that click so this regression observes an
  // accidental native build exactly as HtmlDialog would.
  const create = fresh.document.getElementById('autoCreate');
  create.click = function () { create.fire('click'); };
  assert.strictEqual(fresh.CM.receiveAutoRecipe(
    recipe, plans[1][3], { counts: {} }, false), true);
  assert.strictEqual(builds, 0,
    'Load-only success inherited Generate intent from the failed older graph');
});

test('Generate retries the same selected graph after its planner request fails', () => {
  const fresh = bootFreshSandbox('en-US');
  const plans = [];
  fresh.setTimeout = function (fn) { fn(); return 1; };
  fresh.clearTimeout = function () {};
  fresh.sketchup = { cm_plan_auto_layout(...args) { plans.push(args); } };
  fresh.CM.setSelectedLineData({
    display_label: 'linear', topology: { label: 'linear' }, tolerances: {},
    runs: [{ id: 'A', clear_length_mm: 3600, origin_mm: [0, 0],
      direction: [1, 0], room_facing_normal: [0, -1] }]
  });

  assert.strictEqual(fresh.CM.linePreviewToolbarAction('generate_selection'), true);
  assert.strictEqual(plans.length, 1);
  assert.strictEqual(fresh.CM.autoRecipeError('Synthetic failure', plans[0][3]), true);
  assert.strictEqual(fresh.__kcsAppTest.autoPending(), false);

  assert.strictEqual(fresh.CM.linePreviewToolbarAction('generate_selection'), true,
    'Generate refused to retry the accepted graph after its recipe failed');
  assert.strictEqual(plans.length, 2,
    'the second Generate waited for a request that had already failed');
  assert.strictEqual(fresh.__kcsAppTest.autoPending(), true);
  fresh.CM.autoRecipeError('Synthetic retry cleanup', plans[1][3]);
});

test('a deferred selected-line Generate cannot act on a replacement document', () => {
  const timers = Object.create(null);
  let nextTimer = 1;
  const plans = [];
  const updates = [];
  let builds = 0;
  const fresh = bootFreshSandbox('en-US', (pending) => {
    pending.setTimeout = function (fn, delay) {
      const id = nextTimer++;
      timers[id] = { fn, delay: Number(delay) || 0 };
      return id;
    };
    pending.clearTimeout = function (id) { delete timers[id]; };
  });
  fresh.sketchup = {
    cm_plan_auto_layout(...args) { plans.push(args); },
    cm_update_auto_layout(...args) { updates.push(args); },
    cm_build_auto_layout() { builds++; }
  };
  const create = fresh.document.getElementById('autoCreate');
  create.click = function () { create.fire('click'); };
  fresh.CM.setSelectedLineData({
    display_label: 'linear', topology: { label: 'linear' }, tolerances: {},
    runs: [{ id: 'A', clear_length_mm: 3600, origin_mm: [0, 0],
      direction: [1, 0], room_facing_normal: [0, -1] }]
  });
  fresh.CM.linePreviewToolbarAction('generate_selection');
  const plannerTimerId = Object.keys(timers)
    .find((id) => timers[id].delay === 140);
  assert.ok(plannerTimerId, 'selected-line planning debounce was not scheduled');
  const plannerTimer = timers[plannerTimerId];
  delete timers[plannerTimerId];
  plannerTimer.fn();

  const selectedRecipe = JSON.parse(JSON.stringify(configuratorHostRecipe('base').recipe));
  const beforeResponse = Object.keys(timers);
  fresh.CM.receiveAutoRecipe(selectedRecipe, plans[0][3], { counts: {} }, false);
  const generateTimerId = Object.keys(timers).find((id) =>
    beforeResponse.indexOf(id) < 0 && timers[id].delay === 0);
  assert.ok(generateTimerId, 'successful selected-line planning did not defer Generate');
  // Keep the callback even after clearTimeout, modelling a timer already queued
  // by the browser when a Ruby document callback crosses the same event turn.
  const staleGenerate = timers[generateTimerId].fn;
  const unrelated = JSON.parse(JSON.stringify(configuratorHostRecipe('base').recipe));
  unrelated.name = 'Unrelated placed root';
  assert.strictEqual(fresh.CM.loadAutoForEdit({
    recipe: unrelated, edit_target_token: 'unrelated-root'
  }), true);
  staleGenerate();
  assert.strictEqual(updates.length, 0,
    'the old selected-line timer updated the newly loaded placed root');
  assert.strictEqual(builds, 0,
    'the old selected-line timer generated the replacement document');
});

test('Generate during a manual reflow builds that response and is then consumed', () => {
  const fresh = bootFreshSandbox('en-US');
  const plans = [];
  const builds = [];
  fresh.setTimeout = function (fn) { fn(); return 1; };
  fresh.clearTimeout = function () {};
  fresh.sketchup = {
    cm_plan_auto_layout(...args) { plans.push(args); },
    cm_build_auto_layout(...args) { builds.push(args); }
  };
  const create = fresh.document.getElementById('autoCreate');
  create.click = function () { create.fire('click'); };
  const recipe = JSON.parse(JSON.stringify(configuratorHostRecipe('base').recipe));
  recipe.runs[0].clear_length_mm = 3600;
  recipe.modules.find((entry) => entry.id === 'B-gap').width_mm = 3000;
  fresh.CM.setSelectedLineData({
    display_label: 'linear', topology: { label: 'linear' }, tolerances: {},
    runs: [{ id: 'A', clear_length_mm: 3600, origin_mm: [0, 0],
      direction: [1, 0], room_facing_normal: [0, -1] }]
  });
  fresh.document.getElementById('loadSelectedLines').fire('click');
  fresh.CM.receiveAutoRecipe(
    JSON.parse(JSON.stringify(recipe)), plans[0][3], { counts: {} }, false);
  fresh.__kcsAppTest.autoMarkManual(false);
  assert.strictEqual(fresh.__kcsAppTest.autoPending(), true);
  assert.strictEqual(fresh.CM.linePreviewToolbarAction('generate_selection'), true);
  fresh.CM.receiveAutoRecipe(
    JSON.parse(JSON.stringify(recipe)), plans[1][3], { counts: {} }, true);
  assert.strictEqual(builds.length, 1,
    'Generate intent was stranded instead of building the completed manual set');

  fresh.CM.autoBuildFinished(builds[0][5]);
  fresh.document.getElementById('autoRegenerate').fire('click');
  assert.strictEqual(plans.length, 3, 'the later Regenerate did not dispatch');
  fresh.CM.receiveAutoRecipe(
    JSON.parse(JSON.stringify(recipe)), plans[2][3], { counts: {} }, false);
  assert.strictEqual(builds.length, 1,
    'consumed manual Generate intent leaked into a later recommendation');
});

// The Configurator is where the 3D rail, selection and drop targets live, so it
// is the tab most likely to reach half-initialised state.
test('the Configurator tab survives a catalog reload while it is open', () => {
  sandbox.document.getElementById('workflowAuto').fire('click');
  sandbox.CM.load([{
    key: 'base_800_drawers', name: 'Base 800', category: 'Base', front: 'drawers',
    wmm: 800, hmm: 880, dmm: 619, unit: 'cm', ufactor: 10, udec: 1, drawers: 3
  }]);
  sandbox.document.getElementById('workflowCatalog').fire('click');
});

test('changing a recommendation control replans after a recipe arrives', () => {
  const calls = [];
  const previousTimeout = sandbox.setTimeout;
  sandbox.sketchup = {
    cm_plan_auto_layout(...args) { calls.push(args); }
  };
  // Run the debounce immediately for this behavior check. Startup keeps the
  // no-op timer above so this test does not depend on asynchronous DOM work.
  sandbox.setTimeout = function (fn) { fn(); return 1; };
  try {
    sandbox.document.getElementById('workflowAuto').fire('click');
    sandbox.CM.receiveAutoRecipe({
      schema_id: 'kcs.auto_layout_recipe', recipe_version: 2,
      runs: [{ id: 'A', kind: 'wall', clear_length_mm: 3000,
        levels: { base: { module_ids_start_to_end: ['A1'] } } }],
      modules: [{ id: 'A1', run_id: 'A', level: 'base', kind: 'storage', front: 'door',
        width_mm: 3000, height_mm: 880, depth_mm: 619, drawers: 0, shelves: 1 }],
      build_settings: { resolved_dimensions: { base_height_mm: 880, tall_height_mm: 2000,
        cabinet_depth_mm: 619, wall_cabinet_height_mm: 600, wall_cabinet_depth_mm: 389 } }
    }, sandbox.__kcsAppTest.autoPlanRequest(), { counts: {} }, false);
    calls.length = 0;

    const runLength = sandbox.document.getElementById('autoRunLength');
    runLength.value = '320';
    runLength.fire('input');
    assert.strictEqual(calls.length, 1,
      'the first recommendation must not disable later recommendation updates');
  } finally {
    sandbox.setTimeout = previousTimeout;
  }
});

test('a malformed planner response preserves the last usable Configurator draft', () => {
  const fresh = bootFreshSandbox('en-US');
  const api = fresh.__kcsAppTest;
  const recipe = configuratorHostRecipe('base').recipe;
  const calls = [];
  fresh.sketchup = { cm_plan_auto_layout(...args) { calls.push(args); } };
  fresh.setTimeout = function (fn) { fn(); return 1; };
  fresh.document.getElementById('workflowAuto').fire('click');
  assert.strictEqual(fresh.CM.receiveAutoRecipe(
    recipe, api.autoPlanRequest(), { counts: {} }, false), true);

  const runLength = fresh.document.getElementById('autoRunLength');
  runLength.value = '320';
  runLength.fire('input');
  assert.strictEqual(api.autoPending(), true, 'the test did not enter a pending planner state');
  const malformed = JSON.parse(JSON.stringify(recipe));
  malformed.modules[0].width_mm = 1e308;
  assert.strictEqual(fresh.CM.receiveAutoRecipe(
    malformed, api.autoPlanRequest(), { counts: {} }, false), false);
  assert.strictEqual(api.dmLoadedRecipe(), recipe,
    'a malformed planner callback replaced the last usable recipe');
  assert.strictEqual(api.autoPending(), false,
    'a malformed planner callback left the Configurator permanently pending');
  assert.match(api.autoPlanningError(), /could not be planned.*unsafe cabinet width_mm/i);
});

test('Configurator rejects storage counts that Builder would silently clamp', () => {
  const fresh = bootFreshSandbox('en-US');
  const api = fresh.__kcsAppTest;
  const shelves = JSON.parse(JSON.stringify(configuratorHostRecipe('base').recipe));
  shelves.modules[0].shelves = 7;
  assert.throws(() => api.assertConfiguratorRecipeShape(shelves),
    /unsafe cabinet shelves count/i);

  const drawers = JSON.parse(JSON.stringify(configuratorHostRecipe('base').recipe));
  drawers.modules[0].drawers = 9;
  assert.throws(() => api.assertConfiguratorRecipeShape(drawers),
    /unsafe cabinet drawers count/i);
});

test('planner callbacks accept only the current request and consume it once', () => {
  const fresh = bootFreshSandbox('en-US');
  const api = fresh.__kcsAppTest;
  const calls = [];
  const recipe = configuratorHostRecipe('base').recipe;
  fresh.sketchup = { cm_plan_auto_layout(...args) { calls.push(args); } };
  fresh.setTimeout = function (fn) { fn(); return 1; };
  fresh.document.getElementById('workflowAuto').fire('click');
  assert.strictEqual(calls.length, 1);
  const requestId = calls[0][3];
  assert.strictEqual(requestId, api.autoPlanRequest());
  assert.strictEqual(api.autoPending(), true);

  const future = JSON.parse(JSON.stringify(recipe));
  future.name = 'Unsolicited future result';
  assert.strictEqual(fresh.CM.receiveAutoRecipe(
    future, requestId + 1, { counts: {} }, false), false);
  assert.strictEqual(fresh.CM.autoRecipeError('Unsolicited future error', requestId + 1), false);
  assert.strictEqual(api.dmLoadedRecipe(), null,
    'an unissued future planner id replaced the pending document');
  assert.strictEqual(api.autoPending(), true,
    'an unissued future callback canceled the real pending request');

  assert.strictEqual(fresh.CM.receiveAutoRecipe(
    recipe, requestId, { counts: {} }, false), true);
  assert.strictEqual(api.dmLoadedRecipe(), recipe);
  const duplicate = JSON.parse(JSON.stringify(recipe));
  duplicate.name = 'Duplicate result';
  assert.strictEqual(fresh.CM.receiveAutoRecipe(
    duplicate, requestId, { counts: {} }, false), false);
  assert.strictEqual(fresh.CM.autoRecipeError('Late duplicate error', requestId), false);
  assert.strictEqual(api.dmLoadedRecipe(), recipe,
    'a duplicate callback overwrote edits after the accepted result');
  assert.strictEqual(api.autoPlanningError(), '',
    'a duplicate error poisoned an already accepted kitchen');
  assert.strictEqual(fresh.CM.receiveAutoRecipe(
    future, requestId + 1, { counts: {} }, false), false,
  'an unissued future id became valid after the current response was consumed');
  assert.strictEqual(fresh.CM.autoRecipeError(
    'Unissued post-response error', requestId + 1), false);
});

test('invalid auxiliary recommendation lengths stop before planner dispatch', () => {
  const fresh = bootFreshSandbox('en-US');
  const calls = [];
  fresh.sketchup = { cm_plan_auto_layout(...args) { calls.push(args); } };
  fresh.setTimeout = function (fn) { fn(); return 1; };
  const shape = fresh.document.getElementById('autoShape');
  const leftArm = fresh.document.getElementById('autoLegB');
  shape.value = 'l';
  leftArm.value = '100';

  fresh.document.getElementById('workflowAuto').fire('click');
  const api = fresh.__kcsAppTest;
  assert.strictEqual(calls.length, 0,
    'an invalid L arm reached the native planner');
  assert.strictEqual(api.autoPending(), false,
    'an input rejected before dispatch left the editor pending');
  assert.match(api.autoPlanningError(), /every wall run/i);
  assert.strictEqual(leftArm.min, '180',
    'the visible L-arm minimum disagrees with planner validation');

  leftArm.value = '180';
  leftArm.fire('input');
  assert.strictEqual(calls.length, 1,
    'correcting the L arm did not retry the recommendation');
  assert.strictEqual(JSON.parse(calls[0][0]).leg_b_length, 1800);
});

test('adding a cabinet after reload cannot reuse an existing generated module id', () => {
  const fresh = bootFreshSandbox('en-US');
  const recipe = {
    schema_id: 'kcs.auto_layout_recipe', recipe_version: 2,
    runs: [{ id: 'A', kind: 'wall', clear_length_mm: 1800,
      levels: { base: { module_ids_start_to_end: ['A-M1', 'A-gap'] } } }],
    modules: [
      { id: 'A-M1', run_id: 'A', level: 'base', kind: 'storage', front: 'door',
        width_mm: 600, height_mm: 880, depth_mm: 619, drawers: 0, shelves: 1 },
      { id: 'A-gap', run_id: 'A', level: 'base', kind: 'filler', front: 'open',
        width_mm: 1200, height_mm: 880, depth_mm: 619, drawers: 0, shelves: 0 }
    ],
    build_settings: { resolved_dimensions: { base_height_mm: 880,
      cabinet_depth_mm: 619, wall_cabinet_height_mm: 800,
      wall_cabinet_depth_mm: 389 } }
  };
  assert.strictEqual(fresh.CM.loadAutoForEdit({ recipe }), true);
  fresh.document.getElementById('autoAddModule').fire('click');
  const ids = recipe.modules.map((entry) => entry.id);
  assert.strictEqual(new Set(ids).size, ids.length,
    'the first post-reload Add created a duplicate module id');
  assert.ok(ids.includes('A-M2'), 'the id allocator did not advance past A-M1');
  const remainder = recipe.modules.find((entry) => entry.id === 'A-M2');
  assert.deepStrictEqual([remainder.kind, remainder.width_mm,
    remainder.height_mm, remainder.depth_mm], ['filler', 600, 880, 619],
  'the residual filler lost required manufacturing dimensions');
  assert.strictEqual(fresh.CM.loadConfiguratorConfig({
    schema_id: 'kcs.configurator_config', version: 1, recipe
  }), true, 'the Add action left a recipe that could not pass its own import gate');
});

test('adding to a full run uses that kitchen\'s configured base dimensions', () => {
  const fresh = bootFreshSandbox('en-US');
  const recipe = {
    schema_id: 'kcs.auto_layout_recipe', recipe_version: 2,
    runs: [{ id: 'A', kind: 'wall', clear_length_mm: 600,
      levels: { base: { cabinet_depth_mm: 650,
        module_ids_start_to_end: ['A1'] } } }],
    modules: [
      { id: 'A1', run_id: 'A', level: 'base', kind: 'storage', front: 'door',
        width_mm: 600, height_mm: 910, depth_mm: 650, drawers: 0, shelves: 1 }
    ],
    build_settings: { resolved_dimensions: { base_height_mm: 910,
      cabinet_depth_mm: 650, wall_cabinet_height_mm: 770,
      wall_cabinet_depth_mm: 360 } }
  };
  assert.strictEqual(fresh.CM.loadAutoForEdit({ recipe }), true);
  fresh.document.getElementById('autoAddModule').fire('click');
  const added = recipe.modules.find((entry) => entry.id === 'A-M1');
  assert.ok(added);
  assert.deepStrictEqual([added.height_mm, added.depth_mm], [910, 650],
    'Add reverted a configured kitchen to hard-coded default dimensions');
  assert.deepStrictEqual(recipe.runs[0].levels.base.module_ids_start_to_end,
    ['A1', 'A-M1'], 'Add resurrected the filler consumed while growing the full run');
  assert.strictEqual(fresh.CM.loadConfiguratorConfig({
    schema_id: 'kcs.configurator_config', version: 1, recipe
  }), true, 'adding to a full run left an exact recipe that could not be loaded or generated');
  fresh.document.getElementById('autoAddModule').fire('click');
  const reloadedRecipe = fresh.__kcsAppTest.dmLoadedRecipe();
  assert.deepStrictEqual(Array.from(reloadedRecipe.runs[0].levels.base.module_ids_start_to_end),
    ['A1', 'A-M1', 'A-M2'], 'a repeated full-run Add corrupted the ordered module graph');
  assert.strictEqual(fresh.CM.loadConfiguratorConfig({
    schema_id: 'kcs.configurator_config', version: 1, recipe: reloadedRecipe
  }), true, 'repeated full-run Add left an exact recipe that could not be loaded or generated');
});

test('a short placed run can be resized below the recommendation-only minimum', () => {
  const fresh = bootFreshSandbox('en-US');
  const calls = [];
  fresh.sketchup = { cm_plan_auto_layout(...args) { calls.push(args); } };
  fresh.setTimeout = function (fn) { fn(); return 1; };
  const recipe = {
    schema_id: 'kcs.auto_layout_recipe', recipe_version: 2,
    runs: [{ id: 'A', kind: 'wall', clear_length_mm: 1200,
      levels: { base: { module_ids_start_to_end: ['A1', 'AF'] } } }],
    modules: [
      { id: 'A1', run_id: 'A', level: 'base', kind: 'storage', front: 'door',
        width_mm: 600, height_mm: 880, depth_mm: 619, drawers: 0, shelves: 1 },
      { id: 'AF', run_id: 'A', level: 'base', kind: 'filler', front: 'open',
        width_mm: 600, height_mm: 880, depth_mm: 619, drawers: 0, shelves: 0 }
    ],
    build_settings: { resolved_dimensions: { base_height_mm: 880,
      cabinet_depth_mm: 619, wall_cabinet_height_mm: 800,
      wall_cabinet_depth_mm: 389 } }
  };
  assert.strictEqual(fresh.CM.loadAutoForEdit({
    recipe, edit_target_token: 'short-root'
  }), true);
  const length = fresh.document.getElementById('autoRunLength');
  assert.strictEqual(length.disabled, false);
  assert.strictEqual(length.min, '0.1');
  assert.strictEqual(fresh.document.getElementById('autoCreate').disabled, false);
  length.value = '130';
  length.fire('change');
  assert.strictEqual(recipe.runs[0].clear_length_mm, 1300,
    'the manual resize retained the planner\'s 1.8 m minimum');
  assert.strictEqual(recipe.modules.find((entry) => entry.id === 'AF').width_mm, 700);
  assert.strictEqual(calls.length, 1);
});

test('a manual straight kitchen keeps its run length editable and reflows it', () => {
  const calls = [];
  const previousTimeout = sandbox.setTimeout;
  sandbox.sketchup = {
    cm_plan_auto_layout(...args) { calls.push(args); }
  };
  sandbox.setTimeout = function (fn) { fn(); return 1; };
  try {
    sandbox.document.getElementById('workflowAuto').fire('click');
    sandbox.CM.receiveAutoRecipe({
      schema_id: 'kcs.auto_layout_recipe', recipe_version: 2,
      runs: [{ id: 'A', kind: 'wall', clear_length_mm: 3000,
        levels: { base: { module_ids_start_to_end: ['A1'] } } }],
      modules: [{ id: 'A1', run_id: 'A', level: 'base', kind: 'storage', front: 'door',
        width_mm: 3000, height_mm: 880, depth_mm: 619, drawers: 0, shelves: 1 }],
      build_settings: { resolved_dimensions: { base_height_mm: 880, tall_height_mm: 2000,
        cabinet_depth_mm: 619, wall_cabinet_height_mm: 600, wall_cabinet_depth_mm: 389 } }
    }, sandbox.__kcsAppTest.autoPlanRequest(), { counts: {} }, true);
    calls.length = 0;

    const runLength = sandbox.document.getElementById('autoRunLength');
    assert.strictEqual(runLength.disabled, false,
      'manual mode must not lock the length of a straight edited run');
    assert.strictEqual(sandbox.document.getElementById('autoShape').disabled, true,
      'topology controls remain locked for an edited lineup');

    runLength.value = '320';
    runLength.fire('change');
    assert.strictEqual(calls.length, 1, 'the resized manual recipe must be reflowed once');
    const payload = JSON.parse(calls[0][0]);
    assert.strictEqual(payload.recipe.runs[0].clear_length_mm, 3200);
    assert.ok(Array.isArray(payload.manual_runs), 'the edited lineup must stay manual');
    const total = payload.recipe.runs[0].levels.base.module_ids_start_to_end
      .reduce((sum, id) => sum + payload.recipe.modules.filter(m => m.id === id)[0].width_mm, 0);
    assert.strictEqual(total, 3200, 'new run space is represented by an exact filler');
    assert.strictEqual(payload.recipe.modules.filter(m => m.id === 'A1')[0].width_mm, 3000,
      'the existing cabinet is preserved rather than stretched');

    calls.length = 0;
    sandbox.document.getElementById('dmUndo').fire('click');
    assert.strictEqual(runLength.value, '300', 'undo must restore the visible length field');
    assert.strictEqual(sandbox.__kcsAppTest.dmActiveRecipe().runs[0].clear_length_mm, 3000,
      'undo must restore the recipe length too');

    calls.length = 0;
    runLength.value = '280';
    runLength.fire('change');
    assert.strictEqual(runLength.value, '300',
      'a shorter length with no filler must return to the last valid value');
    assert.strictEqual(calls.length, 0, 'a refused resize must not send an invalid recipe');
  } finally {
    sandbox.setTimeout = previousTimeout;
  }
});

test('an edited L keeps both length controls live and its world corner anchored', () => {
  const calls = [];
  const previousTimeout = sandbox.setTimeout;
  sandbox.sketchup = {
    cm_plan_auto_layout(...args) { calls.push(args); }
  };
  sandbox.setTimeout = function (fn) { fn(); return 1; };
  try {
    sandbox.document.getElementById('workflowAuto').fire('click');
    sandbox.document.getElementById('autoShape').value = 'l';
    sandbox.CM.receiveAutoRecipe({
      schema_id: 'kcs.auto_layout_recipe', recipe_version: 2, display_label: 'l',
      runs: [
        { id: 'A', source_run_id: 'A', kind: 'wall', origin_mm: [0, 0],
          direction: [1, 0], room_facing_normal: [0, -1], clear_length_mm: 3000,
          levels: { base: { module_ids_start_to_end: ['A1', 'AF'] } } },
        { id: 'B', source_run_id: 'B', kind: 'wall', origin_mm: [2381, 619],
          direction: [0, -1], room_facing_normal: [-1, 0], clear_length_mm: 2400,
          levels: { base: { module_ids_start_to_end: ['B1', 'BF'] } } }
      ],
      joins: [{ id: 'C1', type: 'inside_corner', run_ids: ['A', 'B'],
        run_ends: { A: 'end', B: 'start' },
        levels: { base: { takeoff_mm: { A: 0, B: 0 } } } }],
      modules: [
        { id: 'A1', run_id: 'A', level: 'base', kind: 'storage', front: 'door',
          width_mm: 2400, height_mm: 880, depth_mm: 619 },
        { id: 'AF', run_id: 'A', level: 'base', kind: 'filler', front: 'open',
          width_mm: 600, height_mm: 880, depth_mm: 619 },
        { id: 'B1', run_id: 'B', level: 'base', kind: 'storage', front: 'door',
          width_mm: 1800, height_mm: 880, depth_mm: 619 },
        { id: 'BF', run_id: 'B', level: 'base', kind: 'filler', front: 'open',
          width_mm: 600, height_mm: 880, depth_mm: 619 }
      ],
      build_settings: { resolved_dimensions: { base_height_mm: 880, tall_height_mm: 2000,
        cabinet_depth_mm: 619, wall_cabinet_height_mm: 600, wall_cabinet_depth_mm: 389 } }
    }, sandbox.__kcsAppTest.autoPlanRequest(), { counts: {} }, true);
    calls.length = 0;

    const mainLength = sandbox.document.getElementById('autoRunLength');
    const legLength = sandbox.document.getElementById('autoLegB');
    assert.strictEqual(mainLength.disabled, false);
    assert.strictEqual(legLength.disabled, false);
    assert.strictEqual(sandbox.document.getElementById('autoShape').disabled, true);

    mainLength.value = '360';
    mainLength.fire('change');
    assert.strictEqual(calls.length, 1);
    let payload = JSON.parse(calls[0][0]);
    assert.deepStrictEqual(Array.from(payload.recipe.runs[0].origin_mm), [-600, 0]);
    assert.deepStrictEqual(Array.from(payload.recipe.runs[1].origin_mm), [2381, 619]);

    legLength.value = '300';
    legLength.fire('change');
    assert.strictEqual(calls.length, 2);
    payload = JSON.parse(calls[1][0]);
    assert.strictEqual(payload.recipe.runs[1].clear_length_mm, 3000);
    assert.deepStrictEqual(Array.from(payload.recipe.runs[1].origin_mm), [2381, 619]);
  } finally {
    sandbox.setTimeout = previousTimeout;
  }
});

test('duplicating a cabinet extends a full run and inserts the copy beside it', () => {
  const calls = [];
  const previousTimeout = sandbox.setTimeout;
  sandbox.sketchup = {
    cm_plan_auto_layout(...args) { calls.push(args); }
  };
  sandbox.setTimeout = function (fn) { fn(); return 1; };
  try {
    sandbox.document.getElementById('workflowAuto').fire('click');
    sandbox.CM.receiveAutoRecipe({
      schema_id: 'kcs.auto_layout_recipe', recipe_version: 2,
      runs: [{ id: 'A', kind: 'wall', clear_length_mm: 3000,
        levels: {
          base: { module_ids_start_to_end: ['A1', 'A2', 'A3'] },
          wall: {
            cabinet_depth_mm: 389, mount_height_mm: 1480,
            reservations: [{ code: 'TALL_UNIT', interval_mm: [2400, 3000], over_module_id: 'A3' }],
            spans_mm: [[0, 2400]],
            module_ids_start_to_end: ['AW1', 'AW2', 'AW3'],
            alignment: { achieved: 'full' }
          }
        } }],
      modules: [
        { id: 'A1', run_id: 'A', level: 'base', kind: 'storage', front: 'drawers',
          width_mm: 600, height_mm: 880, depth_mm: 619, drawers: 3, shelves: 0 },
        { id: 'A2', run_id: 'A', level: 'base', kind: 'storage', front: 'door',
          width_mm: 1800, height_mm: 880, depth_mm: 619, drawers: 0, shelves: 1 },
        { id: 'A3', run_id: 'A', level: 'tall', kind: 'refrigeration', front: 'fridge_freezer',
          occupies_levels: ['base', 'wall'], width_mm: 600, height_mm: 2080, depth_mm: 619 },
        { id: 'AW1', run_id: 'A', level: 'wall', kind: 'storage', front: 'door',
          width_mm: 600, height_mm: 600, depth_mm: 389 },
        { id: 'AW2', run_id: 'A', level: 'wall', kind: 'storage', front: 'door',
          width_mm: 600, height_mm: 600, depth_mm: 389 },
        { id: 'AW3', run_id: 'A', level: 'wall', kind: 'storage', front: 'door',
          width_mm: 1200, height_mm: 600, depth_mm: 389 }
      ],
      build_settings: { resolved_dimensions: { base_height_mm: 880, tall_height_mm: 2080,
        cabinet_depth_mm: 619, wall_cabinet_height_mm: 600, wall_cabinet_depth_mm: 389 } }
    }, sandbox.__kcsAppTest.autoPlanRequest(), { counts: {} }, true);
    calls.length = 0;
    ['dmInspWidth', 'dmInspHeight', 'dmInspDepth'].forEach((id) => {
      sandbox.document.getElementById(id).parentNode = { style: {} };
    });

    sandbox.__kcsAppTest.dmDuplicateModule('A1');
    const recipe = sandbox.__kcsAppTest.dmActiveRecipe();
    const ids = recipe.runs[0].levels.base.module_ids_start_to_end;
    assert.deepStrictEqual(Array.from(ids), ['A1', 'CP1', 'A2', 'A3'],
      'the copy belongs directly after its source and later cabinets shift along');
    assert.strictEqual(recipe.runs[0].clear_length_mm, 3600,
      'a full run grows by the duplicate width instead of refusing the copy');
    assert.strictEqual(sandbox.document.getElementById('autoRunLength').value, '360');
    const copy = recipe.modules.filter(module => module.id === 'CP1')[0];
    assert.deepStrictEqual([copy.width_mm, copy.front, copy.drawers], [600, 'drawers', 3]);
    assert.deepStrictEqual(Array.from(recipe.runs[0].levels.wall.spans_mm,
      span => Array.from(span)), [[0, 3000]],
      'duplicating before a tall unit reframes the wall span around its new position');
    assert.deepStrictEqual(Array.from(recipe.runs[0].levels.wall.reservations[0].interval_mm), [3000, 3600],
      'the tall-unit reservation follows the shifted fridge');
    assert.strictEqual(calls.length, 1, 'the extended manual lineup is reflowed once');

    sandbox.document.getElementById('dmUndo').fire('click');
    const restored = sandbox.__kcsAppTest.dmActiveRecipe();
    assert.deepStrictEqual(Array.from(restored.runs[0].levels.base.module_ids_start_to_end),
      ['A1', 'A2', 'A3']);
    assert.strictEqual(restored.runs[0].clear_length_mm, 3000);
    assert.strictEqual(sandbox.document.getElementById('autoRunLength').value, '300');
  } finally {
    sandbox.setTimeout = previousTimeout;
  }
});

test('Configurator mirrors a refrigerator-to-sink spacing fallback in its controls', () => {
  const sinkGap = sandbox.document.getElementById('autoSinkGap');
  const ovenGap = sandbox.document.getElementById('autoOvenGap');
  sinkGap.value = 'one_cabinet';
  ovenGap.value = 'one_cabinet';
  sandbox.CM.receiveAutoRecipe({
    schema_id: 'kcs.auto_layout_recipe', recipe_version: 2,
    provenance: { layout_preferences: { sink_gap: 'adjacent', oven_sink_gap: 'one_cabinet' } },
    runs: [{ id: 'A', kind: 'wall', clear_length_mm: 3000,
      levels: { base: { module_ids_start_to_end: ['A1'] } } }],
    modules: [{ id: 'A1', run_id: 'A', level: 'base', kind: 'storage', front: 'door',
      width_mm: 3000, height_mm: 880, depth_mm: 619, drawers: 0, shelves: 1 }],
    build_settings: { resolved_dimensions: { base_height_mm: 880, tall_height_mm: 2000,
      cabinet_depth_mm: 619, wall_cabinet_height_mm: 800, wall_cabinet_depth_mm: 389 } }
  }, sandbox.__kcsAppTest.autoPlanRequest(), { counts: {} }, false);
  assert.strictEqual(sinkGap.value, 'adjacent',
    'the UI kept the infeasible one-cabinet sink spacing selected');
  assert.strictEqual(ovenGap.value, 'one_cabinet');
});

test('configurator destructive actions are guarded and a saved draft round-trips', () => {
  const recipe = {
    schema_id: 'kcs.auto_layout_recipe', recipe_version: 2, name: 'Saved kitchen',
    runs: [{ id: 'A', kind: 'wall', clear_length_mm: 3000,
      levels: { base: { module_ids_start_to_end: ['A1'] } } }],
    modules: [{ id: 'A1', run_id: 'A', level: 'base', kind: 'storage', front: 'door',
      width_mm: 3000, height_mm: 880, depth_mm: 619, drawers: 0, shelves: 1 }],
    build_settings: { resolved_dimensions: { base_height_mm: 880, tall_height_mm: 2000,
      cabinet_depth_mm: 619, wall_cabinet_height_mm: 800, wall_cabinet_depth_mm: 389 } }
  };
  let plans = 0;
  let saved = null;
  let loadedFromFile = 0;
  sandbox.sketchup = {
    cm_plan_auto_layout() { plans++; },
    cm_save_config(raw) { saved = JSON.parse(raw); },
    cm_load_config() { loadedFromFile++; }
  };
  sandbox.CM.receiveAutoRecipe(recipe, sandbox.__kcsAppTest.autoPlanRequest(), { counts: {} }, false);
  const previousConfirm = sandbox.confirm;
  let prompts = 0;
  sandbox.confirm = function () { prompts++; return false; };
  sandbox.document.getElementById('autoRegenerate').fire('click');
  assert.strictEqual(prompts, 1, 'regenerate must ask before discarding a recipe');
  assert.strictEqual(plans, 0, 'cancelled regenerate must not start a new plan');

  sandbox.confirm = function () { prompts++; return true; };
  sandbox.document.getElementById('autoSaveConfig').fire('click');
  assert.ok(saved, 'save bridge was not called');
  assert.strictEqual(saved.schema_id, 'kcs.configurator_config');
  assert.strictEqual(saved.recipe.schema_id, 'kcs.auto_layout_recipe');
  sandbox.document.getElementById('autoLoadConfig').fire('click');
  assert.strictEqual(loadedFromFile, 1, 'load bridge was not called');
  sandbox.CM.loadConfiguratorConfig(saved);
  assert.doesNotThrow(() => sandbox.CM.loadConfiguratorConfig(saved));
  sandbox.confirm = previousConfirm;
});

test('malformed configuration loads are transactional and schema flags cannot reroute a draft', () => {
  const fresh = bootFreshSandbox('en-US');
  chooseDetailedInteriors(fresh);
  const recipe = {
    schema_id: 'kcs.auto_layout_recipe', recipe_version: 2, name: 'Retained draft',
    runs: [{ id: 'A', kind: 'wall', clear_length_mm: 1200,
      levels: { base: { module_ids_start_to_end: ['A1'] } } }],
    modules: [{ id: 'A1', run_id: 'A', level: 'base', kind: 'storage', front: 'door',
      width_mm: 1200, height_mm: 880, depth_mm: 619, drawers: 0, shelves: 1 }],
    build_settings: { resolved_dimensions: { base_height_mm: 880, tall_height_mm: 2000,
      cabinet_depth_mm: 619, wall_cabinet_height_mm: 800, wall_cabinet_depth_mm: 389 } }
  };
  assert.strictEqual(fresh.CM.loadAutoForEdit({
    recipe, run_length: 1200, shape: 'straight', edit_target_token: 'retained-target'
  }), true);
  const api = fresh.__kcsAppTest;
  ['dmInspWidth', 'dmInspHeight', 'dmInspDepth'].forEach((id) => {
    fresh.document.getElementById(id).parentNode = makeEl('label');
  });
  api.dmSelectOnly('A1');
  api.dmSetOpenAmount(['A1'], 100);
  assert.deepStrictEqual(JSON.parse(JSON.stringify(api.historyDepths())), { undo: 1, redo: 0 });

  const malformed = {
    schema_id: 'kcs.configurator_config', version: 1, manual: true,
    recipe: {
      schema_id: 'kcs.auto_layout_recipe', recipe_version: 2,
      runs: [null], modules: []
    }
  };
  assert.strictEqual(fresh.CM.loadConfiguratorConfig(malformed), false);
  assert.strictEqual(api.dmLoadedRecipe(), recipe,
    'a rejected file replaced the retained recipe before validation finished');
  assert.strictEqual(api.autoEditing(), true,
    'a rejected file ended the placed-root edit session');
  assert.strictEqual(api.autoEditTargetToken(), 'retained-target');
  assert.deepStrictEqual(JSON.parse(JSON.stringify(api.historyDepths())), { undo: 1, redo: 0 },
    'a rejected file cleared the retained document history');

  assert.strictEqual(fresh.CM.loadConfiguratorConfig({
    schema_id: 'kcs.configurator_config', version: 1,
    freeform: true, recipe: JSON.parse(JSON.stringify(recipe))
  }), false, 'a contradictory freeform flag rerouted an Auto recipe');
  assert.strictEqual(api.dmLoadedRecipe(), recipe);
  assert.strictEqual(api.autoEditTargetToken(), 'retained-target');

  assert.strictEqual(fresh.CM.loadConfiguratorConfig({
    schema_id: 'kcs.configurator_config', version: 1.5, recipe
  }), false, 'a fractional config version was accepted as version 1');
  const unsafeRun = JSON.parse(JSON.stringify(recipe));
  unsafeRun.runs[0].clear_length_mm = 1e308;
  assert.strictEqual(fresh.CM.loadConfiguratorConfig({
    schema_id: 'kcs.configurator_config', version: 1, recipe: unsafeRun
  }), false, 'an effectively infinite run reached the workspace');
  const unsafeOrigin = JSON.parse(JSON.stringify(recipe));
  unsafeOrigin.runs[0].origin_mm = [1000000001, 0];
  assert.strictEqual(fresh.CM.loadConfiguratorConfig({
    schema_id: 'kcs.configurator_config', version: 1, recipe: unsafeOrigin
  }), false, 'an unsafe finite origin reached preview transform calculations');
  assert.strictEqual(fresh.CM.loadConfiguratorConfig({
    schema_id: 'kcs.configurator_config', version: 1, recipe,
    request: { run_length: 1e308 }
  }), false, 'unsafe restored controls were accepted for a later regenerate');
  const badRows = JSON.parse(JSON.stringify(recipe));
  badRows.modules[0].front = 'custom';
  badRows.modules[0].rows = [{ type: 'door', height: 700 }];
  assert.strictEqual(fresh.CM.loadConfiguratorConfig({
    schema_id: 'kcs.configurator_config', version: 1, recipe: badRows
  }), false, 'custom rows that do not fill the cabinet body reached the workspace');
  const shortOvenRow = JSON.parse(JSON.stringify(recipe));
  shortOvenRow.modules[0].front = 'custom';
  shortOvenRow.modules[0].rows = [
    { type: 'oven', height: 100 }, { type: 'door', height: 700 }
  ];
  assert.strictEqual(fresh.CM.loadConfiguratorConfig({
    schema_id: 'kcs.configurator_config', version: 1, recipe: shortOvenRow
  }), false, 'an oven row too short for Builder reached the Configurator workspace');
  const orphanedModule = JSON.parse(JSON.stringify(recipe));
  orphanedModule.runs[0].levels.base.module_ids_start_to_end = [];
  assert.strictEqual(fresh.CM.loadConfiguratorConfig({
    schema_id: 'kcs.configurator_config', version: 1, recipe: orphanedModule
  }), false, 'an Auto module omitted from every ordered run band was accepted');
  const staleBandId = JSON.parse(JSON.stringify(recipe));
  staleBandId.runs[0].levels.base.module_ids_start_to_end = ['A1', 'deleted-filler'];
  assert.strictEqual(fresh.CM.loadConfiguratorConfig({
    schema_id: 'kcs.configurator_config', version: 1, recipe: staleBandId
  }), false, 'an Auto run band naming a deleted module was accepted');
  const duplicatedBandId = JSON.parse(JSON.stringify(recipe));
  duplicatedBandId.runs[0].levels.base.module_ids_start_to_end = ['A1', 'A1'];
  assert.strictEqual(fresh.CM.loadConfiguratorConfig({
    schema_id: 'kcs.configurator_config', version: 1, recipe: duplicatedBandId
  }), false, 'one Auto module was accepted twice in the ordered run graph');
  const shortBaseBand = JSON.parse(JSON.stringify(recipe));
  configuratorModule(shortBaseBand, 'A1').width_mm = 1199;
  assert.strictEqual(fresh.CM.loadConfiguratorConfig({
    schema_id: 'kcs.configurator_config', version: 1, recipe: shortBaseBand
  }), false, 'an Auto base row leaving an unowned gap was accepted');
  const overflowingBaseBand = JSON.parse(JSON.stringify(recipe));
  configuratorModule(overflowingBaseBand, 'A1').width_mm = 1201;
  assert.strictEqual(fresh.CM.loadConfiguratorConfig({
    schema_id: 'kcs.configurator_config', version: 1, recipe: overflowingBaseBand
  }), false, 'an Auto base row extending through the run end was accepted');
  const shortWallSpan = structuralWallBlindRecipe();
  configuratorModule(shortWallSpan, 'BW1').width_mm = 229;
  assert.strictEqual(fresh.CM.loadConfiguratorConfig({
    schema_id: 'kcs.configurator_config', version: 1, recipe: shortWallSpan
  }), false, 'an underfilled Auto wall span was accepted');
  const overflowingWallSpan = structuralWallBlindRecipe();
  configuratorModule(overflowingWallSpan, 'BW1').width_mm = 231;
  assert.strictEqual(fresh.CM.loadConfiguratorConfig({
    schema_id: 'kcs.configurator_config', version: 1, recipe: overflowingWallSpan
  }), false, 'an overflowing Auto wall span was accepted');
  const strandedWallModule = structuralWallBlindRecipe();
  strandedWallModule.runs[1].levels.wall.spans_mm = [];
  assert.strictEqual(fresh.CM.loadConfiguratorConfig({
    schema_id: 'kcs.configurator_config', version: 1, recipe: strandedWallModule
  }), false, 'an Auto wall cabinet outside every declared span was accepted');
  const reservedWallSpan = structuralWallBlindRecipe();
  reservedWallSpan.runs[1].levels.wall.reservations = [{
    code: 'TALL_UNIT', interval_mm: [400, 500]
  }];
  assert.strictEqual(fresh.CM.loadConfiguratorConfig({
    schema_id: 'kcs.configurator_config', version: 1, recipe: reservedWallSpan
  }), false, 'an Auto wall span overlapping a reserved interval was accepted');
  const outsideWallTakeoff = structuralWallBlindRecipe();
  outsideWallTakeoff.runs[1].levels.wall.spans_mm = [[388, 618]];
  assert.strictEqual(fresh.CM.loadConfiguratorConfig({
    schema_id: 'kcs.configurator_config', version: 1, recipe: outsideWallTakeoff
  }), false, 'an Auto wall span crossed its structural corner takeoff');
  const lowAutoWallMount = structuralWallBlindRecipe();
  lowAutoWallMount.runs[0].levels.wall.mount_height_mm = 1300;
  assert.strictEqual(fresh.CM.loadConfiguratorConfig({
    schema_id: 'kcs.configurator_config', version: 1, recipe: lowAutoWallMount
  }), false, 'an Auto wall run below the minimum worktop clearance was accepted');
  const zeroAutoBandDepth = JSON.parse(JSON.stringify(recipe));
  zeroAutoBandDepth.runs[0].levels.base.cabinet_depth_mm = 0;
  assert.strictEqual(fresh.CM.loadConfiguratorConfig({
    schema_id: 'kcs.configurator_config', version: 1, recipe: zeroAutoBandDepth
  }), false, 'an Auto run band with a non-buildable cabinet depth was accepted');
  const missingAutoRunKind = JSON.parse(JSON.stringify(recipe));
  delete missingAutoRunKind.runs[0].kind;
  assert.strictEqual(fresh.CM.loadConfiguratorConfig({
    schema_id: 'kcs.configurator_config', version: 1, recipe: missingAutoRunKind
  }), false, 'an Auto run without its required kind was silently treated as a wall');
  const incompleteAutoIsland = JSON.parse(JSON.stringify(recipe));
  incompleteAutoIsland.runs.push({
    id: 'I1', kind: 'island', clear_length_mm: 1200,
    origin_mm: [0, 1800], direction: [1, 0], levels: {}
  });
  assert.strictEqual(fresh.CM.loadConfiguratorConfig({
    schema_id: 'kcs.configurator_config', version: 1, recipe: incompleteAutoIsland
  }), false, 'an Auto island without its embedded recipe and footprint was accepted');
  const unsafeAutoIsland = JSON.parse(JSON.stringify(recipe));
  unsafeAutoIsland.runs.push({
    id: 'I1', kind: 'island', clear_length_mm: 1200,
    origin_mm: [0, 1800], direction: [1, 0],
    embedded_recipe: { schema_id: 'kcs.island_recipe', recipe_version: 1 },
    footprint_mm: { width: 1200, depth: 900 },
    clearance_envelope_mm: { front: 1000, back: 1000, left: 1000, right: 1000 }
  });
  assert.doesNotThrow(() => fresh.__kcsAppTest.assertConfiguratorRecipeShape(unsafeAutoIsland));
  const nonFiniteIslandEnvelope = JSON.parse(JSON.stringify(unsafeAutoIsland));
  nonFiniteIslandEnvelope.runs[1].clearance_envelope_mm.front = Infinity;
  assert.throws(() => fresh.__kcsAppTest.assertConfiguratorRecipeShape(nonFiniteIslandEnvelope),
    /unsafe clearance envelope/, 'an Auto island accepted a non-finite clearance envelope');
  const incompleteIslandEnvelope = JSON.parse(JSON.stringify(unsafeAutoIsland));
  delete incompleteIslandEnvelope.runs[1].clearance_envelope_mm.right;
  assert.throws(() => fresh.__kcsAppTest.assertConfiguratorRecipeShape(incompleteIslandEnvelope),
    /unsafe clearance envelope/, 'an Auto island accepted an incomplete clearance envelope');
  const unknownFreeformNormalStatus = fresh.KCSFreeform.sceneFromRecipe(
    configuratorHostRecipe('base').recipe
  );
  unknownFreeformNormalStatus.runs[0].room_facing_normal_status = 'probably';
  assert.throws(() => fresh.__kcsAppTest.assertConfiguratorRecipeShape(
    unknownFreeformNormalStatus
  ), /unknown room-facing-normal status/,
  'a Free Design scene accepted an unknown room-facing-normal status');
  const unknownAutoJoin = parallelAutoCollisionRecipe(false);
  unknownAutoJoin.joins = [{
    id: 'bad-auto-join', type: 'octagon', run_ids: ['A', 'B'],
    run_ends: { A: 'end', B: 'start' },
    levels: { base: { takeoff_mm: { A: 0, B: 0 } } }
  }];
  assert.strictEqual(fresh.CM.loadConfiguratorConfig({
    schema_id: 'kcs.configurator_config', version: 1, recipe: unknownAutoJoin
  }), false, 'an Auto recipe with an unknown join type was accepted');
  const unknownAutoJoinRun = parallelAutoCollisionRecipe(false);
  unknownAutoJoinRun.joins = [{
    id: 'bad-auto-run', type: 'inside_corner', run_ids: ['A', 'missing'],
    run_ends: { A: 'end', missing: 'start' },
    levels: { base: { takeoff_mm: { A: 0, missing: 0 } } }
  }];
  assert.strictEqual(fresh.CM.loadConfiguratorConfig({
    schema_id: 'kcs.configurator_config', version: 1, recipe: unknownAutoJoinRun
  }), false, 'an Auto join referencing an unknown run was accepted');
  const missingBuildSettings = JSON.parse(JSON.stringify(recipe));
  missingBuildSettings.build_settings = 'default';
  assert.strictEqual(fresh.CM.loadConfiguratorConfig({
    schema_id: 'kcs.configurator_config', version: 1, recipe: missingBuildSettings
  }), false, 'non-object Auto build settings were accepted');
  const malformedBuilderOptions = JSON.parse(JSON.stringify(recipe));
  malformedBuilderOptions.build_settings.builder_options = ['not', 'an', 'object'];
  assert.strictEqual(fresh.CM.loadConfiguratorConfig({
    schema_id: 'kcs.configurator_config', version: 1, recipe: malformedBuilderOptions
  }), false, 'non-object Builder options were accepted');
  const zeroResolvedDimension = JSON.parse(JSON.stringify(recipe));
  zeroResolvedDimension.build_settings.resolved_dimensions.worktop_thickness_mm = 0;
  assert.strictEqual(fresh.CM.loadConfiguratorConfig({
    schema_id: 'kcs.configurator_config', version: 1, recipe: zeroResolvedDimension
  }), false, 'an explicitly zero required resolved dimension was accepted');
  const conflictingWorktop = JSON.parse(JSON.stringify(recipe));
  conflictingWorktop.build_settings.resolved_dimensions.worktop_thickness_mm = 38;
  conflictingWorktop.surfaces = { worktop: { thickness_mm: 20 } };
  assert.strictEqual(fresh.CM.loadConfiguratorConfig({
    schema_id: 'kcs.configurator_config', version: 1, recipe: conflictingWorktop
  }), false, 'conflicting worktop thickness authorities were accepted');
  const unjoinedPeninsula = JSON.parse(JSON.stringify(recipe));
  unjoinedPeninsula.runs[0].kind = 'peninsula';
  assert.strictEqual(fresh.CM.loadConfiguratorConfig({
    schema_id: 'kcs.configurator_config', version: 1, recipe: unjoinedPeninsula
  }), false, 'an Auto peninsula without its structural join was accepted');
  const malformedWallSpans = structuralWallBlindRecipe();
  malformedWallSpans.runs[0].levels.wall.spans_mm = 'all';
  assert.strictEqual(fresh.CM.loadConfiguratorConfig({
    schema_id: 'kcs.configurator_config', version: 1, recipe: malformedWallSpans
  }), false, 'a non-array Auto wall span list was accepted');
  const malformedEmptySpanReservation = structuralWallBlindRecipe();
  malformedEmptySpanReservation.runs[0].levels.wall.spans_mm = [];
  malformedEmptySpanReservation.runs[0].levels.wall.module_ids_start_to_end = [];
  malformedEmptySpanReservation.modules = malformedEmptySpanReservation.modules.filter(
    module => module.id !== 'C1W');
  malformedEmptySpanReservation.runs[0].levels.wall.reservations = [{
    code: 'MYSTERY', interval_mm: [0, 100]
  }];
  assert.strictEqual(fresh.CM.loadConfiguratorConfig({
    schema_id: 'kcs.configurator_config', version: 1,
    recipe: malformedEmptySpanReservation
  }), false, 'a malformed reservation behind an empty Auto wall span list was accepted');
  const malformedAlignment = structuralWallBlindRecipe();
  malformedAlignment.runs[0].levels.wall.alignment = {
    policy: 'snap_everything', achieved: 'full', exceptions: []
  };
  assert.strictEqual(fresh.CM.loadConfiguratorConfig({
    schema_id: 'kcs.configurator_config', version: 1, recipe: malformedAlignment
  }), false, 'unknown Auto wall-alignment metadata was accepted');
  assert.strictEqual(api.dmLoadedRecipe(), recipe,
    'an unsafe numeric payload partially replaced the retained draft');

  const verticalAuto = configuratorHostRecipe('wall').recipe;
  verticalAuto.build_settings.resolved_dimensions.worktop_thickness_mm = 38;
  Object.assign(configuratorModule(verticalAuto, 'B-gap'), {
    kind: 'storage', front: 'door', height_mm: 1600, shelves: 1
  });
  assert.strictEqual(fresh.CM.loadConfiguratorConfig({
    schema_id: 'kcs.configurator_config', version: 1, recipe: verticalAuto
  }), false, 'an Auto base cabinet was allowed to intersect its wall band');

  const upstandAuto = configuratorHostRecipe('wall').recipe;
  upstandAuto.build_settings.resolved_dimensions.worktop_thickness_mm = 38;
  Object.assign(configuratorModule(upstandAuto, 'B-gap'), {
    kind: 'storage', front: 'door', shelves: 1,
    finishing_parts: {
      left_side: 'none', right_side: 'none', panel_thickness_mm: 19,
      upstand: true, upstand_height_mm: 600, upstand_thickness_mm: 20
    }
  });
  assert.strictEqual(fresh.CM.loadConfiguratorConfig({
    schema_id: 'kcs.configurator_config', version: 1, recipe: upstandAuto
  }), false, 'an Auto upstand was allowed to intersect its wall band');
  assert.strictEqual(api.dmLoadedRecipe(), recipe,
    'a rejected physical Auto collision replaced the retained draft');
});

test('portable configurations keep Free Design runs up to its own safety ceiling', () => {
  const fresh = bootFreshSandbox('en-US');
  const source = configuratorHostRecipe('base').recipe;
  const scene = fresh.KCSFreeform.reshape(
    fresh.KCSFreeform.sceneFromRecipe(source), 'straight', { back: 60000 }
  );
  const config = {
    schema_id: 'kcs.configurator_config', version: 1, freeform: true,
    recipe: scene,
    request: { run_length: 60000, shape: 'straight', seed: 0 }
  };
  assert.strictEqual(fresh.CM.loadConfiguratorConfig(config), true);
  const acceptedScene = fresh.__kcsAppTest.dmLoadedRecipe();
  config.request.run_length = 60001;
  assert.strictEqual(fresh.CM.loadConfiguratorConfig(config), false,
    'a Free Design planning snapshot exceeded its 60000 mm safety ceiling');
  assert.strictEqual(fresh.__kcsAppTest.dmLoadedRecipe(), acceptedScene,
    'a rejected long-run request replaced the accepted Free Design scene');
});

test('portable Free Design files reject disconnected joins, escaped regions, and cross-run collisions', () => {
  const fresh = bootFreshSandbox('en-US');
  const source = fresh.KCSFreeform.sceneFromRecipe(configuratorHostRecipe('base').recipe);
  const gScene = fresh.KCSFreeform.reshape(source, 'g', {
    back: 3000, leg: 2600, right: 2600, peninsula: 1000
  });
  const configFor = (recipe) => ({
    schema_id: 'kcs.configurator_config', version: 1, freeform: true, recipe
  });
  assert.strictEqual(fresh.CM.loadConfiguratorConfig(configFor(gScene)), true);
  const retained = fresh.__kcsAppTest.dmLoadedRecipe();

  const disconnected = JSON.parse(JSON.stringify(gScene));
  disconnected.joins.find((join) => join.id === 'P1').run_ends.D = 'start';
  assert.strictEqual(fresh.CM.loadConfiguratorConfig(configFor(disconnected)), false,
    'a peninsula endpoint detached from its parent run was accepted');

  const missingTakeoffs = JSON.parse(JSON.stringify(gScene));
  delete missingTakeoffs.joins[0].levels.base.takeoff_mm;
  assert.strictEqual(fresh.CM.loadConfiguratorConfig(configFor(missingTakeoffs)), false,
    'a join without manufacturing takeoffs was accepted');

  const missingPeninsulaJoin = JSON.parse(JSON.stringify(gScene));
  missingPeninsulaJoin.joins = missingPeninsulaJoin.joins.filter((join) => join.id !== 'P1');
  assert.strictEqual(fresh.CM.loadConfiguratorConfig(configFor(missingPeninsulaJoin)), false,
    'a peninsula without its build join was accepted');

  const scaledFrame = JSON.parse(JSON.stringify(gScene));
  scaledFrame.runs[0].direction = scaledFrame.runs[0].direction.map((value) => value * 2);
  assert.strictEqual(fresh.CM.loadConfiguratorConfig(configFor(scaledFrame)), false,
    'a non-unit run frame that would scale cabinet geometry was accepted');

  const escapedRegion = JSON.parse(JSON.stringify(gScene));
  escapedRegion.open_regions = [{
    run_id: 'A', level: 'base', position_mm: 2550, width_mm: 100
  }];
  assert.strictEqual(fresh.CM.loadConfiguratorConfig(configFor(escapedRegion)), false,
    'a dismissed guide region outside its run was accepted');

  const peninsulaRun = gScene.runs.find((run) => run.kind === 'peninsula');
  const wallRegionOnPeninsula = JSON.parse(JSON.stringify(gScene));
  wallRegionOnPeninsula.open_regions = [{
    run_id: peninsulaRun.id, level: 'wall',
    position_mm: Number(peninsulaRun.start_clearance_mm) || 0, width_mm: 50
  }];
  assert.strictEqual(fresh.CM.loadConfiguratorConfig(configFor(wallRegionOnPeninsula)), false,
    'a dismissed wall recommendation was accepted on a peninsula');

  const regionBehindCabinet = fresh.KCSFreeform.insert(
    gScene,
    fresh.KCSFreeform.placementFromCard(gScene, {
      category: 'Base', front: 'door', wmm: 300, name: 'Occupied dismissal'
    }, 'occupied-dismissal'),
    'A', Number(gScene.runs.find((run) => run.id === 'A').start_clearance_mm) || 0
  );
  assert.ok(regionBehindCabinet);
  const occupiedEntry = regionBehindCabinet.placements.find(
    (entry) => entry.id === 'occupied-dismissal');
  regionBehindCabinet.open_regions = [{
    run_id: occupiedEntry.run_id, level: 'base',
    position_mm: occupiedEntry.position_mm, width_mm: occupiedEntry.width_mm
  }];
  assert.strictEqual(fresh.CM.loadConfiguratorConfig(configFor(regionBehindCabinet)), false,
    'a dismissed recommendation hidden behind a real cabinet was accepted');

  const wallPlacementOnPeninsula = JSON.parse(JSON.stringify(gScene));
  wallPlacementOnPeninsula.placements = [{
    id: 'bad-wall', run_id: peninsulaRun.id, level: 'wall',
    kind: 'storage', front: 'door',
    position_mm: Number(peninsulaRun.start_clearance_mm) || 0,
    width_mm: 50, height_mm: 600, depth_mm: 389, drawers: 0, shelves: 1
  }];
  assert.strictEqual(fresh.CM.loadConfiguratorConfig(configFor(wallPlacementOnPeninsula)), false,
    'a wall cabinet was accepted on a peninsula without a wall band');

  const lowWallMount = JSON.parse(JSON.stringify(gScene));
  lowWallMount.runs.find((run) => run.kind === 'wall')
    .levels.wall.mount_height_mm = 1300;
  assert.strictEqual(fresh.CM.loadConfiguratorConfig(configFor(lowWallMount)), false,
    'a wall run below the minimum worktop clearance was accepted');

  const verticalScene = fresh.KCSFreeform.reshape(source, 'straight', { back: 3000 });
  const tallBase = fresh.KCSFreeform.placementFromCard(verticalScene, {
    category: 'Base', front: 'door', wmm: 600, hmm: 1600, dmm: 619,
    name: 'Tall custom base'
  }, 'VB1');
  const lowWall = fresh.KCSFreeform.placementFromCard(verticalScene, {
    category: 'Wall', front: 'door', wmm: 600, hmm: 800, dmm: 389,
    name: 'Overlapping wall'
  }, 'VW1');
  Object.assign(tallBase, { run_id: 'A', position_mm: 0, height_mm: 1600 });
  Object.assign(lowWall, { run_id: 'A', position_mm: 0 });
  verticalScene.placements = [tallBase, lowWall];
  assert.strictEqual(fresh.CM.loadConfiguratorConfig(configFor(verticalScene)), false,
    'a wall cabinet intersecting a tall custom base envelope was accepted');

  const upstandScene = fresh.KCSFreeform.reshape(source, 'straight', { back: 3000 });
  const upstandBase = fresh.KCSFreeform.placementFromCard(upstandScene, {
    category: 'Base', front: 'door', wmm: 600, hmm: 880, dmm: 619,
    name: 'Tall upstand', opts: { upstand: true, upstand_height: 600 }
  }, 'UB1');
  const wallAboveUpstand = fresh.KCSFreeform.placementFromCard(upstandScene, {
    category: 'Wall', front: 'door', wmm: 600, hmm: 800, dmm: 389,
    name: 'Wall over upstand'
  }, 'UW1');
  Object.assign(upstandBase, { run_id: 'A', position_mm: 0 });
  Object.assign(wallAboveUpstand, { run_id: 'A', position_mm: 0 });
  upstandScene.placements = [upstandBase, wallAboveUpstand];
  assert.strictEqual(fresh.CM.loadConfiguratorConfig(configFor(upstandScene)), false,
    'a tall rear upstand intersecting a wall cabinet was accepted');

  const lScene = fresh.KCSFreeform.reshape(source, 'l', { back: 3000, leg: 2600 });
  const owner = fresh.KCSFreeform.placementFromCard(lScene, {
    category: 'Base', front: 'door', wmm: 600, dmm: 700, name: 'Deep owner'
  }, 'A1');
  const neighbour = fresh.KCSFreeform.placementFromCard(lScene, {
    category: 'Base', front: 'door', wmm: 600, dmm: 619, name: 'Neighbour'
  }, 'B1');
  Object.assign(owner, { run_id: 'A', position_mm: 2400, depth_mm: 700 });
  Object.assign(neighbour, { run_id: 'B', position_mm: 625 });
  lScene.placements = [owner, neighbour];
  assert.strictEqual(fresh.CM.loadConfiguratorConfig(configFor(lScene)), false,
    'perpendicular cabinet footprints were allowed to intersect');
  assert.strictEqual(fresh.__kcsAppTest.dmLoadedRecipe(), retained,
    'a rejected Free Design file replaced the retained scene');
});

test('Free Design cabinet-menu replacements cannot create a cross-run collision', () => {
  const fresh = bootFreshSandbox('en-US');
  const api = fresh.__kcsAppTest;
  const source = fresh.KCSFreeform.sceneFromRecipe(configuratorHostRecipe('base').recipe);
  let scene = fresh.KCSFreeform.reshape(source, 'l', { back: 3000, leg: 2600 });
  const owner = fresh.KCSFreeform.placementFromCard(scene, {
    category: 'Base', front: 'door', wmm: 600, name: 'Corner owner'
  }, 'A1');
  scene = fresh.KCSFreeform.insert(scene, owner, 'A', 2400);
  const neighbour = fresh.KCSFreeform.placementFromCard(scene, {
    category: 'Base', front: 'door', wmm: 600, name: 'Corner neighbour'
  }, 'B1');
  scene = fresh.KCSFreeform.insert(scene, neighbour, 'B', 625);
  assert.ok(scene, 'the standard-depth corner fixture should be valid');
  assert.strictEqual(fresh.CM.loadConfiguratorConfig({
    schema_id: 'kcs.configurator_config', version: 1,
    freeform: true, recipe: scene
  }), true);

  const washingMachine = CONTEXT_MENU_CONTRACT.base_replacements.find((item) =>
    item.front === 'freestanding_washing_machine_600');
  const adapter = api.dmConfiguratorStandaloneAdapter('A1');
  assert.ok(adapter && washingMachine);
  assert.strictEqual(adapter.applyProduct(washingMachine, true), false,
    'the shared cabinet menu accepted a deeper product across the corner');
  const retained = api.dmLoadedRecipe().placements.find((entry) => entry.id === 'A1');
  assert.deepStrictEqual([retained.front, retained.depth_mm], ['door', 619],
    'a refused fixed-product replacement partially changed the host cabinet');
  assert.deepStrictEqual(JSON.parse(JSON.stringify(api.historyDepths())), { undo: 0, redo: 0 },
    'a refused fixed-product replacement polluted undo history');

  api.dmSetFinishingPart('B1', 'left_side', 'end');
  const retainedNeighbour = api.dmLoadedRecipe().placements.find((entry) => entry.id === 'B1');
  assert.strictEqual(retainedNeighbour.finishing_parts, undefined,
    'an end panel was allowed to cross the perpendicular corner cabinet');
  assert.deepStrictEqual(JSON.parse(JSON.stringify(api.historyDepths())), { undo: 0, redo: 0 },
    'a refused cross-run finishing panel polluted undo history');

  const hoodScene = fresh.KCSFreeform.sceneFromRecipe({
    schema_id: 'kcs.auto_layout_recipe', shape: 'straight',
    build_settings: { resolved_dimensions: {
      base_height_mm: 880, cabinet_depth_mm: 619,
      wall_cabinet_height_mm: 800, wall_cabinet_depth_mm: 389,
      wall_mount_height_mm: 1500, worktop_thickness_mm: 38
    } },
    runs: [
      { id: 'A', kind: 'wall', clear_length_mm: 1800,
        origin_mm: [0, 0], direction: [1, 0], room_facing_normal: [0, -1],
        levels: { base: { cabinet_depth_mm: 619 }, wall: { mount_height_mm: 1500 } } },
      { id: 'B', kind: 'wall', clear_length_mm: 1800,
        origin_mm: [0, 0], direction: [1, 0], room_facing_normal: [0, -1],
        levels: { base: { cabinet_depth_mm: 619 }, wall: { mount_height_mm: 1500 } } }
    ], joins: []
  });
  const wallHost = fresh.KCSFreeform.placementFromCard(hoodScene, {
    category: 'Wall', front: 'door', wmm: 600, hmm: 800, dmm: 389,
    name: 'Exterior hood host'
  }, 'WH1');
  const tallObstacle = fresh.KCSFreeform.placementFromCard(hoodScene, {
    category: 'Base', front: 'door', wmm: 600, hmm: 2000, dmm: 150,
    name: 'Shallow tall obstacle'
  }, 'BO1');
  Object.assign(wallHost, { run_id: 'A', position_mm: 0 });
  Object.assign(tallObstacle, {
    run_id: 'B', position_mm: 0, height_mm: 2000, depth_mm: 150
  });
  hoodScene.placements = [wallHost, tallObstacle];
  assert.strictEqual(fresh.CM.loadConfiguratorConfig({
    schema_id: 'kcs.configurator_config', version: 1,
    freeform: true, recipe: hoodScene
  }), true, 'the standard-depth wall host fixture should be valid');
  const exteriorHood = CONTEXT_MENU_CONTRACT.wall_hoods.find((item) =>
    item.front === 'wall_mounted_hood_598');
  assert.ok(exteriorHood);
  const wallAdapter = api.dmConfiguratorStandaloneAdapter('WH1');
  assert.strictEqual(wallAdapter.applyProduct(exteriorHood, true), false,
    'the shared cabinet menu accepted a deeper exterior hood through another run');
  assert.strictEqual(
    api.dmLoadedRecipe().placements.find((entry) => entry.id === 'WH1').front,
    'door', 'a refused exterior hood replacement partially changed its host'
  );
  assert.deepStrictEqual(JSON.parse(JSON.stringify(api.historyDepths())), { undo: 0, redo: 0 },
    'a refused exterior hood replacement polluted undo history');
});

test('Free Design refuses an integrated-hood restore record that would collide', () => {
  const fresh = bootFreshSandbox('en-US');
  const api = fresh.__kcsAppTest;
  const scene = fresh.KCSFreeform.sceneFromRecipe({
    schema_id: 'kcs.auto_layout_recipe', shape: 'straight',
    build_settings: { resolved_dimensions: {
      base_height_mm: 880, cabinet_depth_mm: 619,
      wall_cabinet_height_mm: 800, wall_cabinet_depth_mm: 389,
      wall_mount_height_mm: 1500, worktop_thickness_mm: 38
    } },
    runs: [
      { id: 'A', kind: 'wall', clear_length_mm: 1800,
        origin_mm: [0, 0], direction: [1, 0], room_facing_normal: [0, -1],
        levels: { base: { cabinet_depth_mm: 619 }, wall: { mount_height_mm: 1500 } } },
      { id: 'B', kind: 'wall', clear_length_mm: 1800,
        origin_mm: [0, 0], direction: [1, 0], room_facing_normal: [0, -1],
        levels: { base: { cabinet_depth_mm: 619 }, wall: { mount_height_mm: 1500 } } }
    ], joins: []
  });
  const hoodHost = fresh.KCSFreeform.placementFromCard(scene, {
    category: 'Wall', front: 'door', wmm: 600, hmm: 800, dmm: 389
  }, 'WH1');
  const obstacle = fresh.KCSFreeform.placementFromCard(scene, {
    category: 'Base', front: 'door', wmm: 600, hmm: 2000, dmm: 150
  }, 'BO1');
  Object.assign(hoodHost, {
    run_id: 'A', position_mm: 0,
    hood_model: { id: 'generic_hood_wall_low', version: 1 }
  });
  Object.assign(obstacle, {
    run_id: 'B', position_mm: 0, height_mm: 2000, depth_mm: 150
  });
  const restoreValues = {
    kind: 'storage', level: 'wall', front: 'door', width_mm: 600,
    depth_mm: 471, drawers: 0, shelves: 1
  };
  hoodHost.__kcs_hood_restore = {};
  ['kind', 'level', 'front', 'width_mm', 'depth_mm', 'drawers', 'shelves',
   'rows', 'hood_model', 'occupies_levels', 'mirrors_base_module_id'].forEach((key) => {
    hoodHost.__kcs_hood_restore[key] = Object.prototype.hasOwnProperty.call(restoreValues, key)
      ? { present: true, value: restoreValues[key] }
      : { present: false };
  });
  scene.placements = [hoodHost, obstacle];
  assert.strictEqual(fresh.CM.loadConfiguratorConfig({
    schema_id: 'kcs.configurator_config', version: 1,
    freeform: true, recipe: scene
  }), true);

  api.dmRemoveHood('WH1');

  const retained = api.dmLoadedRecipe().placements.find((entry) => entry.id === 'WH1');
  assert.ok(retained.hood_model, 'a refused hood restore removed the fitted appliance');
  assert.strictEqual(retained.depth_mm, 389,
    'a refused hood restore partially committed the colliding cabinet envelope');
  assert.deepStrictEqual(JSON.parse(JSON.stringify(api.historyDepths())), { undo: 0, redo: 0 });
  assert.match(fresh.document.getElementById('toast').textContent,
    /cannot be restored.*overlaps/i);
});

test('exact Auto height, Custom, and upstand edits refuse wall-band collisions transactionally', () => {
  const fresh = bootFreshSandbox('en-US');
  const api = fresh.__kcsAppTest;
  const host = configuratorHostRecipe('wall');
  const recipe = host.recipe;
  const base = configuratorModule(recipe, 'B-gap');
  Object.assign(base, { kind: 'storage', front: 'door', shelves: 1 });
  recipe.build_settings.resolved_dimensions.worktop_thickness_mm = 38;
  recipe.build_settings.builder_options = {
    upstand_height: 600, upstand_thickness: 20
  };
  ['dmInspWidth', 'dmInspHeight', 'dmInspDepth'].forEach((id) => {
    fresh.document.getElementById(id).parentNode = makeEl('label');
  });
  assert.strictEqual(fresh.CM.loadAutoForEdit({
    recipe, run_length: 1200, shape: 'straight'
  }), true);

  api.dmSelectOnly('B-gap');
  const height = fresh.document.getElementById('dmInspHeight');
  height.value = '152';
  api.dmApplyInspectorHeight();
  assert.strictEqual(configuratorModule(recipe, 'B-gap').height_mm, 880,
    'a refused inspector height remained in the live recipe');
  assert.deepStrictEqual(JSON.parse(JSON.stringify(api.historyDepths())),
    { undo: 0, redo: 0 }, 'a refused inspector height polluted history');

  api.dmEditInCustom('B-gap');
  fresh.document.getElementById('cH').value = '152';
  api.dmApplyCustomToSet();
  assert.strictEqual(configuratorModule(recipe, 'B-gap').height_mm, 880,
    'a refused Custom height remained in the live recipe');
  assert.strictEqual(api.editingModule().id, 'B-gap',
    'a physical Custom refusal closed the cabinet form');
  assert.deepStrictEqual(JSON.parse(JSON.stringify(api.historyDepths())),
    { undo: 0, redo: 0 }, 'a refused Custom collision polluted history');

  // Reloading the retained valid recipe returns to Configurator without
  // changing the collision fixture, then exercises the finishing transaction.
  assert.strictEqual(fresh.CM.loadAutoForEdit({
    recipe, run_length: 1200, shape: 'straight'
  }), true);
  api.dmSetFinishingPart('B-gap', 'upstand', true);
  assert.strictEqual(configuratorModule(recipe, 'B-gap').finishing_parts, undefined,
    'an upstand intersecting the wall cabinet was committed');
  assert.deepStrictEqual(JSON.parse(JSON.stringify(api.historyDepths())),
    { undo: 0, redo: 0 }, 'a refused upstand polluted history');
});

test('oven product selection and host resizing enforce the product envelope transactionally', () => {
  const fresh = bootFreshSandbox('en-US');
  const api = fresh.__kcsAppTest;
  const host = configuratorHostRecipe('base');
  const recipe = host.recipe;
  const oven = configuratorModule(recipe, host.targetId);
  const gap = configuratorModule(recipe, 'B-gap');
  Object.assign(oven, {
    kind: 'oven', front: 'oven_housing', width_mm: 600,
    height_mm: 880, depth_mm: 619, drawers: 1, shelves: 0,
    appliance_model: { id: 'generic_oven_600', version: 1 }
  });
  gap.width_mm = 600;
  ['dmInspWidth', 'dmInspHeight', 'dmInspDepth'].forEach((id) => {
    fresh.document.getElementById(id).parentNode = makeEl('label');
  });
  assert.strictEqual(fresh.CM.loadAutoForEdit({
    recipe, run_length: 1200, shape: 'straight'
  }), true);
  api.dmSelectOnly(host.targetId);

  api.dmSetOvenProduct(host.targetId, 'built_in_combi_microwave_595');
  assert.strictEqual(oven.appliance_model.id, 'built_in_combi_microwave_595');
  assert.strictEqual(oven.appliance_model.source, 'module_override');
  api.dmUndoStep();
  assert.strictEqual(configuratorModule(recipe, host.targetId).appliance_model.id,
    'generic_oven_600');

  const width = fresh.document.getElementById('dmInspWidth');
  const height = fresh.document.getElementById('dmInspHeight');
  const depth = fresh.document.getElementById('dmInspDepth');
  width.value = '59';
  api.dmApplyInspectorWidth();
  height.value = '87.9';
  api.dmApplyInspectorHeight();
  depth.value = '56.9';
  api.dmApplyInspectorDepth();
  let currentOven = configuratorModule(recipe, host.targetId);
  assert.deepStrictEqual([currentOven.width_mm, currentOven.height_mm, currentOven.depth_mm],
    [600, 880, 619],
    'a refused oven-host resize partially changed the live cabinet');
  assert.deepStrictEqual(JSON.parse(JSON.stringify(api.historyDepths())),
    { undo: 0, redo: 1 }, 'refused oven edits polluted Undo/Redo history');

  api.dmSetOvenProduct(host.targetId, 'built_in_combi_microwave_595');
  currentOven = configuratorModule(recipe, host.targetId);
  assert.strictEqual(currentOven.appliance_model.id, 'built_in_combi_microwave_595');
  assert.strictEqual(currentOven.appliance_model.source, 'module_override');
  assert.deepStrictEqual(JSON.parse(JSON.stringify(api.historyDepths())),
    { undo: 1, redo: 0 }, 'the successful oven product edit did not record Undo');
  api.dmUndoStep();
  assert.strictEqual(configuratorModule(recipe, host.targetId).appliance_model.id,
    'generic_oven_600',
    'Undo did not restore the prior oven product');

  const invalidImport = JSON.parse(JSON.stringify(recipe));
  const importedOven = configuratorModule(invalidImport, host.targetId);
  const importedGap = configuratorModule(invalidImport, 'B-gap');
  importedOven.width_mm = 601;
  importedOven.appliance_model = {
    id: 'built_in_combi_microwave_595', version: 1
  };
  importedGap.width_mm = 599;
  assert.strictEqual(fresh.CM.loadConfiguratorConfig({
    schema_id: 'kcs.configurator_config', version: 1, recipe: invalidImport
  }), false, 'a portable configuration bypassed the combi host contract');
  assert.strictEqual(api.dmLoadedRecipe(), recipe,
    'a rejected product-host import replaced the retained kitchen');
});

test('a successful Auto finishing edit records the pre-edit Undo state', () => {
  const fresh = bootFreshSandbox('en-US');
  const api = fresh.__kcsAppTest;
  const host = configuratorHostRecipe('base');
  host.recipe.build_settings.resolved_dimensions.worktop_thickness_mm = 38;
  assert.strictEqual(fresh.CM.loadAutoForEdit({
    recipe: host.recipe, run_length: 1200, shape: 'straight'
  }), true);

  api.dmSetFinishingPart('B1', 'upstand', true);
  assert.strictEqual(configuratorModule(host.recipe, 'B1').finishing_parts.upstand, true);
  assert.deepStrictEqual(JSON.parse(JSON.stringify(api.historyDepths())),
    { undo: 1, redo: 0 });
  api.dmUndoStep();
  assert.strictEqual(configuratorModule(host.recipe, 'B1').finishing_parts, undefined,
    'Undo restored the already-mutated finishing snapshot');
});

test('Auto finishing edits treat legacy boolean strings as booleans', () => {
  const fresh = bootFreshSandbox('en-US');
  const api = fresh.__kcsAppTest;
  const host = configuratorHostRecipe('base');
  host.recipe.build_settings.resolved_dimensions.worktop_thickness_mm = 38;
  assert.strictEqual(fresh.CM.loadAutoForEdit({
    recipe: host.recipe, run_length: 1200, shape: 'straight'
  }), true);

  api.dmSetFinishingPart('B1', 'upstand', true);
  assert.strictEqual(configuratorModule(host.recipe, 'B1').finishing_parts.upstand, true);
  api.dmSetFinishingPart('B1', 'upstand', 'false');
  assert.strictEqual(configuratorModule(host.recipe, 'B1').finishing_parts, undefined,
    'the string "false" was treated as a truthy upstand toggle');
});

test('exact Auto product replacement refuses a new cross-run footprint', () => {
  const fresh = bootFreshSandbox('en-US');
  const api = fresh.__kcsAppTest;
  const recipe = parallelAutoCollisionRecipe(false);
  assert.strictEqual(fresh.CM.loadAutoForEdit({ recipe }), true,
    'the standard-depth parallel fixture should be valid');
  const washingMachine = CONTEXT_MENU_CONTRACT.base_replacements.find((item) =>
    item.front === 'freestanding_washing_machine_600');
  const adapter = api.dmConfiguratorStandaloneAdapter('A1');
  assert.ok(adapter && washingMachine);
  assert.strictEqual(adapter.applyProduct(washingMachine, true), false,
    'a deeper exact-Auto product crossed into the parallel run');
  assert.deepStrictEqual(
    [configuratorModule(recipe, 'A1').front, configuratorModule(recipe, 'A1').depth_mm],
    ['door', 619], 'a refused exact-Auto replacement partially changed its host'
  );
  assert.deepStrictEqual(JSON.parse(JSON.stringify(api.historyDepths())),
    { undo: 0, redo: 0 }, 'a refused exact-Auto replacement polluted history');
});

test('exact Auto slot moves cannot create a cross-run collision', () => {
  const fresh = bootFreshSandbox('en-US');
  const api = fresh.__kcsAppTest;
  const recipe = parallelAutoCollisionRecipe(true);
  ['dmInspWidth', 'dmInspHeight', 'dmInspDepth'].forEach((id) => {
    fresh.document.getElementById(id).parentNode = makeEl('label');
  });
  assert.strictEqual(fresh.CM.loadAutoForEdit({ recipe }), true,
    'the offset deep-cabinet fixture should be valid before moving');
  api.setSelection(['A1']);
  api.dmMoveSelectionToRun('A', 0);
  assert.deepStrictEqual(Array.from(recipe.runs[0].levels.base.module_ids_start_to_end),
    ['A-gap', 'A1'], 'a colliding slot move changed the exact lineup');
  assert.deepStrictEqual(JSON.parse(JSON.stringify(api.historyDepths())),
    { undo: 0, redo: 0 }, 'a refused exact-Auto move polluted history');
});

test('exact Auto preflight recognizes only the declared structural wall blind overlap', () => {
  const fresh = bootFreshSandbox('en-US');
  const recipe = structuralWallBlindRecipe();
  assert.strictEqual(fresh.CM.loadAutoForEdit({ recipe }), true,
    'the browser rejected a planner-owned wall blind corner: ' +
      fresh.document.getElementById('toast').textContent);

  const deeper = structuralWallBlindRecipe();
  configuratorModule(deeper, 'BW1').depth_mm = 476;
  assert.strictEqual(fresh.CM.loadAutoForEdit({ recipe: deeper }), false,
    'the structural exception admitted a deeper adjoining wall cabinet');

  const undeclared = structuralWallBlindRecipe();
  undeclared.joins[0].levels.wall.module_id = 'not-C1W';
  assert.strictEqual(fresh.CM.loadAutoForEdit({ recipe: undeclared }), false,
    'the structural exception admitted an undeclared blind cabinet');
});

test('inline Auto width editing commits on change and is undoable', () => {
  const fresh = bootFreshSandbox('en-US');
  const api = fresh.__kcsAppTest;
  const host = configuratorHostRecipe('base');
  assert.strictEqual(fresh.CM.loadAutoForEdit({ recipe: host.recipe }), true);
  const list = fresh.document.getElementById('autoModuleList');
  const targetRow = list.childNodes.find((row) => row.dataset.moduleId === 'B1');
  const width = targetRow.childNodes[1].childNodes[1];

  width.value = '50';
  width.fire('input');
  assert.strictEqual(configuratorModule(host.recipe, 'B1').width_mm, 600,
    'a partial numeric keystroke mutated the exact recipe');
  width.fire('change');
  assert.deepStrictEqual([
    configuratorModule(host.recipe, 'B1').width_mm,
    configuratorModule(host.recipe, 'B-gap').width_mm
  ], [500, 700]);
  assert.deepStrictEqual(JSON.parse(JSON.stringify(api.historyDepths())),
    { undo: 1, redo: 0 });
  api.dmUndoStep();
  assert.deepStrictEqual([
    configuratorModule(host.recipe, 'B1').width_mm,
    configuratorModule(host.recipe, 'B-gap').width_mm
  ], [600, 600], 'Undo did not restore the inline width transaction');
});

test('saved Configurator construction and product controls all restore', () => {
  const recipe = {
    schema_id: 'kcs.auto_layout_recipe', recipe_version: 2, name: 'Saved options',
    runs: [{ id: 'A', kind: 'wall', clear_length_mm: 2400,
      levels: { base: { module_ids_start_to_end: ['A1'] } } }],
    modules: [{ id: 'A1', run_id: 'A', level: 'base', kind: 'storage', front: 'door',
      width_mm: 2400, height_mm: 880, depth_mm: 619, drawers: 0, shelves: 1 }],
    build_settings: { resolved_dimensions: { base_height_mm: 880, tall_height_mm: 2000,
      cabinet_depth_mm: 619, wall_cabinet_height_mm: 800, wall_cabinet_depth_mm: 389 } }
  };
  assert.strictEqual(sandbox.CM.loadConfiguratorConfig({
    schema_id: 'kcs.configurator_config', version: 1, recipe,
    options: {
      finish_panel_thickness: 23, upstand_height: 135, upstand_thickness: 17,
      sink_model: 'quartz_double_760'
    }
  }), true);

  assert.strictEqual(sandbox.document.getElementById('finishPanelThickness').value, 2.3);
  assert.strictEqual(sandbox.document.getElementById('upstandHeight').value, 13.5);
  assert.strictEqual(sandbox.document.getElementById('upstandThickness').value, 1.7);
  assert.strictEqual(sandbox.document.getElementById('sinkModel').value, 'quartz_double_760');
});

test('legacy random and adjacent Configurator choices migrate to safe deterministic controls', () => {
  const recipe = {
    schema_id: 'kcs.auto_layout_recipe', recipe_version: 2,
    provenance: { layout_preferences: {
      sink_gap: 'adjacent', oven_sink_gap: 'adjacent'
    } },
    runs: [{ id: 'A', kind: 'wall', clear_length_mm: 3000,
      levels: { base: { module_ids_start_to_end: ['A1'] } } }],
    modules: [{ id: 'A1', run_id: 'A', level: 'base', kind: 'storage',
      front: 'door', width_mm: 3000, height_mm: 880, depth_mm: 619,
      drawers: 0, shelves: 1 }],
    build_settings: { resolved_dimensions: { base_height_mm: 880,
      cabinet_depth_mm: 619, wall_cabinet_height_mm: 800,
      wall_cabinet_depth_mm: 389 } }
  };
  assert.strictEqual(sandbox.CM.loadConfiguratorConfig({
    schema_id: 'kcs.configurator_config', version: 1, recipe,
    request: {
      run_length: 3000, leg_b_length: 0, leg_c_length: 2600,
      peninsula_length: 1000, seed: 7, shape: 'straight',
      fridge_side: 'random', fridge_model: 'integrated_fridge_freezer_540',
      sink_gap: 'random', sink_leg: 'auto', oven_sink_gap: 'random',
      planning_profile: 'nkba_public', cooks: 'one', feng_shui: true
    }
  }), true);
  assert.strictEqual(sandbox.document.getElementById('autoFridgeSide').value, 'right');
  assert.strictEqual(sandbox.document.getElementById('autoSinkGap').value, 'adjacent');
  assert.strictEqual(sandbox.document.getElementById('autoOvenGap').value, 'one_cabinet');
});

test('missing and partial configuration requests are rebuilt from their own recipe', () => {
  const fresh = bootFreshSandbox('en-US');
  const recipe = {
    schema_id: 'kcs.auto_layout_recipe', recipe_version: 2,
    display_label: 'straight',
    provenance: {
      request_seed: 0,
      layout_preferences: {
        fridge_side: 'left', sink_gap: 'adjacent', oven_sink_gap: 'adjacent',
        feng_shui: false
      },
      requested_layout_preferences: { sink_leg: 'short' }
    },
    runs: [{ id: 'A', kind: 'wall', clear_length_mm: 1800,
      levels: { base: { module_ids_start_to_end: ['RF1', 'RF-gap'] } } }],
    modules: [{ id: 'RF1', run_id: 'A', level: 'tall', kind: 'refrigeration',
      front: 'freestanding_fridge_top_freezer_700', width_mm: 800,
      height_mm: 1845, depth_mm: 725, drawers: 0, shelves: 0,
      occupies_levels: ['base', 'wall'] },
    { id: 'RF-gap', run_id: 'A', level: 'base', kind: 'filler', front: 'open',
      width_mm: 1000, height_mm: 880, depth_mm: 619, drawers: 0, shelves: 0 }],
    build_settings: {
      builder_options: { planning_profile: 'european_metric', cooks: 'multiple' },
      resolved_dimensions: { base_height_mm: 880, tall_height_mm: 2280,
        cabinet_depth_mm: 619, wall_cabinet_height_mm: 800,
        wall_cabinet_depth_mm: 389 }
    }
  };
  const config = {
    schema_id: 'kcs.configurator_config', version: 1, manual: false, recipe
  };

  // Values from an unrelated document must not survive a request-less file.
  fresh.document.getElementById('autoRunLength').value = '999';
  fresh.document.getElementById('autoSeed').value = '88';
  fresh.document.getElementById('autoFridgeSide').value = 'right';
  fresh.document.getElementById('autoFridgeModel').value = 'integrated_fridge_freezer_540';
  fresh.document.getElementById('autoSinkGap').value = 'one_cabinet';
  fresh.document.getElementById('autoOvenGap').value = 'adjacent';
  assert.strictEqual(fresh.CM.loadConfiguratorConfig(config), true);
  assert.strictEqual(fresh.document.getElementById('autoRunLength').value, '180');
  assert.strictEqual(fresh.document.getElementById('autoSeed').value, '0');
  assert.strictEqual(fresh.document.getElementById('autoFridgeSide').value, 'left');
  assert.strictEqual(fresh.document.getElementById('autoFridgeModel').value, 'top_freezer_700');
  assert.strictEqual(fresh.document.getElementById('autoSinkGap').value, 'adjacent');
  assert.strictEqual(fresh.document.getElementById('autoOvenGap').value, 'one_cabinet');
  assert.strictEqual(fresh.document.getElementById('autoSinkLeg').value, 'short');
  assert.strictEqual(fresh.document.getElementById('autoWorkZoneArrangement').value, 'custom');
  assert.strictEqual(fresh.document.getElementById('autoAisleProfile').value, 'european_metric');

  const partial = JSON.parse(JSON.stringify(config));
  partial.request = { seed: 7, sink_gap: null };
  fresh.document.getElementById('autoRunLength').value = '777';
  fresh.document.getElementById('autoOvenGap').value = 'adjacent';
  assert.strictEqual(fresh.CM.loadConfiguratorConfig(partial), true);
  assert.strictEqual(fresh.document.getElementById('autoRunLength').value, '180');
  assert.strictEqual(fresh.document.getElementById('autoSeed').value, '7');
  assert.strictEqual(fresh.document.getElementById('autoSinkGap').value, 'adjacent');
  assert.strictEqual(fresh.document.getElementById('autoOvenGap').value, 'one_cabinet');

  const legacySinkRequest = JSON.parse(JSON.stringify(config));
  legacySinkRequest.request = { sink_selection: 'legacy' };
  assert.strictEqual(fresh.CM.loadConfiguratorConfig(legacySinkRequest), true,
    'a legacy sink-selection request was rejected even though Ruby still accepts it');

  const staleGeometry = JSON.parse(JSON.stringify(config));
  staleGeometry.request = {
    run_length: 9000, leg_b_length: 2600, leg_c_length: 2400,
    peninsula_length: 1000, shape: 'u', seed: 9
  };
  assert.strictEqual(fresh.CM.loadConfiguratorConfig(staleGeometry), true);
  assert.deepStrictEqual([
    fresh.document.getElementById('autoRunLength').value,
    fresh.document.getElementById('autoLegB').value,
    fresh.document.getElementById('autoShape').value,
    fresh.document.getElementById('autoSeed').value
  ], ['180', '0', 'straight', '9'],
  'stale request geometry replaced the exact recipe shown in the workspace');

  let saved = null;
  const plans = [];
  fresh.sketchup = {
    cm_save_config(raw) { saved = JSON.parse(raw); },
    cm_plan_auto_layout(...args) { plans.push(args); }
  };
  fresh.setTimeout = function (fn) { fn(); return 1; };
  fresh.document.getElementById('autoSaveConfig').fire('click');
  assert.strictEqual(saved.request.feng_shui, false,
    'saving silently re-enabled a disabled portable planning preference');
  assert.strictEqual(saved.request.oven_sink_gap, 'one_cabinet',
    'saving leaked a legacy unsafe cooking gap');
  fresh.document.getElementById('autoRunLength').value = '190';
  fresh.document.getElementById('autoRunLength').fire('input');
  assert.strictEqual(JSON.parse(plans[0][0]).feng_shui, false,
    'the first edit after loading silently re-enabled the planning preference');
  assert.strictEqual(JSON.parse(plans[0][0]).oven_sink_gap, 'one_cabinet',
    'regeneration leaked a legacy unsafe cooking gap');
});

test('unavailable configuration loading never asks to discard the current draft', () => {
  const fresh = bootFreshSandbox('en-US');
  const recipe = configuratorHostRecipe('base').recipe;
  assert.strictEqual(fresh.CM.loadConfiguratorConfig({
    schema_id: 'kcs.configurator_config', version: 1, recipe
  }), true);
  fresh.sketchup = {};
  let prompts = 0;
  fresh.confirm = function () { prompts++; return true; };
  fresh.document.getElementById('autoLoadConfig').fire('click');
  assert.strictEqual(prompts, 0,
    'an unavailable load bridge still asked to discard the current draft');
});

test('loading a configuration invalidates an older planner response', () => {
  const fresh = bootFreshSandbox('en-US');
  const calls = [];
  fresh.setTimeout = function (fn) { fn(); return 1; };
  fresh.sketchup = {
    cm_plan_auto_layout(...args) { calls.push(args); }
  };
  const oldRecipe = {
    schema_id: 'kcs.auto_layout_recipe', recipe_version: 2, name: 'Old request',
    runs: [{ id: 'A', kind: 'wall', clear_length_mm: 3000,
      levels: { base: { module_ids_start_to_end: ['OLD'] } } }],
    modules: [{ id: 'OLD', run_id: 'A', level: 'base', kind: 'storage', front: 'door',
      width_mm: 3000, height_mm: 880, depth_mm: 619, drawers: 0, shelves: 1 }],
    build_settings: { resolved_dimensions: { base_height_mm: 880, tall_height_mm: 2000,
      cabinet_depth_mm: 619, wall_cabinet_height_mm: 800, wall_cabinet_depth_mm: 389 } }
  };
  const loadedRecipe = JSON.parse(JSON.stringify(oldRecipe));
  loadedRecipe.name = 'Loaded file wins';
  loadedRecipe.modules[0].id = 'LOADED';
  loadedRecipe.runs[0].levels.base.module_ids_start_to_end = ['LOADED'];

  fresh.document.getElementById('workflowAuto').fire('click');
  assert.strictEqual(calls.length, 1, 'the old document did not start a planner request');
  const staleRequestId = calls[0][3];
  assert.strictEqual(staleRequestId, fresh.__kcsAppTest.autoPlanRequest());

  assert.strictEqual(fresh.CM.loadConfiguratorConfig({
    schema_id: 'kcs.configurator_config', version: 1,
    name: 'Loaded file', recipe: loadedRecipe, manual: true
  }), true);
  assert.ok(fresh.__kcsAppTest.autoPlanRequest() > staleRequestId,
    'loading did not advance the planner generation');
  fresh.CM.receiveAutoRecipe(oldRecipe, staleRequestId, { counts: {} }, false);

  assert.strictEqual(fresh.__kcsAppTest.dmLoadedRecipe().name, 'Loaded file wins');
  assert.strictEqual(fresh.__kcsAppTest.dmLoadedRecipe().modules[0].id, 'LOADED',
    'a stale response replaced the configuration loaded from disk');
});

test('a local edit invalidates an older manual-reflow response', () => {
  const previousTimeout = sandbox.setTimeout;
  const calls = [];
  sandbox.setTimeout = function (fn) { fn(); return 1; };
  sandbox.sketchup = {
    cm_plan_auto_layout(...args) { calls.push(args); }
  };
  const recipe = {
    schema_id: 'kcs.auto_layout_recipe', recipe_version: 2, name: 'Live manual set',
    runs: [{ id: 'A', kind: 'wall', clear_length_mm: 1200,
      levels: { base: { module_ids_start_to_end: ['A1'] } } }],
    modules: [{ id: 'A1', run_id: 'A', level: 'base', kind: 'storage', front: 'door',
      width_mm: 1200, height_mm: 880, depth_mm: 619, drawers: 0, shelves: 1 }],
    build_settings: { resolved_dimensions: { base_height_mm: 880, tall_height_mm: 2000,
      cabinet_depth_mm: 619, wall_cabinet_height_mm: 800, wall_cabinet_depth_mm: 389 } }
  };
  try {
    sandbox.CM.loadAutoForEdit({ recipe, run_length: 1200, shape: 'straight' });
    calls.length = 0;
    sandbox.__kcsAppTest.autoMarkManual(false);
    assert.strictEqual(calls.length, 1);
    const staleRequestId = calls[0][3];

    recipe.modules[0].label = 'Late local rename';
    sandbox.__kcsAppTest.autoMarkManual(false, 'local');
    assert.ok(sandbox.__kcsAppTest.autoPlanRequest() > staleRequestId,
      'the local edit left an older manual reflow authoritative');

    const staleRecipe = JSON.parse(JSON.stringify(recipe));
    delete staleRecipe.modules[0].label;
    sandbox.CM.receiveAutoRecipe(staleRecipe, staleRequestId, { counts: {} }, true);
    assert.strictEqual(recipe.modules[0].label, 'Late local rename',
      'an older reflow erased an edit made while it was pending');
    assert.strictEqual(sandbox.__kcsAppTest.dmLoadedRecipe(), recipe);
  } finally {
    sandbox.setTimeout = previousTimeout;
  }
});

test('Custom cabinet update changes a placed kitchen and returns to the Configurator', () => {
  const recipe = {
    schema_id: 'kcs.auto_layout_recipe', recipe_version: 2, name: 'Editable kitchen',
    runs: [{ id: 'A', kind: 'wall', clear_length_mm: 3000,
      levels: { base: { cabinet_depth_mm: 619,
        module_ids_start_to_end: ['A1', 'A-gap'] } } }],
    modules: [
      { id: 'A1', run_id: 'A', level: 'base', kind: 'storage', front: 'door',
        width_mm: 600, height_mm: 880, depth_mm: 619, drawers: 0, shelves: 1,
        hinge: 'right', doors: 'double' },
      { id: 'A-gap', run_id: 'A', level: 'base', kind: 'filler', front: 'open',
        width_mm: 2400, height_mm: 880, depth_mm: 619, drawers: 0, shelves: 0 }
    ],
    build_settings: { resolved_dimensions: {
      base_height_mm: 880, plinth_height_mm: 80, tall_height_mm: 2000,
      cabinet_depth_mm: 619, wall_cabinet_height_mm: 800, wall_cabinet_depth_mm: 389
    } }
  };

  sandbox.CM.loadAutoForEdit({
    name: 'Placed kitchen', recipe: recipe, run_length: 3000,
    shape: 'straight', planning_profile: 'nkba_one',
    edit_target_token: 'managed-auto-test-target'
  });
  const app = sandbox.__kcsAppTest;
  const loaded = app.dmLoadedRecipe();
  // The real dialog wraps these legacy hidden inputs in labels. The minimal DOM
  // does not build that markup, so provide only the parent style object the
  // selected-cabinet inspector legitimately updates after returning.
  ['dmInspWidth', 'dmInspHeight', 'dmInspDepth'].forEach((id) => {
    sandbox.document.getElementById(id).parentNode = makeEl('label');
  });
  assert.strictEqual(app.workflow(), 'auto');
  assert.strictEqual(app.autoEditing(), true, 'the placed kitchen must be the update target');

  app.dmEditInCustom('A1');
  assert.strictEqual(app.workflow(), 'custom', 'Edit must open the Custom workflow');
  assert.strictEqual(sandbox.document.getElementById('cType').disabled, true,
    'the borrowed Custom form must not offer a band change it cannot apply');
  assert.strictEqual(sandbox.document.getElementById('optCountertop').disabled, true,
    'the borrowed form offered a per-module worktop switch the layout cannot apply');
  assert.strictEqual(app.autoEditing(), true,
    'opening one set cabinet in Custom must retain the placed-kitchen update target');
  assert.strictEqual(app.dmActiveRecipe(), null,
    'direct Configurator actions must stay inactive while Custom is visible');
  assert.strictEqual(app.dmLoadedRecipe(), loaded,
    'the kitchen recipe must remain loaded during the Custom handoff');
  assert.strictEqual(sandbox.document.getElementById('optHinge').value, 'right',
    'Custom did not load the cabinet hinge side');
  assert.strictEqual(sandbox.document.getElementById('optDoors').value, 'double',
    'Custom did not load the cabinet leaf layout');

  sandbox.document.getElementById('cW').value = '70'; // centimetres -> 700 mm
  sandbox.document.getElementById('optHinge').value = 'left';
  sandbox.document.getElementById('optDoors').value = 'single';
  app.dmApplyCustomToSet();

  const modules = Object.fromEntries(loaded.modules.map((entry) => [entry.id, entry]));
  assert.strictEqual(app.workflow(), 'auto', 'Update must return to the Configurator');
  assert.strictEqual(app.editingModule(), null, 'the Custom edit session must close');
  assert.strictEqual(app.autoEditing(), true,
    'returning from Custom must still offer an in-place kitchen update');
  assert.strictEqual(sandbox.document.getElementById('autoCreate').textContent, 'Update kitchen');
  assert.strictEqual(modules.A1.width_mm, 700, 'the edited cabinet was not updated');
  assert.deepStrictEqual([modules.A1.hinge, modules.A1.doors], ['left', 'single'],
    'the Custom handoff dropped the edited hinge or door layout');
  assert.strictEqual(modules['A-gap'].width_mm, 2300,
    'the run was not rebalanced around the edited cabinet');
  assert.strictEqual(sandbox.document.getElementById('cApplyToSet').hidden, true,
    'the kitchen-set Update button must not linger after returning');
  assert.strictEqual(sandbox.document.getElementById('cType').disabled, false,
    'standalone Custom remained locked after the set edit ended');
  assert.strictEqual(sandbox.document.getElementById('optCountertop').disabled, false,
    'standalone Custom kept the layout-owned worktop lock after set editing');

  let updatedPayload = null;
  let updatedTarget = null;
  let generated = 0;
  sandbox.sketchup = {
    cm_build_auto_layout() { generated++; },
    cm_update_auto_layout(raw, _style, _type, _value, _opts, target) {
      updatedPayload = JSON.parse(raw);
      updatedTarget = target;
    }
  };
  // Ruby normally returns this manual reflow asynchronously. Feeding the same
  // recipe back must push the edit to the placed kitchen on its own: the
  // Custom "Update … in kitchen set" click is the user's only Update.
  sandbox.CM.receiveAutoRecipe(loaded, app.autoPlanRequest(), { counts: {} }, true);
  assert.ok(updatedPayload,
    'the Custom Update stopped in the Configurator and needed a second Update click');
  assert.strictEqual(generated, 0, 'the edited placed kitchen was generated as a new set');
  assert.strictEqual(updatedTarget, 'managed-auto-test-target',
    'the in-place update bridge lost the exact placed-root identity');
  assert.strictEqual(updatedPayload.modules.find((entry) => entry.id === 'A1').width_mm, 700,
    'the in-place update payload lost the Custom cabinet change');
  assert.strictEqual(app.autoEditing(), true,
    'dispatching an asynchronous Update prematurely changed the next click to Create');
});

test('a viewport stretch on a placed kitchen cabinet re-fits the run and updates the kitchen', () => {
  const recipe = {
    schema_id: 'kcs.auto_layout_recipe', recipe_version: 2, name: 'Stretch kitchen',
    runs: [{ id: 'A', kind: 'wall', clear_length_mm: 3000,
      levels: { base: { cabinet_depth_mm: 619,
        module_ids_start_to_end: ['A1', 'A-gap'] } } }],
    modules: [
      { id: 'A1', run_id: 'A', level: 'base', kind: 'storage', front: 'door',
        width_mm: 600, height_mm: 880, depth_mm: 619, drawers: 0, shelves: 1 },
      { id: 'A-gap', run_id: 'A', level: 'base', kind: 'filler', front: 'open',
        width_mm: 2400, height_mm: 880, depth_mm: 619, drawers: 0, shelves: 0 }
    ],
    build_settings: { resolved_dimensions: {
      base_height_mm: 880, plinth_height_mm: 80, tall_height_mm: 2000,
      cabinet_depth_mm: 619, wall_cabinet_height_mm: 800, wall_cabinet_depth_mm: 389
    } }
  };
  let updatedPayload = null;
  sandbox.sketchup = {
    cm_build_auto_layout() { throw new Error('a stretch must never create a new kitchen'); },
    cm_update_auto_layout(raw) { updatedPayload = JSON.parse(raw); }
  };
  sandbox.CM.loadAutoForEdit({
    name: 'Placed kitchen', recipe: recipe, run_length: 3000,
    shape: 'straight', edit_target_token: 'managed-auto-stretch-target'
  });
  const app = sandbox.__kcsAppTest;
  ['dmInspWidth', 'dmInspHeight', 'dmInspDepth'].forEach((id) => {
    sandbox.document.getElementById(id).parentNode = makeEl('label');
  });
  const loaded = app.dmLoadedRecipe();

  assert.strictEqual(sandbox.CM.openManagedModuleFromSketchUp('A1', 'resize:width:150'), true);
  const modules = Object.fromEntries(loaded.modules.map((entry) => [entry.id, entry]));
  assert.strictEqual(modules.A1.width_mm, 750, 'the stretch delta was not applied to the cabinet');
  assert.strictEqual(modules['A-gap'].width_mm, 2250,
    'the run was not re-fitted around the stretched cabinet');

  sandbox.CM.receiveAutoRecipe(loaded, app.autoPlanRequest(), { counts: {} }, true);
  assert.ok(updatedPayload, 'the stretched cabinet never reached the placed kitchen');
  assert.strictEqual(updatedPayload.modules.find((entry) => entry.id === 'A1').width_mm, 750);
});

test('Custom set editing writes shared construction into the recipe immediately', () => {
  const recipe = {
    schema_id: 'kcs.auto_layout_recipe', recipe_version: 2, name: 'Construction handoff',
    runs: [{ id: 'A', kind: 'wall', clear_length_mm: 1200,
      levels: { base: { module_ids_start_to_end: ['A1', 'A-gap'] } } }],
    modules: [
      { id: 'A1', run_id: 'A', level: 'base', kind: 'storage', front: 'door',
        width_mm: 600, height_mm: 880, depth_mm: 619, drawers: 0, shelves: 1 },
      { id: 'A-gap', run_id: 'A', level: 'base', kind: 'filler', front: 'open',
        width_mm: 600, height_mm: 880, depth_mm: 619, drawers: 0, shelves: 0 }
    ],
    build_settings: { builder_options: {
      finish_panel_thickness: 23, upstand_height: 135,
      upstand_thickness: 17, sink_model: 'quartz_double_760'
    }, resolved_dimensions: {
      base_height_mm: 880, plinth_height_mm: 80, tall_height_mm: 2000,
      cabinet_depth_mm: 619, carcass_thickness_mm: 18,
      front_thickness_mm: 19, worktop_thickness_mm: 20,
      wall_cabinet_height_mm: 800, wall_cabinet_depth_mm: 389
    } },
    surfaces: { worktop: { owner: 'layout_root', thickness_mm: 20 } }
  };
  sandbox.CM.loadAutoForEdit({ recipe, run_length: 1200, shape: 'straight' });
  const api = sandbox.__kcsAppTest;
  ['dmInspWidth', 'dmInspHeight', 'dmInspDepth'].forEach((id) => {
    sandbox.document.getElementById(id).parentNode = makeEl('label');
  });
  api.dmEditInCustom('A1');
  assert.deepStrictEqual(
    [sandbox.document.getElementById('finishPanelThickness').value,
      sandbox.document.getElementById('upstandHeight').value,
      sandbox.document.getElementById('upstandThickness').value,
      sandbox.document.getElementById('sinkModel').value],
    [2.3, 13.5, 1.7, 'quartz_double_760'],
    'opening a non-sink cabinet replaced the recipe-wide finishing or sink defaults'
  );

  // A legal Custom width can still be too wide for this particular run. The
  // construction controls are read before band fitting, so rejection must roll
  // back both resolved_dimensions and surfaces.worktop as well as the cabinet.
  sandbox.document.getElementById('cW').value = '130';
  sandbox.document.getElementById('countertopThickness').value = '3.8';
  api.dmApplyCustomToSet();
  assert.strictEqual(recipe.modules.find((entry) => entry.id === 'A1').width_mm, 600);
  assert.strictEqual(recipe.build_settings.resolved_dimensions.worktop_thickness_mm, 20);
  assert.strictEqual(recipe.surfaces.worktop.thickness_mm, 20,
    'a refused Custom edit left a conflicting worktop surface thickness');
  assert.strictEqual(api.editingModule().id, 'A1',
    'a refused Custom edit closed the form instead of keeping it available for correction');

  sandbox.document.getElementById('cW').value = '60';
  sandbox.document.getElementById('panelThickness').value = '2.1';
  sandbox.document.getElementById('frontThickness').value = '2.2';
  sandbox.document.getElementById('countertopThickness').value = '3.8';
  sandbox.document.getElementById('finishPanelThickness').value = '2.3';
  sandbox.document.getElementById('upstandHeight').value = '13.5';
  sandbox.document.getElementById('upstandThickness').value = '1.7';
  sandbox.document.getElementById('sinkModel').value = 'quartz_double_760';
  api.dmApplyCustomToSet();

  const settings = recipe.build_settings;
  assert.deepStrictEqual(
    [settings.resolved_dimensions.carcass_thickness_mm,
      settings.resolved_dimensions.front_thickness_mm,
      settings.resolved_dimensions.worktop_thickness_mm],
    [21, 22, 38]
  );
  assert.deepStrictEqual(
    [settings.builder_options.finish_panel_thickness,
      settings.builder_options.upstand_height,
      settings.builder_options.upstand_thickness,
      settings.builder_options.sink_model],
    [23, 135, 17, 'quartz_double_760']
  );
  assert.strictEqual(recipe.surfaces.worktop.thickness_mm, 38,
    'local construction update left the recipe with conflicting worktop thickness claims');
});

test('Custom applies and removes the selected fitted sink model on a set cabinet', () => {
  const recipe = {
    schema_id: 'kcs.auto_layout_recipe', recipe_version: 2, name: 'Sink handoff',
    runs: [{ id: 'A', kind: 'wall', clear_length_mm: 2400,
      levels: { base: { cabinet_depth_mm: 619,
        module_ids_start_to_end: ['S1', 'S-gap'] } } }],
    modules: [
      { id: 'S1', run_id: 'A', level: 'base', kind: 'storage', front: 'custom',
        width_mm: 800, height_mm: 880, depth_mm: 619, drawers: 0, shelves: 0,
        rows: [{ type: 'door', height: 400 }, { type: 'drawer', height: 400 }] },
      { id: 'S-gap', run_id: 'A', level: 'base', kind: 'filler', front: 'open',
        width_mm: 1600, height_mm: 880, depth_mm: 619, drawers: 0, shelves: 0 }
    ],
    build_settings: { resolved_dimensions: {
      base_height_mm: 880, plinth_height_mm: 80, tall_height_mm: 2000,
      cabinet_depth_mm: 619, wall_cabinet_height_mm: 800, wall_cabinet_depth_mm: 389
    } }
  };
  sandbox.CM.loadAutoForEdit({ recipe, run_length: 2400, shape: 'straight' });
  const api = sandbox.__kcsAppTest;
  ['dmInspWidth', 'dmInspHeight', 'dmInspDepth'].forEach((id) => {
    sandbox.document.getElementById(id).parentNode = makeEl('label');
  });

  api.dmEditInCustom('S1');
  sandbox.document.getElementById('optSink').checked = true;
  sandbox.document.getElementById('sinkModel').value = 'quartz_double_760';
  sandbox.document.getElementById('cW').value = '60';
  api.dmApplyCustomToSet();
  assert.strictEqual(api.workflow(), 'custom',
    'an invalid Custom set edit closed instead of staying available for correction');
  assert.strictEqual(recipe.modules[0].kind, 'storage');
  assert.strictEqual(recipe.modules[0].width_mm, 800,
    'the invalid quartz-sink edit mutated the retained recipe before validation');

  sandbox.document.getElementById('cW').value = '80';
  api.dmApplyCustomToSet();
  let sink = recipe.modules.find((entry) => entry.id === 'S1');
  assert.deepStrictEqual([sink.kind, sink.front], ['sink', 'custom']);
  assert.strictEqual(sink.fixture_model.id, 'quartz_double_760');
  assert.strictEqual(sink.fixture_model.source, 'module_override');
  assert.strictEqual(sink.rows.length, 2, 'adding the sink discarded custom front sections');
  assert.strictEqual(recipe.work_centers.cleanup.module_id, 'S1',
    'the locally edited sink left stale work-centre metadata');

  api.dmEditInCustom('S1');
  assert.strictEqual(sandbox.document.getElementById('optSink').checked, true);
  assert.strictEqual(sandbox.document.getElementById('sinkModel').value, 'quartz_double_760',
    'Edit in Custom did not load the module-local sink model');
  sandbox.document.getElementById('optSink').checked = false;
  api.dmApplyCustomToSet();
  sink = recipe.modules.find((entry) => entry.id === 'S1');
  assert.strictEqual(sink.kind, 'storage');
  assert.strictEqual(sink.fixture_model, undefined,
    'clearing the Sink checkbox left the old fixture attached');
  assert.strictEqual(sink.front, 'custom');
  assert.strictEqual(sink.rows.length, 2);
  assert.strictEqual(recipe.work_centers.cleanup, undefined,
    'removing the last sink left a stale cleanup work centre');
});

test('Configurator imports validate the effective recipe-wide sink model transactionally', () => {
  const fresh = bootFreshSandbox('en-US');
  const api = fresh.__kcsAppTest;
  const retained = configuratorHostRecipe('base').recipe;
  assert.strictEqual(fresh.CM.loadAutoForEdit({
    recipe: retained, edit_target_token: 'retained-sink-root'
  }), true);

  const invalid = JSON.parse(JSON.stringify(configuratorHostRecipe('base').recipe));
  const sink = configuratorModule(invalid, 'B1');
  Object.assign(sink, {
    kind: 'sink', front: 'door', drawers: 0, shelves: 0
  });
  delete sink.fixture_model;
  invalid.build_settings.builder_options = { sink_model: 'quartz_double_760' };
  assert.strictEqual(fresh.CM.loadConfiguratorConfig({
    schema_id: 'kcs.configurator_config', version: 1, recipe: invalid
  }), false, 'an implicit recipe-wide quartz sink bypassed its 800 mm host minimum');
  assert.strictEqual(api.dmLoadedRecipe(), retained,
    'the rejected sink import partially replaced the retained kitchen');
  assert.strictEqual(api.autoEditTargetToken(), 'retained-sink-root');

  sink.fixture_model = {
    id: 'apron_ceramic', version: 1, source: 'module_override'
  };
  assert.strictEqual(fresh.CM.loadConfiguratorConfig({
    schema_id: 'kcs.configurator_config', version: 1, recipe: invalid
  }), true, 'a deliberate module-local apron sink could not override the global quartz choice');
  assert.strictEqual(configuratorModule(api.dmLoadedRecipe(), 'B1').fixture_model.source,
    'module_override');

  const accepted = api.dmLoadedRecipe();
  const topLevelInvalid = JSON.parse(JSON.stringify(invalid));
  delete topLevelInvalid.build_settings.builder_options;
  configuratorModule(topLevelInvalid, 'B1').fixture_model = {
    id: 'apron_ceramic', version: 1
  };
  assert.strictEqual(fresh.CM.loadConfiguratorConfig({
    schema_id: 'kcs.configurator_config', version: 1,
    recipe: topLevelInvalid, options: { sink_model: 'quartz_double_760' }
  }), false, 'top-level live options were validated against a different recipe copy');
  assert.strictEqual(api.dmLoadedRecipe(), accepted,
    'a top-level option mismatch partially replaced the accepted kitchen');

  const legacyQuartz = JSON.parse(JSON.stringify(topLevelInvalid));
  const legacySink = configuratorModule(legacyQuartz, 'B1');
  const legacyGap = configuratorModule(legacyQuartz, 'B-gap');
  legacySink.width_mm = 800;
  legacyGap.width_mm = 400;
  legacySink.fixture_model = { id: 'quartz_double_760', version: 1 };
  assert.strictEqual(fresh.CM.loadConfiguratorConfig({
    schema_id: 'kcs.configurator_config', version: 1, recipe: legacyQuartz
  }), true, 'a legacy quartz recipe without duplicated top-level options was lost');
  assert.strictEqual(fresh.document.getElementById('sinkModel').value,
    'quartz_double_760', 'legacy recipe settings inherited the previous document controls');
  assert.strictEqual(api.dmLoadedRecipe().build_settings.builder_options.sink_model,
    'quartz_double_760');
});

test('Free Design rejects invalid live sink settings without corrupting or saving the scene', () => {
  const fresh = bootFreshSandbox('en-US');
  const api = fresh.__kcsAppTest;
  const source = fresh.KCSFreeform.sceneFromRecipe(configuratorHostRecipe('base').recipe);
  const entry = fresh.KCSFreeform.placementFromCard(source, {
    category: 'Base', front: 'door', wmm: 600, hmm: 880, dmm: 619,
    name: 'Apron sink', opts: { sink: true, sink_model: 'apron_ceramic' }
  }, 'S1');
  const scene = fresh.KCSFreeform.insert(source, entry, 'A', 0);
  assert.ok(scene);
  delete scene.placements.find((item) => item.id === 'S1').fixture_model.source;
  scene.build_settings.builder_options = { sink_model: 'apron_ceramic' };
  assert.strictEqual(fresh.CM.loadAutoForEdit({ recipe: scene }), true);

  const sinkModel = fresh.document.getElementById('sinkModel');
  sinkModel.value = 'quartz_double_760';
  sinkModel.fire('change');
  assert.strictEqual(api.dmLoadedRecipe().build_settings.builder_options.sink_model,
    'apron_ceramic', 'a refused Free Design option change corrupted the scene');
  assert.strictEqual(sinkModel.value, 'apron_ceramic',
    'a refused Free Design option remained visibly selected');
  assert.match(fresh.document.getElementById('toast').textContent,
    /do not fit this Free Design/i);

  // Force the low-level state into the same invalid combination to verify the
  // Save boundary independently of the change-handler guard.
  sinkModel.value = 'quartz_double_760';
  api.autoApplyLiveBuildSettings(api.dmLoadedRecipe());
  let saved = null;
  fresh.sketchup = { cm_save_config(raw) { saved = raw; } };
  fresh.document.getElementById('autoSaveConfig').fire('click');
  assert.strictEqual(saved, null, 'an invalid effective scene was written to disk');
  assert.match(fresh.document.getElementById('toast').textContent,
    /could not be saved/i);
});

test('local attachment edits can rebuild every work-centre reference', () => {
  const recipe = {
    schema_id: 'kcs.auto_layout_recipe',
    modules: [
      { id: 'R1', kind: 'refrigeration' },
      { id: 'S1', kind: 'sink' },
      { id: 'D1', kind: 'dishwasher' },
      { id: 'H1', kind: 'storage', cooktop_model: { id: 'generic_gas_hob_600' } }
    ],
    work_centers: { cooking: { module_id: 'REMOVED' } }
  };

  sandbox.__kcsAppTest.autoRefreshWorkCenters(recipe);

  assert.deepStrictEqual(JSON.parse(JSON.stringify(recipe.work_centers)), {
    cooking: { module_id: 'H1' },
    refrigeration: { module_id: 'R1' },
    cleanup: { module_id: 'S1', dishwasher_module_id: 'D1' }
  });
});

test('local edits retain both modules of a double integrated refrigerator work centre', () => {
  const recipe = {
    schema_id: 'kcs.auto_layout_recipe',
    modules: [
      { id: 'R1', kind: 'refrigeration', front: 'fridge_freezer' },
      { id: 'R2', kind: 'refrigeration', front: 'fridge_freezer' }
    ],
    work_centers: { refrigeration: { module_id: 'R2' } }
  };

  sandbox.__kcsAppTest.autoRefreshWorkCenters(recipe);

  assert.deepStrictEqual(JSON.parse(JSON.stringify(recipe.work_centers)), {
    cooking: null,
    refrigeration: { module_ids: ['R1', 'R2'] }
  });
});

test('Configurator request controls follow the refrigerators actually in the document', () => {
  function requestFor(entries, staleModel) {
    return sandbox.__kcsAppTest.autoRequestFromRecipe({
      schema_id: 'kcs.auto_layout_recipe', display_label: 'straight',
      runs: [{ id: 'A', clear_length_mm: 3000 }], modules: entries,
      provenance: { layout_preferences: { fridge_model: staleModel } },
      build_settings: { builder_options: {} }
    });
  }

  assert.strictEqual(requestFor([
    { id: 'RF', kind: 'refrigeration', front: 'freestanding_fridge_836' }
  ], 'integrated_fridge_freezer_540').fridge_model, 'freestanding_fridge_836');
  assert.strictEqual(requestFor([
    { id: 'RF', kind: 'refrigeration', front: 'freestanding_fridge_top_freezer_700' }
  ], 'freestanding_fridge_836').fridge_model, 'top_freezer_700');
  assert.strictEqual(requestFor([
    { id: 'R1', kind: 'refrigeration', front: 'fridge_freezer' },
    { id: 'R2', kind: 'refrigeration', front: 'fridge_freezer' }
  ], 'freestanding_fridge_836').fridge_model, 'integrated_fridge_freezer_1200');
  assert.strictEqual(requestFor([
    { id: 'R1', kind: 'refrigeration', front: 'fridge_freezer' }
  ], 'integrated_fridge_freezer_1200').fridge_model, 'integrated_fridge_freezer_540');
});

test('Configurator recipe requests canonicalize legacy cooking gaps', () => {
  function requestFor(resolvedGap, requestedGap) {
    const layoutPreferences = {};
    const requestedPreferences = {};
    if (resolvedGap !== undefined) layoutPreferences.oven_sink_gap = resolvedGap;
    if (requestedGap !== undefined) requestedPreferences.oven_sink_gap = requestedGap;
    return sandbox.__kcsAppTest.autoRequestFromRecipe({
      schema_id: 'kcs.auto_layout_recipe', display_label: 'straight',
      runs: [{ id: 'A', clear_length_mm: 3000 }], modules: [],
      provenance: {
        layout_preferences: layoutPreferences,
        requested_layout_preferences: requestedPreferences
      },
      build_settings: { builder_options: {} }
    });
  }

  assert.strictEqual(requestFor('adjacent').oven_sink_gap, 'one_cabinet');
  assert.strictEqual(requestFor('one_cabinet', 'random').oven_sink_gap, 'one_cabinet');
  assert.strictEqual(requestFor(undefined, 'adjacent').oven_sink_gap, 'one_cabinet');
  assert.strictEqual(requestFor().oven_sink_gap, 'one_cabinet');
});

test('base storage front round-trips through recipe provenance and placed roots', () => {
  const requested = sandbox.__kcsAppTest.autoRequestFromRecipe({
    schema_id: 'kcs.auto_layout_recipe', display_label: 'straight',
    runs: [{ id: 'A', clear_length_mm: 1200 }], modules: [],
    provenance: {
      layout_preferences: { base_storage_front: 'doors' },
      requested_layout_preferences: { base_storage_front: 'drawer_door' }
    },
    build_settings: { builder_options: {} }
  });
  assert.strictEqual(requested.base_storage_front, 'drawer_door');

  const legacy = sandbox.__kcsAppTest.autoRequestFromRecipe({
    schema_id: 'kcs.auto_layout_recipe', display_label: 'straight',
    runs: [{ id: 'A', clear_length_mm: 1200 }], modules: [],
    provenance: {}, build_settings: { builder_options: {} }
  });
  assert.strictEqual(legacy.base_storage_front, 'drawers');

  const fresh = bootFreshSandbox('en-US');
  const host = configuratorHostRecipe('base');
  host.recipe.provenance = {
    layout_preferences: { base_storage_front: 'doors' },
    requested_layout_preferences: { base_storage_front: 'drawer_door' }
  };
  assert.strictEqual(fresh.CM.loadAutoForEdit({ recipe: host.recipe }), true);
  assert.strictEqual(
    fresh.document.getElementById('autoBaseStorageFront').value,
    'drawer_door'
  );
  assert.strictEqual(
    fresh.localStorage.getItem('kcs_auto_base_storage_front'),
    'drawer_door'
  );

  assert.strictEqual(fresh.CM.loadConfiguratorConfig({
    schema_id: 'kcs.configurator_config', version: 1,
    recipe: host.recipe, request: { base_storage_front: 'doors' }
  }), true);
  assert.strictEqual(fresh.document.getElementById('autoBaseStorageFront').value, 'doors');

  assert.strictEqual(fresh.CM.loadConfiguratorConfig({
    schema_id: 'kcs.configurator_config', version: 1,
    recipe: host.recipe, request: { base_storage_front: 'curtains' }
  }), false);
  assert.strictEqual(fresh.document.getElementById('autoBaseStorageFront').value, 'doors',
    'a rejected enum partially changed the global selector');
});

test('Configurator sink requests preserve auto intent and derive legacy fixed bowls', () => {
  function sinkRecipe(requestedPreferences) {
    return {
      schema_id: 'kcs.auto_layout_recipe', display_label: 'straight',
      runs: [{ id: 'A', clear_length_mm: 4200 }],
      modules: [{ id: 'S1', kind: 'sink', width_mm: 800,
        fixture_model: { id: 'quartz_double_760' } }],
      provenance: {
        layout_preferences: { sink_model: 'quartz_double_760', dishwasher: true },
        requested_layout_preferences: requestedPreferences || {}
      },
      build_settings: { builder_options: { sink_model: 'quartz_double_760' } }
    };
  }

  const automatic = sandbox.__kcsAppTest.autoRequestFromRecipe(
    sinkRecipe({ sink_selection: 'auto' })
  );
  const legacy = sandbox.__kcsAppTest.autoRequestFromRecipe(sinkRecipe());

  assert.strictEqual(automatic.sink_selection, 'auto',
    'reopening an Auto sink converted it into a fixed bowl choice');
  assert.strictEqual(legacy.sink_selection, 'quartz_double_760',
    'an older recipe did not recover the actual fitted sink it contains');
});

test('Configurator restores legacy dishwasher policy as explicit omission', () => {
  const recipe = {
    schema_id: 'kcs.auto_layout_recipe', display_label: 'straight',
    runs: [{ id: 'A', clear_length_mm: 4200 }], modules: [],
    provenance: {
      layout_preferences: {
        sink_selection: 'auto', dishwasher_policy: 'legacy'
      }
    }, build_settings: { builder_options: {} }
  };

  const request = sandbox.__kcsAppTest.autoRequestFromRecipe(recipe);
  assert.strictEqual(request.dishwasher_policy, 'omit',
    'a legacy no-dishwasher recipe must not be upgraded to automatic inclusion');
});

test('fixed purchased appliances cannot be corrupted through Custom cabinet editing', () => {
  const recipe = {
    schema_id: 'kcs.auto_layout_recipe', recipe_version: 2, name: 'Fixed cooker',
    runs: [{ id: 'A', kind: 'wall', clear_length_mm: 1200,
      levels: { base: { module_ids_start_to_end: ['C1', 'C-gap'] } } }],
    modules: [
      { id: 'C1', run_id: 'A', level: 'base', kind: 'oven',
        front: 'freestanding_cooker_600', width_mm: 600, height_mm: 900,
        depth_mm: 600, drawers: 0, shelves: 0 },
      { id: 'C-gap', run_id: 'A', level: 'base', kind: 'filler', front: 'open',
        width_mm: 600, height_mm: 880, depth_mm: 619, drawers: 0, shelves: 0 }
    ],
    build_settings: { resolved_dimensions: { base_height_mm: 880, plinth_height_mm: 80,
      tall_height_mm: 2000, cabinet_depth_mm: 619,
      wall_cabinet_height_mm: 800, wall_cabinet_depth_mm: 389 } }
  };
  sandbox.CM.loadAutoForEdit({ recipe, run_length: 1200, shape: 'straight' });
  const api = sandbox.__kcsAppTest;
  api.dmEditInCustom('C1');
  assert.strictEqual(api.workflow(), 'auto');
  assert.strictEqual(api.editingModule(), null);
  assert.deepStrictEqual(
    [recipe.modules[0].kind, recipe.modules[0].front, recipe.modules[0].width_mm],
    ['oven', 'freestanding_cooker_600', 600]
  );
});

test('viewer open controls are cabinet-local and wall quick editing uses shelves', () => {
  const recipe = {
    schema_id: 'kcs.auto_layout_recipe', recipe_version: 2, name: 'Viewer controls',
    runs: [{ id: 'A', kind: 'wall', clear_length_mm: 1200, levels: {
      base: { cabinet_depth_mm: 619, module_ids_start_to_end: ['B1', 'G1'] },
      wall: { cabinet_depth_mm: 389, mount_height_mm: 1480,
        module_ids_start_to_end: ['W1'] }
    } }],
    modules: [
      { id: 'B1', run_id: 'A', level: 'base', kind: 'storage', front: 'door',
        width_mm: 600, height_mm: 880, depth_mm: 619, drawers: 0, shelves: 1 },
      { id: 'G1', run_id: 'A', level: 'base', kind: 'filler', front: 'open',
        width_mm: 600, height_mm: 880, depth_mm: 619, drawers: 0, shelves: 0 },
      { id: 'W1', run_id: 'A', level: 'wall', kind: 'storage', front: 'door',
        width_mm: 600, height_mm: 800, depth_mm: 389, drawers: 0, shelves: 3 }
    ],
    build_settings: { builder_options: { open: 25 }, resolved_dimensions: {
      base_height_mm: 880, plinth_height_mm: 80, tall_height_mm: 2280,
      cabinet_depth_mm: 619, wall_cabinet_height_mm: 800, wall_cabinet_depth_mm: 389
    } }
  };
  sandbox.CM.loadAutoForEdit({ recipe, run_length: 1200, shape: 'straight' });
  const api = sandbox.__kcsAppTest;

  api.dmSetOpenAmount(['B1'], 100);
  assert.strictEqual(recipe.modules[0].open, 100);
  assert.strictEqual(recipe.modules[2].open, undefined,
    'opening one cabinet changed a different cabinet');
  assert.deepStrictEqual(Array.from(api.dmOpenableIds(recipe)).sort(), ['B1', 'W1']);

  api.dmSetOpenAmount(api.dmOpenableIds(recipe), 0);
  assert.strictEqual(recipe.modules[0].open, 0);
  assert.strictEqual(recipe.modules[2].open, 0);
  assert.strictEqual(recipe.modules[1].open, undefined,
    'an open reservation was treated as an operable cabinet');
  assert.deepStrictEqual(Array.from(recipe.provenance.wall_manual_run_ids), ['A'],
    'wall presentation metadata did not take ownership of its wall band');

  recipe.modules[0].label = 'Breakfast drawers';
  recipe.modules[0].locked = true;
  recipe.modules[0].hidden = true;
  recipe.modules[0].handedness = 'right';
  recipe.modules[0].hinge = 'right';
  recipe.modules[0].doors = 'double';
  const manualBase = api.autoManualRunsPayload()[0].modules
    .find((entry) => entry.id === 'B1');
  assert.deepStrictEqual(
    [manualBase.label, manualBase.locked, manualBase.hidden, manualBase.open,
      manualBase.handedness, manualBase.hinge, manualBase.doors],
    ['Breakfast drawers', true, true, 0, 'right', 'right', 'double'],
    'manual reflow payload dropped organization, opening, or door metadata'
  );
  delete recipe.modules[0].locked;
  delete recipe.modules[0].hidden;

  assert.ok(Array.from(api.dmQuickFrontOptions(recipe, recipe.modules[0])).includes('drawers'));
  assert.ok(!Array.from(api.dmQuickFrontOptions(recipe, recipe.modules[2])).includes('drawers'));
  api.dmSetInteriorShelves('W1', 5);
  assert.strictEqual(recipe.modules[2].shelves, 5);
  assert.strictEqual(recipe.modules[2].drawers, 0);

  const openCard = api.dmQuickFrontCard(recipe, recipe.modules[2], 'open_shelf');
  const openCabinet = api.dmModuleFromCard(recipe, openCard);
  assert.strictEqual(openCard.category, 'Wall');
  assert.deepStrictEqual(
    [openCabinet.kind, openCabinet.level, openCabinet.front],
    ['storage', 'wall', 'open_shelf'],
    'the wall quick action was mistaken for the standalone shelf accessory'
  );
  assert.deepStrictEqual(
    [openCabinet.width_mm, openCabinet.height_mm, openCabinet.depth_mm, openCabinet.shelves],
    [600, 800, 389, 5],
    'opening the shelving changed the cabinet envelope or lost its shelves'
  );

  const accessory = api.dmModuleFromCard(recipe, {
    category: 'Accessories', front: 'open_shelf',
    wmm: 600, hmm: 300, dmm: 38
  });
  assert.deepStrictEqual(
    [accessory.kind, accessory.level, accessory.height_mm, accessory.depth_mm],
    ['open_shelf', 'wall', 300, 38],
    'the standalone display shelf stopped using its accessory recipe'
  );

  const freestandingFridge = api.dmModuleFromCard(recipe, {
    category: 'Accessories', front: 'freestanding_fridge_836',
    wmm: 836, hmm: 1780, dmm: 702
  });
  assert.deepStrictEqual(
    [freestandingFridge.kind, freestandingFridge.level, freestandingFridge.width_mm],
    ['refrigeration', 'tall', 936],
    'a freestanding refrigerator drop did not reserve its ventilation slot'
  );
  const topFreezer = api.dmModuleFromCard(recipe, {
    category: 'Accessories', front: 'freestanding_fridge_top_freezer_700',
    wmm: 700, hmm: 1845, dmm: 725
  });
  assert.strictEqual(topFreezer.width_mm, 800,
    'the top-freezer drop did not reserve its ventilation slot');

  const fractionalShelfCard = api.dmModuleFromCard(recipe, {
    category: 'Base', front: 'door', wmm: 600, shelves: 1.5
  });
  assert.strictEqual(fractionalShelfCard.shelves, 1.5,
    'direct manipulation rounded a fractional shelf count before validation');
});

test('wall depth and finishing edits survive later base reflow ownership', () => {
  const recipe = {
    schema_id: 'kcs.auto_layout_recipe', recipe_version: 2, name: 'Wall ownership',
    runs: [{ id: 'A', kind: 'wall', clear_length_mm: 600, levels: {
      base: { cabinet_depth_mm: 619, module_ids_start_to_end: ['G1'] },
      wall: { cabinet_depth_mm: 389, mount_height_mm: 1480,
        spans_mm: [[0, 600]], module_ids_start_to_end: ['W1'] }
    } }],
    modules: [
      { id: 'G1', run_id: 'A', level: 'base', kind: 'filler', front: 'open',
        width_mm: 600, height_mm: 880, depth_mm: 619, drawers: 0, shelves: 0 },
      { id: 'W1', run_id: 'A', level: 'wall', kind: 'storage', front: 'door',
        width_mm: 600, height_mm: 800, depth_mm: 389, drawers: 0, shelves: 2 }
    ],
    build_settings: { resolved_dimensions: { base_height_mm: 880, tall_height_mm: 2280,
      cabinet_depth_mm: 619, wall_cabinet_height_mm: 800, wall_cabinet_depth_mm: 389 } }
  };
  sandbox.CM.loadAutoForEdit({ recipe, run_length: 600, shape: 'straight' });
  const api = sandbox.__kcsAppTest;
  const depth = sandbox.document.getElementById('dmInspDepth');
  depth.parentNode = makeEl('label');
  api.dmSelectOnly('W1');
  depth.value = '42';
  api.dmApplyInspectorDepth();
  assert.strictEqual(recipe.modules[1].depth_mm, 420);
  assert.deepStrictEqual(Array.from(recipe.provenance.wall_manual_run_ids), ['A'],
    'a wall depth edit left the band available for automatic replacement');

  recipe.provenance = {};
  api.dmSetFinishingPart('W1', 'left_side', 'end');
  assert.strictEqual(recipe.modules[1].finishing_parts.left_side, 'end');
  assert.deepStrictEqual(Array.from(recipe.provenance.wall_manual_run_ids), ['A'],
    'wall finishing parts did not make the edited band user-owned');
});

test('the Fluent 2D plan renders the live recipe and commits through the shared move path', () => {
  [
    'host.addEventListener("mousedown", dmPlanBeginPointer)',
    'else dmCommitMoveTarget(drag.recipe, drag.moving, drag.target',
    'dmCommitMoveTarget(recipe, moving, target, "moving a cabinet in the 3D preview")',
    'dmGhostFromTarget(drag.recipe, drag.target, drag.widths)',
    'ffGhost(drag.target, drag.entry)'
  ].forEach((marker) => assert.ok(SOURCE.includes(marker),
    '2D/3D shared drag wiring is missing: ' + marker));
  const recipe = {
    schema_id: 'kcs.auto_layout_recipe', recipe_version: 2, name: 'Synced plan',
    display_label: 'l', joins: [],
    runs: [
      { id: 'A', source_run_id: 'A', kind: 'wall', clear_length_mm: 2400,
        origin_mm: [0, 0], direction: [1, 0], room_facing_normal: [0, -1],
        levels: { base: { cabinet_depth_mm: 619,
          module_ids_start_to_end: ['F1', 'S1', 'AG'] } } },
      { id: 'B', source_run_id: 'B', kind: 'wall', clear_length_mm: 1800,
        origin_mm: [0, 0], direction: [0, 1], room_facing_normal: [1, 0],
        levels: { base: { cabinet_depth_mm: 619,
          module_ids_start_to_end: ['O1', 'B1', 'BG'] } } }
    ],
    modules: [
      { id: 'F1', run_id: 'A', level: 'tall', occupies_levels: ['base', 'wall'],
        kind: 'refrigeration', front: 'fridge_freezer', width_mm: 600,
        height_mm: 2080, depth_mm: 619 },
      { id: 'S1', run_id: 'A', level: 'base', kind: 'sink', front: 'door',
        width_mm: 600, height_mm: 880, depth_mm: 619 },
      { id: 'AG', run_id: 'A', level: 'base', kind: 'filler', front: 'open',
        width_mm: 1200, height_mm: 880, depth_mm: 619 },
      { id: 'O1', run_id: 'B', level: 'base', kind: 'oven', front: 'oven_housing',
        width_mm: 600, height_mm: 880, depth_mm: 619 },
      { id: 'B1', run_id: 'B', level: 'base', kind: 'storage', front: 'drawers',
        width_mm: 600, height_mm: 880, depth_mm: 619 },
      { id: 'BG', run_id: 'B', level: 'base', kind: 'filler', front: 'open',
        width_mm: 600, height_mm: 880, depth_mm: 619 }
    ],
    build_settings: { resolved_dimensions: { base_height_mm: 880,
      cabinet_depth_mm: 619, wall_cabinet_height_mm: 800,
      wall_cabinet_depth_mm: 389 } }
  };
  sandbox.CM.loadAutoForEdit({ recipe, run_length: 2400, leg_b_length: 1800,
    shape: 'l', planning_profile: 'nkba_one' });
  const api = sandbox.__kcsAppTest;
  const host = sandbox.document.getElementById('autoPlanSketch');
  api.dmRenderPlanSketch();

  const entries = Array.from(api.dmPlanEntries(recipe));
  assert.deepStrictEqual(entries.filter((item) => item.run.id === 'A').map((item) => item.start),
    [0, 600, 1200], 'plan positions must come from the exact recipe order');
  ['plan-room', 'plan-run', 'data-plan-module-id="F1"', 'FRIDGE', 'SINK', 'OVEN',
    'work triangle', 'Back run', 'L leg', 'dmPlanDragOverlay'].forEach((marker) => {
    assert.ok(host.innerHTML.includes(marker), 'live plan is missing ' + marker);
  });
  assert.ok(!/NaN|undefined/.test(host.innerHTML),
    'live plan emitted an invalid SVG coordinate or label');

  api.dmSelectOnly('S1');
  assert.deepStrictEqual(Array.from(api.selection()), ['S1']);
  assert.ok(/plan-module base sink selected/.test(host.innerHTML),
    'a 3D/shared selection is not highlighted in the 2D plan');

  api.dmSelectOnly('O1');
  const target = { run: recipe.runs[0], slots: { base: 1 } };
  const moved = api.dmCommitMoveTarget(recipe, ['O1'], target, 'moving a cabinet in the 2D plan');
  assert.strictEqual(moved.ok, true);
  assert.strictEqual(recipe.modules.find((entry) => entry.id === 'O1').run_id, 'A');
  assert.strictEqual(recipe.runs[0].levels.base.module_ids_start_to_end[1], 'O1',
    '2D move did not update the same ordered band the 3D viewer reads');
  assert.ok(host.innerHTML.includes('data-plan-module-id="O1"'),
    'the 2D projection did not repaint after the shared recipe move');
});

test('Undo includes the automatic run extension used to complete a move', () => {
  const recipe = {
    schema_id: 'kcs.auto_layout_recipe', recipe_version: 2, name: 'Extended move',
    display_label: 'galley', joins: [],
    runs: [
      { id: 'A', kind: 'wall', clear_length_mm: 600,
        origin_mm: [0, 0], direction: [1, 0], room_facing_normal: [0, -1],
        levels: { base: { cabinet_depth_mm: 619,
          module_ids_start_to_end: ['A1'] } } },
      { id: 'B', kind: 'wall', clear_length_mm: 600,
        origin_mm: [600, 1400], direction: [-1, 0], room_facing_normal: [0, 1],
        levels: { base: { cabinet_depth_mm: 619,
          module_ids_start_to_end: ['B1'] } } }
    ],
    modules: [
      { id: 'A1', run_id: 'A', level: 'base', kind: 'storage', front: 'door',
        width_mm: 600, height_mm: 880, depth_mm: 619 },
      { id: 'B1', run_id: 'B', level: 'base', kind: 'storage', front: 'drawers',
        width_mm: 600, height_mm: 880, depth_mm: 619 }
    ],
    build_settings: { resolved_dimensions: {
      base_height_mm: 880, cabinet_depth_mm: 619,
      wall_cabinet_height_mm: 800, wall_cabinet_depth_mm: 389
    } }
  };
  sandbox.CM.loadAutoForEdit({
    recipe, run_length: 600, leg_b_length: 600, shape: 'galley'
  });
  const api = sandbox.__kcsAppTest;
  const target = { run: recipe.runs[1], slots: { base: 1 } };
  const first = api.dmCommitMoveTarget(recipe, ['A1'], target, 'moving between full runs');
  assert.strictEqual(first.ok, false, 'the full target should enter the extend-and-retry path');
  assert.strictEqual(typeof sandbox.document.getElementById('dmExtendYes').onclick, 'function',
    'the run-extension question was not offered');

  sandbox.document.getElementById('dmExtendYes').onclick();
  assert.strictEqual(recipe.runs.find((run) => run.id === 'B').clear_length_mm, 1200);
  assert.strictEqual(recipe.modules.find((entry) => entry.id === 'A1').run_id, 'B');
  assert.deepStrictEqual(
    JSON.parse(JSON.stringify(api.historyDepths())), { undo: 1, redo: 0 });

  api.dmUndoStep();
  assert.strictEqual(recipe.runs.find((run) => run.id === 'B').clear_length_mm, 600,
    'Undo kept the run extension even though it reversed the move');
  assert.strictEqual(recipe.modules.find((entry) => entry.id === 'A1').run_id, 'A');
  assert.strictEqual(sandbox.document.getElementById('autoLegB').value, '60',
    'Undo restored the recipe length but not its Configurator field');

  api.dmRedoStep();
  assert.strictEqual(recipe.runs.find((run) => run.id === 'B').clear_length_mm, 1200);
  assert.strictEqual(recipe.modules.find((entry) => entry.id === 'A1').run_id, 'B');
});

test('failed run and extend transactions restore the complete Configurator checkpoint', () => {
  const fresh = bootFreshSandbox('en-US');
  const host = configuratorHostRecipe('base');
  const recipe = host.recipe;
  recipe.surfaces = { worktop: { thickness_mm: 38 } };
  recipe.work_centers = { cooking: { module_id: host.targetId } };
  assert.strictEqual(fresh.CM.loadAutoForEdit({
    recipe, run_length: 1200, shape: 'straight'
  }), true);
  const api = fresh.__kcsAppTest;
  api.setTargetSpans({ A: 1200, retained_other_run: 777 });

  const shrink = api.dmResizeRun(recipe, 'A', 500);
  assert.strictEqual(shrink.ok, false, 'an occupied run unexpectedly shrank through its cabinet');
  assert.deepStrictEqual(JSON.parse(JSON.stringify(api.targetSpans())), {
    A: 1200, retained_other_run: 777
  }, 'a refused run resize erased the document fit cache');

  api.dmRefuseOrExtend(recipe, {
    ok: false, runId: 'A', shortfall: 100, message: 'Needs more room.'
  }, function () {
    recipe.surfaces.worktop.thickness_mm = 99;
    recipe.work_centers = { stale: true };
    return { ok: false, message: 'The retry was refused.' };
  });
  assert.strictEqual(typeof fresh.document.getElementById('dmExtendYes').onclick, 'function');
  fresh.document.getElementById('dmExtendYes').onclick();
  assert.strictEqual(recipe.runs[0].clear_length_mm, 1200,
    'a failed extend-and-retry kept the temporary longer run');
  assert.deepStrictEqual(JSON.parse(JSON.stringify(recipe.surfaces)), {
    worktop: { thickness_mm: 38 }
  }, 'a failed retry kept later surface metadata');
  assert.deepStrictEqual(JSON.parse(JSON.stringify(recipe.work_centers)), {
    cooking: { module_id: host.targetId }
  }, 'a failed retry kept later work-centre metadata');
  assert.deepStrictEqual(JSON.parse(JSON.stringify(api.targetSpans())), {
    A: 1200, retained_other_run: 777
  }, 'a failed extend-and-retry erased unrelated fit targets');
});

test('Free Design checkpoints include surface, work-centre, and provenance metadata', () => {
  const fresh = bootFreshSandbox('en-US');
  const api = fresh.__kcsAppTest;
  const scene = {
    schema_id: 'kcs.freeform_scene', scene_version: 1, shape: 'straight',
    runs: [], joins: [], placements: [], guides: [], open_regions: [],
    room_input: { mode: 'manual' }, build_settings: { seamless_worktop: true },
    surfaces: { worktop: { thickness_mm: 38 } },
    work_centers: { cleanup: { module_id: 'S1' } },
    provenance: { scratch_mode: true }
  };
  const checkpoint = api.dmSnapshot(scene);
  scene.surfaces.worktop.thickness_mm = 99;
  scene.work_centers = { stale: true };
  scene.provenance = { scratch_mode: false };
  api.dmRestore(scene, checkpoint);
  assert.strictEqual(scene.surfaces.worktop.thickness_mm, 38);
  assert.deepStrictEqual(JSON.parse(JSON.stringify(scene.work_centers)), {
    cleanup: { module_id: 'S1' }
  });
  assert.deepStrictEqual(JSON.parse(JSON.stringify(scene.provenance)), {
    scratch_mode: true
  });

  const withoutMetadata = api.dmSnapshot(Object.assign({}, scene, {
    surfaces: undefined, work_centers: undefined, provenance: undefined
  }));
  scene.surfaces = { stale: true };
  scene.work_centers = { stale: true };
  scene.provenance = { stale: true };
  api.dmRestore(scene, withoutMetadata);
  assert.strictEqual(scene.surfaces, undefined,
    'restoring an older Free Design checkpoint kept a later surface authority');
  assert.strictEqual(scene.work_centers, undefined);
  assert.strictEqual(scene.provenance, undefined);
});

test('refused integrated-hood edits preserve Redo and the retained cabinet', () => {
  const fresh = bootFreshSandbox('en-US');
  chooseDetailedInteriors(fresh);
  const host = configuratorHostRecipe('wall');
  const recipe = host.recipe;
  assert.strictEqual(fresh.CM.loadAutoForEdit({
    recipe, run_length: 1200, shape: 'straight'
  }), true);
  const api = fresh.__kcsAppTest;
  api.dmSetOpenAmount([host.targetId], 100);
  api.dmUndoStep();
  assert.deepStrictEqual(JSON.parse(JSON.stringify(api.historyDepths())), {
    undo: 0, redo: 1
  });

  recipe.runs[0].levels.wall.spans_mm = [[0, 500]];
  api.dmAddHood(host.targetId, 'generic_hood_wall_low');
  assert.strictEqual(configuratorModule(recipe, host.targetId).hood_model, undefined,
    'a refused hood attachment leaked into the retained cabinet');
  assert.deepStrictEqual(JSON.parse(JSON.stringify(api.historyDepths())), {
    undo: 0, redo: 1
  }, 'a refused hood attachment destroyed the existing Redo branch');

  // A persisted transient restore record is untrusted. Removing the hood must
  // not commit a restored host that no longer fits its exact wall span.
  recipe.runs[0].levels.wall.spans_mm = [[0, 1200]];
  const wall = configuratorModule(recipe, host.targetId);
  wall.hood_model = { id: 'generic_hood_wall_low', version: 1 };
  wall.__kcs_hood_restore = {
    width_mm: { present: true, value: 1300 },
    hood_model: { present: false }
  };
  api.dmRemoveHood(host.targetId);
  assert.strictEqual(configuratorModule(recipe, host.targetId).width_mm, 600);
  assert.strictEqual(configuratorModule(recipe, host.targetId).hood_model.id,
    'generic_hood_wall_low', 'an unsafe saved hood-host restore replaced the live host');
  assert.deepStrictEqual(JSON.parse(JSON.stringify(api.historyDepths())), {
    undo: 0, redo: 1
  }, 'a refused hood removal changed Undo/Redo history');
});

test('all automatic extension rollback paths use full checkpoints and fit-cache restoration', () => {
  const refuseAt = SOURCE.indexOf('function dmRefuseOrExtend(');
  const askExtendAt = SOURCE.indexOf('function dmAskExtend(', refuseAt);
  const refuseSource = SOURCE.slice(refuseAt, askExtendAt);
  assert.ok(refuseSource.includes('var before = dmSnapshot(recipe)') &&
    refuseSource.includes('_autoState.targetSpans = autoConfigClone(targetSpansBefore)'),
  'the prompted extension rollback still restores only runs/modules');
  const dropAt = SOURCE.indexOf('function dmAttachCatalogDrop(canvas)');
  const replaceAt = SOURCE.indexOf('function dmSetReplaceMode(', dropAt);
  const dropSource = SOURCE.slice(dropAt, replaceAt);
  assert.ok(dropSource.includes('var before = dmSnapshot(recipe)') &&
    dropSource.includes('_autoState.targetSpans = autoConfigClone(targetSpansBefore)'),
  'catalog drop rollback still loses non-lineup state');
  const duplicateAt = SOURCE.indexOf('function dmDuplicateModule(');
  const moveToRunAt = SOURCE.indexOf('function ffMoveSelectionToRun(', duplicateAt);
  const duplicateSource = SOURCE.slice(duplicateAt, moveToRunAt);
  assert.ok(duplicateSource.includes('duplicateTargetSpansBefore') &&
    duplicateSource.includes('_autoState.targetSpans = autoConfigClone(duplicateTargetSpansBefore)'),
  'duplicate rollback still erases unrelated run fit targets');
});

test('run-menu moves own only the wall bands actually moved', () => {
  function moveRecipe() {
    return {
      schema_id: 'kcs.auto_layout_recipe', recipe_version: 2, name: 'Run moves',
      display_label: 'galley', joins: [],
      runs: [
        { id: 'A', kind: 'wall', clear_length_mm: 1200,
          origin_mm: [0, 0], direction: [1, 0], room_facing_normal: [0, -1],
          levels: {
            base: { cabinet_depth_mm: 619, module_ids_start_to_end: ['A1', 'AF'] },
            wall: { cabinet_depth_mm: 389, mount_height_mm: 1480,
              spans_mm: [[0, 1200]], alignment: { achieved: 'full' },
              module_ids_start_to_end: ['W1', 'AWG'] }
          } },
        { id: 'B', kind: 'wall', clear_length_mm: 1200,
          origin_mm: [1200, 1400], direction: [-1, 0], room_facing_normal: [0, 1],
          levels: {
            base: { cabinet_depth_mm: 619, module_ids_start_to_end: ['B1', 'BF'] },
            wall: { cabinet_depth_mm: 389, mount_height_mm: 1480,
              spans_mm: [[0, 1200]], alignment: { achieved: 'full' },
              module_ids_start_to_end: ['BWG'] }
          } }
      ],
      modules: [
        { id: 'A1', run_id: 'A', level: 'base', kind: 'storage', front: 'door',
          width_mm: 600, height_mm: 880, depth_mm: 619 },
        { id: 'AF', run_id: 'A', level: 'base', kind: 'filler', front: 'open',
          width_mm: 600, height_mm: 880, depth_mm: 619 },
        { id: 'B1', run_id: 'B', level: 'base', kind: 'storage', front: 'door',
          width_mm: 600, height_mm: 880, depth_mm: 619 },
        { id: 'BF', run_id: 'B', level: 'base', kind: 'filler', front: 'open',
          width_mm: 600, height_mm: 880, depth_mm: 619 },
        { id: 'W1', run_id: 'A', level: 'wall', kind: 'storage', front: 'door',
          width_mm: 600, height_mm: 800, depth_mm: 389 },
        { id: 'AWG', run_id: 'A', level: 'wall', kind: 'filler', front: 'open',
          width_mm: 600, height_mm: 800, depth_mm: 389 },
        { id: 'BWG', run_id: 'B', level: 'wall', kind: 'filler', front: 'open',
          width_mm: 1200, height_mm: 800, depth_mm: 389 }
      ],
      build_settings: { resolved_dimensions: {
        base_height_mm: 880, cabinet_depth_mm: 619,
        wall_cabinet_height_mm: 800, wall_cabinet_depth_mm: 389
      } }
    };
  }

  let recipe = moveRecipe();
  sandbox.CM.loadAutoForEdit({
    recipe, run_length: 1200, leg_b_length: 1200, shape: 'galley'
  });
  let api = sandbox.__kcsAppTest;
  api.dmSelectOnly('A1');
  api.dmMoveSelectionToRun('B', 0);
  assert.strictEqual(recipe.modules.find((entry) => entry.id === 'A1').run_id, 'B');
  assert.ok(!recipe.provenance || !recipe.provenance.wall_manual_run_ids,
    'moving a base cabinet incorrectly claimed the destination wall band');

  recipe = moveRecipe();
  sandbox.CM.loadAutoForEdit({
    recipe, run_length: 1200, leg_b_length: 1200, shape: 'galley'
  });
  api = sandbox.__kcsAppTest;
  api.dmSelectOnly('W1');
  api.dmMoveSelectionToRun('B', 0);
  assert.strictEqual(recipe.modules.find((entry) => entry.id === 'W1').run_id, 'B');
  assert.deepStrictEqual(
    Array.from(recipe.provenance.wall_manual_run_ids).sort(), ['A', 'B'],
    'a wall move did not protect both its opened source band and edited destination band'
  );
});

test('loading another placed kitchen clears the previous document history', () => {
  chooseDetailedInteriors();
  const first = {
    schema_id: 'kcs.auto_layout_recipe', recipe_version: 2,
    runs: [{ id: 'A', kind: 'wall', clear_length_mm: 600,
      levels: { base: { module_ids_start_to_end: ['A1'] } } }],
    modules: [{ id: 'A1', run_id: 'A', level: 'base', kind: 'storage',
      front: 'door', width_mm: 600, height_mm: 880, depth_mm: 619 }],
    build_settings: { resolved_dimensions: { base_height_mm: 880, cabinet_depth_mm: 619 } }
  };
  sandbox.CM.loadAutoForEdit({ recipe: first, run_length: 600, shape: 'straight' });
  const api = sandbox.__kcsAppTest;
  api.dmSelectOnly('A1');
  api.dmSetOpenAmount(['A1'], 100);
  assert.deepStrictEqual(
    JSON.parse(JSON.stringify(api.historyDepths())), { undo: 1, redo: 0 });

  const second = {
    schema_id: 'kcs.auto_layout_recipe', recipe_version: 2,
    runs: [{ id: 'Z', kind: 'wall', clear_length_mm: 900,
      levels: { base: { module_ids_start_to_end: ['Z1'] } } }],
    modules: [{ id: 'Z1', run_id: 'Z', level: 'base', kind: 'storage',
      front: 'door', width_mm: 900, height_mm: 880, depth_mm: 619 }],
    build_settings: { resolved_dimensions: { base_height_mm: 880, cabinet_depth_mm: 619 } }
  };
  sandbox.CM.loadAutoForEdit({ recipe: second, run_length: 900, shape: 'straight' });
  assert.deepStrictEqual(
    JSON.parse(JSON.stringify(api.historyDepths())), { undo: 0, redo: 0 });
  api.dmUndoStep();
  assert.strictEqual(api.dmActiveRecipe(), second);
  assert.deepStrictEqual(second.runs.map((run) => run.id), ['Z'],
    'Undo injected the previously loaded kitchen into the new root');
});

test('switching Auto and Free Design families cannot update the old placed root', () => {
  const fresh = bootFreshSandbox('en-US');
  const api = fresh.__kcsAppTest;
  const previousConfirm = fresh.confirm;
  fresh.confirm = function () { return true; };
  let freeformBuilds = 0;
  let freeformUpdates = 0;
  fresh.sketchup = {
    cm_build_freeform_scene() { freeformBuilds++; },
    cm_update_freeform_scene() { freeformUpdates++; },
    cm_plan_auto_layout() {}
  };
  const recipe = {
    schema_id: 'kcs.auto_layout_recipe', recipe_version: 2, name: 'Placed Auto',
    runs: [{ id: 'A', kind: 'wall', clear_length_mm: 1800,
      origin_mm: [0, 0], direction: [1, 0], room_facing_normal: [0, -1],
      levels: { base: { module_ids_start_to_end: ['A1'] } } }],
    modules: [{ id: 'A1', run_id: 'A', level: 'base', kind: 'storage', front: 'door',
      width_mm: 1800, height_mm: 880, depth_mm: 619, drawers: 0, shelves: 1 }],
    build_settings: { resolved_dimensions: { base_height_mm: 880, tall_height_mm: 2100,
      cabinet_depth_mm: 619, wall_cabinet_height_mm: 800,
      wall_cabinet_depth_mm: 389, wall_mount_height_mm: 1500 } }
  };

  try {
    fresh.CM.loadAutoForEdit({
      recipe, run_length: 1800, shape: 'straight', edit_target_token: 'auto-root'
    });
    assert.strictEqual(api.autoEditing(), true);
    const scratchClicks = fresh.document.getElementById('autoStartScratch').fire('click');
    assert.strictEqual(scratchClicks, 1,
      'the Start from scratch control has no click listener');
    assert.strictEqual(api.dmLoadedRecipe().schema_id, 'kcs.freeform_scene',
      'Start from scratch returned without switching: ' +
      fresh.document.getElementById('toast').textContent);
    assert.strictEqual(api.autoEditing(), false,
      'entering Free Design retained an incompatible Auto update target');
    assert.strictEqual(api.autoEditTargetToken(), null);

    let scene = api.dmLoadedRecipe();
    const entry = fresh.KCSFreeform.placementFromCard(scene, {
      category: 'Base', front: 'door', wmm: 600, hmm: 880, dmm: 619,
      drawers: 0, shelves: 1, name: 'Base 600'
    }, 'F1');
    scene = fresh.KCSFreeform.insert(scene, entry, 'A', 0);
    assert.ok(scene);
    api.ffUpdateScene(scene);
    fresh.document.getElementById('autoCreate').fire('click');
    assert.strictEqual(freeformBuilds, 1,
      'a new Free Design scene was not generated as a new kitchen');
    assert.strictEqual(freeformUpdates, 0,
      'a new Free Design scene tried to overwrite the previously loaded Auto root');

    fresh.CM.loadAutoForEdit({
      recipe: scene, freeform: true, edit_target_token: 'freeform-root'
    });
    assert.strictEqual(api.autoEditing(), true);
    fresh.document.getElementById('autoUseRecommendation').fire('click');
    assert.strictEqual(api.autoEditing(), false,
      'resetting a placed Free Design root to Auto retained the freeform update target');
    assert.strictEqual(api.autoEditTargetToken(), null);
  } finally {
    fresh.confirm = previousConfirm;
  }
});

test('returning to Configurator never replans an existing Auto or Free Design document', () => {
  const fresh = bootFreshSandbox('en-US');
  const api = fresh.__kcsAppTest;
  const calls = [];
  fresh.sketchup = { cm_plan_auto_layout(...args) { calls.push(args); } };
  fresh.setTimeout = function (fn) { fn(); return 1; };
  fresh.document.getElementById('workflowAuto').fire('click');
  assert.strictEqual(calls.length, 1);
  const recipe = configuratorHostRecipe('base').recipe;
  assert.strictEqual(fresh.CM.receiveAutoRecipe(
    recipe, calls[0][3], { counts: {} }, false), true);

  fresh.document.getElementById('workflowCatalog').fire('click');
  fresh.document.getElementById('workflowAuto').fire('click');
  assert.strictEqual(calls.length, 1,
    'tab re-entry silently regenerated an existing recommendation');
  assert.strictEqual(api.dmLoadedRecipe(), recipe);
  assert.strictEqual(api.autoPending(), false);

  const scene = fresh.KCSFreeform.sceneFromRecipe(recipe);
  assert.strictEqual(fresh.CM.loadAutoForEdit({ recipe: scene }), true);
  fresh.document.getElementById('workflowCatalog').fire('click');
  fresh.document.getElementById('workflowAuto').fire('click');
  assert.strictEqual(calls.length, 1,
    'a Free Design scene was sent through the Auto planner on tab re-entry');
  assert.strictEqual(api.dmLoadedRecipe(), scene);
  assert.strictEqual(api.autoPending(), false);
  assert.strictEqual(api.autoPlanningError(), '');
});

test('forced regeneration preserves a continuous worktop from the retained recipe', () => {
  const fresh = bootFreshSandbox('en-US');
  const api = fresh.__kcsAppTest;
  const recipe = configuratorHostRecipe('base').recipe;
  recipe.runs[0].clear_length_mm = 1800;
  recipe.modules.filter((entry) => entry.id === 'B-gap')[0].width_mm = 1200;
  recipe.build_settings.seamless_worktop = true;
  assert.strictEqual(fresh.CM.loadAutoForEdit({ recipe }), true);

  const plans = [];
  fresh.sketchup = { cm_plan_auto_layout(...args) { plans.push(args); } };
  fresh.confirm = function () { return true; };
  fresh.setTimeout = function (fn) { fn(); return 1; };
  fresh.document.getElementById('autoRegenerate').fire('click');
  assert.strictEqual(plans.length, 1);

  const replacement = JSON.parse(JSON.stringify(recipe));
  delete replacement.build_settings.seamless_worktop;
  assert.strictEqual(fresh.CM.receiveAutoRecipe(
    replacement, plans[0][3], { counts: {} }, false), true);
  assert.strictEqual(api.dmLoadedRecipe().build_settings.seamless_worktop, true,
    'a successful forced plan forgot the worktop choice held in its recovery checkpoint');
});

test('a failed Start from scratch conversion preserves the Auto document transactionally', () => {
  const fresh = bootFreshSandbox('en-US');
  chooseDetailedInteriors(fresh);
  const api = fresh.__kcsAppTest;
  const recipe = configuratorHostRecipe('base').recipe;
  assert.strictEqual(fresh.CM.loadAutoForEdit({
    recipe, edit_target_token: 'auto-root'
  }), true);
  ['dmInspWidth', 'dmInspHeight', 'dmInspDepth'].forEach((id) => {
    fresh.document.getElementById(id).parentNode = makeEl('label');
  });
  api.dmSelectOnly('B1');
  api.dmSetOpenAmount(['B1'], 50);
  const historyBefore = JSON.parse(JSON.stringify(api.historyDepths()));
  const originalConverter = fresh.KCSFreeform.sceneFromRecipe;
  fresh.KCSFreeform.sceneFromRecipe = function () {
    throw new Error('conversion failed');
  };
  fresh.confirm = function () { return true; };
  try {
    fresh.document.getElementById('autoStartScratch').fire('click');
  } finally {
    fresh.KCSFreeform.sceneFromRecipe = originalConverter;
  }

  assert.strictEqual(api.dmLoadedRecipe(), recipe);
  assert.strictEqual(api.autoEditing(), true);
  assert.strictEqual(api.autoEditTargetToken(), 'auto-root');
  assert.deepStrictEqual(JSON.parse(JSON.stringify(api.historyDepths())), historyBefore,
    'failed conversion erased the current document history');
  assert.match(fresh.document.getElementById('toast').textContent,
    /free placement could not be started.*conversion failed/i);
});

test('picked-line changes preserve valid drafts and never inherit a placed-root update target', () => {
  const fresh = bootFreshSandbox('en-US');
  const api = fresh.__kcsAppTest;
  const recipe = {
    schema_id: 'kcs.auto_layout_recipe', recipe_version: 2, name: 'Placed root',
    runs: [{ id: 'A', kind: 'wall', clear_length_mm: 1200,
      origin_mm: [0, 0], direction: [1, 0], room_facing_normal: [0, -1],
      levels: { base: { module_ids_start_to_end: ['A1'] } } }],
    modules: [{ id: 'A1', run_id: 'A', level: 'base', kind: 'storage',
      front: 'door', width_mm: 1200, height_mm: 880, depth_mm: 619,
      drawers: 0, shelves: 1 }],
    build_settings: { resolved_dimensions: { base_height_mm: 880,
      cabinet_depth_mm: 619, wall_cabinet_height_mm: 800,
      wall_cabinet_depth_mm: 389, wall_mount_height_mm: 1500 } }
  };
  fresh.CM.loadAutoForEdit({
    recipe, run_length: 1200, shape: 'straight', edit_target_token: 'placed-root'
  });

  fresh.CM.setSelectedLineData({ error: 'Unsupported edge graph' });
  assert.strictEqual(api.dmLoadedRecipe(), recipe,
    'a transient bad edge selection discarded a valid placed draft');
  assert.strictEqual(api.autoEditTargetToken(), 'placed-root',
    'a refused edge selection ended the valid placed-root session');

  const picked = {
    display_label: 'linear', topology: { label: null }, tolerances: {},
    runs: [{ id: 'P', clear_length_mm: 3000, origin_mm: [10, 20],
      direction: [1, 0], room_facing_normal: [0, -1],
      room_facing_normal_status: 'inferred' }]
  };
  const plans = [];
  fresh.sketchup = { cm_plan_auto_layout(...args) { plans.push(args); } };
  fresh.setTimeout = function (fn) { fn(); return 1; };
  fresh.CM.setSelectedLineData(picked);
  assert.strictEqual(api.autoEditing(), false,
    'a new room graph retained the old root in Update mode');
  assert.strictEqual(api.autoEditTargetToken(), null);
  assert.strictEqual(api.dmLoadedRecipe(), null,
    'the previous root recipe survived into the new room document');

  fresh.document.getElementById('loadSelectedLines').fire('click');
  assert.strictEqual(plans.length, 1);
  fresh.CM.receiveAutoRecipe(recipe, plans[0][3], { counts: {} }, true);
  fresh.CM.setSelectedLineData(JSON.parse(JSON.stringify(picked)));
  assert.strictEqual(api.dmLoadedRecipe(), recipe,
    'a repeated callback for identical picked geometry erased manual edits');

  const empty = bootFreshSandbox('en-US');
  const emptyApi = empty.__kcsAppTest;
  empty.document.getElementById('workflowAuto').fire('click');
  empty.CM.setSelectedLineData({ error: 'Bad transient pick' });
  assert.strictEqual(emptyApi.autoPlanningError(), 'Bad transient pick');
  empty.CM.setSelectedLineData(null);
  assert.strictEqual(emptyApi.autoPlanningError(), '',
    'deselecting a refused transient pick left Generate permanently poisoned');
});

test('Free Design construction controls update the scene without calling the Auto planner', () => {
  const fresh = bootFreshSandbox('en-US');
  const api = fresh.__kcsAppTest;
  let plannerCalls = 0;
  fresh.sketchup = { cm_plan_auto_layout() { plannerCalls++; } };
  const source = {
    schema_id: 'kcs.auto_layout_recipe', recipe_version: 2,
    runs: [{ id: 'A', kind: 'wall', clear_length_mm: 3000,
      origin_mm: [0, 0], direction: [1, 0], room_facing_normal: [0, -1],
      levels: { base: { module_ids_start_to_end: [] } } }],
    modules: [],
    build_settings: { style_id: 'smooth', builder_options: {},
      resolved_dimensions: { base_height_mm: 880, cabinet_depth_mm: 619,
        wall_cabinet_height_mm: 800, wall_cabinet_depth_mm: 389,
        wall_mount_height_mm: 1500 } }
  };
  let scene = fresh.KCSFreeform.sceneFromRecipe(source);
  const cabinet = fresh.KCSFreeform.placementFromCard(scene, {
    category: 'Base', front: 'door', wmm: 600, hmm: 880, dmm: 619,
    drawers: 0, shelves: 1, name: 'Base 600'
  }, 'F1');
  scene = fresh.KCSFreeform.insert(scene, cabinet, 'A', 0);
  fresh.CM.loadAutoForEdit({ recipe: scene, edit_target_token: 'freeform-root' });

  const thickness = fresh.document.getElementById('panelThickness');
  thickness.value = '2';
  thickness.fire('change');
  const updated = api.dmLoadedRecipe();
  assert.strictEqual(plannerCalls, 0,
    'a Free Design construction change was sent to LayoutRecipe parsing');
  assert.strictEqual(updated.build_settings.resolved_dimensions.carcass_thickness_mm, 20);
  assert.strictEqual(updated.build_settings.builder_options.panel_thickness, 20);
  assert.strictEqual(api.autoEditTargetToken(), 'freeform-root');
});

test('an unavailable or throwing planner bridge releases the Configurator pending state', () => {
  [
    {},
    { cm_plan_auto_layout() { throw new Error('bridge failure'); } }
  ].forEach(function (bridge) {
    const fresh = bootFreshSandbox('en-US');
    fresh.setTimeout = function (fn) { fn(); return 1; };
    fresh.sketchup = bridge;
    fresh.document.getElementById('workflowAuto').fire('click');
    assert.strictEqual(fresh.__kcsAppTest.autoPending(), false,
      'a failed planner dispatch left the Configurator permanently pending');
    assert.ok(fresh.__kcsAppTest.autoPlanningError().length > 0,
      'a failed planner dispatch did not expose a retryable error');
  });
});

test('a failed Regenerate restores the exact Free Design draft and edit target', () => {
  const fresh = bootFreshSandbox('en-US');
  ['dmInspWidth', 'dmInspHeight', 'dmInspDepth'].forEach((id) => {
    fresh.document.getElementById(id).parentNode = makeEl('label');
  });
  const source = configuratorHostRecipe('base').recipe;
  let scene = fresh.KCSFreeform.sceneFromRecipe(source);
  scene.runs[0].clear_length_mm = 1800;
  scene = fresh.KCSFreeform.insert(scene,
    fresh.KCSFreeform.placementFromCard(scene, {
      category: 'Base', front: 'door', wmm: 600, name: 'Base 600'
    }, 'F1'), 'A', 0);
  assert.ok(scene);
  fresh.sketchup = {};
  fresh.confirm = function () { return true; };
  fresh.setTimeout = function (fn) { fn(); return 1; };
  assert.strictEqual(fresh.CM.loadAutoForEdit({
    recipe: scene, freeform: true, shape: 'straight', run_length: 1800,
    leg_b_length: 0, leg_c_length: 0, peninsula_length: 0,
    seed: 7, edit_target_token: 'freeform-root'
  }), true);

  const api = fresh.__kcsAppTest;
  const replacement = CONTEXT_MENU_CONTRACT.base_replacements
    .find((item) => item.front === 'built_in_dishwasher_598');
  assert.strictEqual(api.dmConfiguratorStandaloneAdapter('F1')
    .applyProduct(replacement, true), true);
  assert.deepStrictEqual(Array.from(api.menuRestoreIds()), ['F1']);
  const retainedScene = api.dmLoadedRecipe();

  fresh.document.getElementById('autoRegenerate').fire('click');
  assert.strictEqual(api.dmLoadedRecipe(), retainedScene,
    'failed Regenerate discarded the last buildable Free Design scene');
  assert.strictEqual(api.autoEditing(), true,
    'failed cross-family Regenerate lost Update mode');
  assert.strictEqual(api.autoEditTargetToken(), 'freeform-root',
    'failed cross-family Regenerate lost the exact placed-root token');
  assert.strictEqual(fresh.document.getElementById('autoSeed').value, '7',
    'failed Regenerate kept the unbuilt variation seed');
  assert.strictEqual(api.autoPending(), false);
  assert.strictEqual(fresh.document.getElementById('autoCreate').disabled, false,
    'the restored buildable scene remained disabled after planner failure');
  assert.match(fresh.document.getElementById('toast').textContent,
    /planner is unavailable/i);
  assert.deepStrictEqual(Array.from(api.menuRestoreIds()), ['F1'],
    'failed Regenerate forgot how to restore the retained product host');
  assert.strictEqual(api.dmConfiguratorStandaloneAdapter('F1')
    .applyProduct(replacement, false), true);
  assert.strictEqual(api.dmLoadedRecipe().placements
    .find((entry) => entry.id === 'F1').front, 'door');
});

test('shared finish controls update native Settings without reviving Configurator 3D', () => {
  const fresh = bootFreshSandbox('en-US');
  const pending = Object.create(null);
  let nextTimer = 1;
  fresh.setTimeout = function (fn) { const id = nextTimer++; pending[id] = fn; return id; };
  fresh.clearTimeout = function (id) { delete pending[id]; };
  const flush = function () {
    Object.keys(pending).forEach(function (id) {
      const fn = pending[id]; delete pending[id]; fn();
    });
  };
  const pane = fresh.document.getElementById('viewpane');
  pane.classList.contains = function (name) { return name === 'on'; };
  let autoPreviews = 0;
  let singlePreviews = 0;
  let nativePreviews = 0;
  fresh.sketchup = {
    cm_preview_auto_layout() { autoPreviews++; },
    cm_preview_mesh() { singlePreviews++; },
    cm_line_preview_update() { nativePreviews++; }
  };
  fresh.CM.previewCard({ category: 'Base', front: 'door', wmm: 600, hmm: 880, dmm: 619 });
  const recipe = {
    schema_id: 'kcs.auto_layout_recipe', recipe_version: 2,
    runs: [{ id: 'A', kind: 'wall', clear_length_mm: 1200,
      levels: { base: { module_ids_start_to_end: ['A1'] } } }],
    modules: [{ id: 'A1', run_id: 'A', level: 'base', kind: 'storage',
      front: 'door', width_mm: 1200, height_mm: 880, depth_mm: 619,
      drawers: 0, shelves: 1 }],
    build_settings: { resolved_dimensions: { base_height_mm: 880,
      cabinet_depth_mm: 619, wall_cabinet_height_mm: 800,
      wall_cabinet_depth_mm: 389 } }
  };
  fresh.CM.loadAutoForEdit({ recipe, run_length: 1200, edit_target_token: 'root' });
  fresh.CM.linePreviewToolbarAction('enable');
  const previewsBeforeSharedControls = autoPreviews;
  const nativeBeforeSharedControls = nativePreviews;

  fresh.document.getElementById('openAmt').value = '50';
  fresh.document.getElementById('openAmt').fire('input');
  fresh.document.getElementById('textureWidth').fire('change');
  fresh.CM.finishUploaded('Oak', '#aabbcc', '', 610, 610);
  flush();
  assert.strictEqual(autoPreviews - previewsBeforeSharedControls, 0,
    'shared controls revived the retired Configurator 3D preview');
  assert.ok(nativePreviews - nativeBeforeSharedControls >= 1,
    'shared controls did not refresh the enabled native viewport');
  assert.strictEqual(singlePreviews, 0,
    'a stale catalog-card debounce replaced the whole-kitchen preview');

  const nativeAfterSharedControls = nativePreviews;
  fresh.document.getElementById('openAmt').fire('input');
  flush();
  assert.ok(nativePreviews > nativeAfterSharedControls,
    'the native viewport did not follow the next Settings change');
});

test('loading a legacy Configurator file keeps embedded detailed 3D retired', () => {
  const fresh = bootFreshSandbox('en-US');
  fresh.setTimeout = function (fn) { fn(); return 1; };
  const pane = fresh.document.getElementById('viewpane');
  pane.classList.contains = function (name) { return name === 'on'; };
  let previews = 0;
  fresh.sketchup = { cm_preview_auto_layout() { previews++; } };
  assert.strictEqual(fresh.CM.loadConfiguratorConfig({
    schema_id: 'kcs.configurator_config', version: 1,
    recipe: configuratorHostRecipe('base').recipe
  }), true);
  assert.strictEqual(previews, 0,
    'loading a legacy configuration revived the retired detailed 3D viewer');
  assert.strictEqual(fresh.__kcsAppTest.previewPolicy().detailedEnabled, false);
  assert.strictEqual(fresh.__kcsAppTest.previewPolicy().detailedLive, false);
});

test('shared preview failures stay recoverable and Auto never calls its retired bridge', () => {
  const fresh = bootFreshSandbox('en-US');
  const api = fresh.__kcsAppTest;
  fresh.setTimeout = function (fn) { fn(); return 1; };
  fresh.clearTimeout = function () {};
  const pane = fresh.document.getElementById('viewpane');
  pane.classList.contains = function (name) { return name === 'on'; };
  let retiredCalls = 0;
  fresh.sketchup = {
    cm_preview_mesh() { throw new Error('bridge closed'); },
    cm_preview_auto_layout() { retiredCalls++; throw new Error('bridge closed'); }
  };

  assert.doesNotThrow(() => fresh.CM.previewCard({
    category: 'Base', front: 'door', wmm: 600, hmm: 880, dmm: 619
  }));
  assert.strictEqual(api.previewState().loading, false,
    'a failed single-cabinet preview left the loading indicator active');
  assert.match(fresh.document.getElementById('toast').textContent,
    /preview request could not be sent/i);

  const recipe = {
    schema_id: 'kcs.auto_layout_recipe', recipe_version: 2,
    runs: [{ id: 'A', kind: 'wall', clear_length_mm: 1200,
      levels: { base: { module_ids_start_to_end: ['A1'] } } }],
    modules: [{ id: 'A1', run_id: 'A', level: 'base', kind: 'storage',
      front: 'door', width_mm: 1200, height_mm: 880, depth_mm: 619,
      drawers: 0, shelves: 1 }],
    build_settings: { resolved_dimensions: { base_height_mm: 880,
      cabinet_depth_mm: 619, wall_cabinet_height_mm: 800,
      wall_cabinet_depth_mm: 389 } }
  };
  fresh.CM.loadAutoForEdit({ recipe, edit_target_token: 'preview-root' });
  assert.doesNotThrow(() => api.scheduleAuto3dPreview(true));
  assert.strictEqual(api.previewState().loading, false,
    'the retired Auto route changed the shared viewer loading state');
  assert.strictEqual(retiredCalls, 0,
    'native Settings called the retired Auto 3D bridge');
});

test('original Catalog 3D callbacks still accept only the current request once', () => {
  const fresh = bootFreshSandbox('en-US');
  const api = fresh.__kcsAppTest;
  const calls = [];
  fresh.setTimeout = function (fn) { fn(); return 1; };
  fresh.clearTimeout = function () {};
  fresh.sketchup = {
    cm_preview_mesh(...args) { calls.push(args); }
  };
  const pane = fresh.document.getElementById('viewpane');
  pane.classList.contains = function (name) { return name === 'on'; };
  const hint = fresh.document.querySelector('#viewpane .viewhint');
  hint.textContent = 'Current preview';
  fresh.CM.previewCard({
    category: 'Base', front: 'door', wmm: 600, hmm: 880, dmm: 619
  });
  assert.ok(calls.length > 0,
    'the original Catalog preview no longer dispatched its mesh request');
  const originalHint = hint.textContent;
  const firstId = calls[calls.length - 1][6 - 1];
  assert.strictEqual(firstId, api.previewState().generation);
  assert.strictEqual(api.previewState().loading, true);

  fresh.previewMeshError('future error', firstId + 1);
  fresh.previewMeshError('malformed error', String(firstId) + 'junk');
  assert.strictEqual(api.previewState().loading, true,
    'an unissued preview callback cleared the current loading state');
  assert.strictEqual(hint.textContent, originalHint);

  fresh.previewMeshError('current error', firstId);
  assert.strictEqual(api.previewState().loading, false);
  assert.match(hint.textContent, /current error/);
  fresh.previewMeshError('duplicate error', firstId);
  assert.doesNotMatch(hint.textContent, /duplicate error/,
    'a duplicate preview error overwrote the accepted response');

  api.schedulePreview();
  const secondId = api.previewState().generation;
  const currentMesh = { marker: 'current', materials: {}, textures: {} };
  const duplicateMesh = { marker: 'duplicate', materials: {}, textures: {} };
  fresh.setPreviewMesh(duplicateMesh, secondId + 1);
  assert.notStrictEqual(api.previewState().data, duplicateMesh,
    'an unissued future mesh replaced the current preview');
  fresh.setPreviewMesh(currentMesh, secondId);
  assert.strictEqual(api.previewState().data, currentMesh);
  fresh.setPreviewMesh(duplicateMesh, secondId);
  assert.strictEqual(api.previewState().data, currentMesh,
    'a duplicate mesh callback replaced the accepted preview');
});

test('a missing or failed Update bridge never creates a duplicate kitchen', () => {
  const fresh = bootFreshSandbox('en-US');
  const recipe = {
    schema_id: 'kcs.auto_layout_recipe', recipe_version: 2,
    runs: [{ id: 'A', kind: 'wall', clear_length_mm: 1200,
      levels: { base: { module_ids_start_to_end: ['A1'] } } }],
    modules: [{ id: 'A1', run_id: 'A', level: 'base', kind: 'storage',
      front: 'door', width_mm: 1200, height_mm: 880, depth_mm: 619,
      drawers: 0, shelves: 1 }],
    build_settings: { resolved_dimensions: { base_height_mm: 880,
      cabinet_depth_mm: 619, wall_cabinet_height_mm: 800,
      wall_cabinet_depth_mm: 389 } }
  };
  let builds = 0;
  fresh.sketchup = { cm_build_auto_layout() { builds++; } };
  fresh.document.getElementById('autoRunLength').value = '180';
  fresh.CM.loadAutoForEdit({ recipe, edit_target_token: 'exact-root' });
  const create = fresh.document.getElementById('autoCreate');
  create.fire('click');
  assert.strictEqual(builds, 0,
    'an unavailable Update callback silently generated a second kitchen');
  assert.match(fresh.document.getElementById('toast').textContent, /updating.*unavailable/i);

  fresh.sketchup.cm_update_auto_layout = function () { throw new Error('bridge closed'); };
  assert.doesNotThrow(() => create.fire('click'));
  assert.strictEqual(builds, 0,
    'a failed Update callback fell back to generating a second kitchen');
  assert.match(fresh.document.getElementById('toast').textContent,
    /update request could not be sent/i);
});

test('a tokenless placed-root payload is a new draft, never an implicit Update target', () => {
  const fresh = bootFreshSandbox('en-US');
  const recipe = configuratorHostRecipe('base').recipe;
  let builds = 0;
  let updates = 0;
  fresh.sketchup = {
    cm_build_auto_layout() { builds++; },
    cm_update_auto_layout() { updates++; }
  };

  assert.strictEqual(fresh.CM.loadAutoForEdit({ recipe }), true);
  assert.strictEqual(fresh.__kcsAppTest.autoEditing(), false);
  assert.strictEqual(fresh.__kcsAppTest.autoEditTargetToken(), null);
  assert.strictEqual(fresh.document.getElementById('autoCreate').textContent,
    'Generate kitchen from selected lines');
  fresh.document.getElementById('autoCreate').fire('click');
  assert.strictEqual(builds, 1);
  assert.strictEqual(updates, 0,
    'a tokenless payload updated whichever placed kitchen happened to be selected');
});

test('Generate and Update dispatch only once when the action is double-clicked', () => {
  ['generate', 'update'].forEach(function (mode) {
    const fresh = bootFreshSandbox('en-US');
    const timers = [];
    fresh.setTimeout = function (fn, delay) {
      timers.push({ fn, delay });
      return timers.length;
    };
    fresh.clearTimeout = function () {};
    const recipe = configuratorHostRecipe('base').recipe;
    let builds = 0;
    let updates = 0;
    let buildToken = null;
    let updateToken = null;
    fresh.sketchup = {
      cm_build_auto_layout() {
        builds++;
        buildToken = arguments[arguments.length - 1];
      },
      cm_update_auto_layout() {
        updates++;
        updateToken = arguments[arguments.length - 1];
      }
    };
    const payload = { recipe };
    if (mode === 'update') payload.edit_target_token = 'exact-root';
    assert.strictEqual(fresh.CM.loadAutoForEdit(payload), true);

    const create = fresh.document.getElementById('autoCreate');
    create.fire('click');
    create.fire('click');
    assert.strictEqual(builds, mode === 'generate' ? 1 : 0,
      'double-click dispatched duplicate generation callbacks');
    assert.strictEqual(updates, mode === 'update' ? 1 : 0,
      'double-click dispatched duplicate update callbacks');
    assert.strictEqual(fresh.__kcsAppTest.autoBuildDispatchPending(), true);
    assert.strictEqual(create.disabled, true,
      'the action remained enabled while its callback was in flight');

    const release = timers.filter(function (timer) { return timer.delay === 330000; })[0];
    assert.ok(release, 'the duplicate-dispatch guard did not schedule its watchdog');
    const dispatchedToken = mode === 'generate' ? buildToken : updateToken;
    assert.strictEqual(typeof dispatchedToken, 'string');
    assert.strictEqual(fresh.CM.autoBuildFinished('stale-' + dispatchedToken), false,
      'a stale Ruby completion unlocked the current Configurator operation');
    assert.strictEqual(fresh.__kcsAppTest.autoBuildDispatchPending(), true);
    assert.strictEqual(fresh.CM.autoBuildFinished(dispatchedToken), true,
      'Ruby could not explicitly report Configurator build completion');
    assert.strictEqual(fresh.__kcsAppTest.autoBuildDispatchPending(), false);
    assert.strictEqual(create.disabled, false,
      'the retry guard did not release after Ruby completed the operation');

    create.fire('click');
    assert.strictEqual(fresh.__kcsAppTest.autoBuildDispatchPending(), true);
    assert.notStrictEqual(mode === 'generate' ? buildToken : updateToken, dispatchedToken,
      'a later Configurator operation reused the stale dispatch token');
    // The first operation's delayed watchdog must not unlock this second one.
    release.fn();
    assert.strictEqual(fresh.__kcsAppTest.autoBuildDispatchPending(), true,
      'a stale dispatch watchdog unlocked a newer operation');
    const watchdog = timers.filter(function (timer) { return timer.delay === 330000; })[1];
    assert.ok(watchdog, 'a lost Ruby completion signal had no safety watchdog');
    watchdog.fn();
    assert.strictEqual(fresh.__kcsAppTest.autoBuildDispatchPending(), false,
      'the last-resort dispatch watchdog did not recover the action');
  });
});

test('loading a Configurator kitchen ends stale cabinet and island edit modes', () => {
  const fresh = bootFreshSandbox('en-US');
  const recipe = configuratorHostRecipe('base').recipe;
  const api = fresh.__kcsAppTest;

  fresh.CM.loadForEdit({
    category: 'Base', front: 'door', width: 600, height: 800, depth: 600,
    plinth_h: 80, shelves: 1, hinge: 'left', doors: 'single', drawers: 0
  }, 1);
  assert.deepStrictEqual(JSON.parse(JSON.stringify(api.selectionEditModes())),
    { cabinet: true, island: false });
  assert.strictEqual(fresh.CM.loadAutoForEdit({
    recipe, edit_target_token: 'configurator-root'
  }), true);
  assert.deepStrictEqual(JSON.parse(JSON.stringify(api.selectionEditModes())),
    { cabinet: false, island: false },
    'opening a Configurator root left ordinary-cabinet Update armed');

  fresh.CM.loadIslandForEdit({ name: 'Loaded island' }, 1);
  assert.deepStrictEqual(JSON.parse(JSON.stringify(api.selectionEditModes())),
    { cabinet: false, island: true });
  assert.strictEqual(fresh.CM.loadConfiguratorConfig({
    schema_id: 'kcs.configurator_config', version: 1,
    recipe: { schema_id: 'kcs.auto_layout_recipe', recipe_version: 2,
      runs: [null], modules: [] }
  }), false);
  assert.deepStrictEqual(JSON.parse(JSON.stringify(api.selectionEditModes())),
    { cabinet: false, island: true },
    'a rejected file ended the active island edit session');
  assert.strictEqual(fresh.CM.loadConfiguratorConfig({
    schema_id: 'kcs.configurator_config', version: 1,
    recipe
  }), true);
  assert.deepStrictEqual(JSON.parse(JSON.stringify(api.selectionEditModes())),
    { cabinet: false, island: false },
    'loading a Configurator file left island Update armed');
});

test('Configurator document replacement closes a nested Custom handoff transactionally', () => {
  const fresh = bootFreshSandbox('en-US');
  const api = fresh.__kcsAppTest;
  const host = configuratorHostRecipe('base');
  ['dmInspWidth', 'dmInspHeight', 'dmInspDepth'].forEach((id) => {
    fresh.document.getElementById(id).parentNode = makeEl('label');
  });
  assert.strictEqual(fresh.CM.loadAutoForEdit({
    recipe: host.recipe, edit_target_token: 'first-root'
  }), true);
  api.dmEditInCustom(host.targetId);
  assert.strictEqual(api.editingModule().id, host.targetId);

  assert.strictEqual(fresh.CM.loadConfiguratorConfig({
    schema_id: 'kcs.configurator_config', version: 1,
    recipe: { schema_id: 'kcs.auto_layout_recipe', recipe_version: 2,
      runs: [null], modules: [] }
  }), false);
  assert.strictEqual(api.editingModule().id, host.targetId,
    'a rejected file closed the nested cabinet edit before replacing anything');
  api.dmSelectOnly(host.targetId);
  api.dmSetReplaceMode(host.targetId, 'refrigeration');
  assert.deepStrictEqual(Array.from(api.selection()), [host.targetId]);
  assert.deepStrictEqual(JSON.parse(JSON.stringify(api.transientManipulationState())), {
    replaceTarget: host.targetId, replaceFilter: 'refrigeration',
    dragging: false, cardDragging: false, planDragging: false
  });

  const fromFile = JSON.parse(JSON.stringify(host.recipe));
  fromFile.name = 'Loaded replacement';
  assert.strictEqual(fresh.CM.loadConfiguratorConfig({
    schema_id: 'kcs.configurator_config', version: 1, recipe: fromFile
  }), true);
  assert.strictEqual(api.editingModule(), null,
    'a loaded file retained the prior kitchen cabinet handoff');
  assert.deepStrictEqual(Array.from(api.selection()), [],
    'a loaded file inherited a same-id cabinet selection from the old kitchen');
  assert.deepStrictEqual(JSON.parse(JSON.stringify(api.transientManipulationState())), {
    replaceTarget: null, replaceFilter: null,
    dragging: false, cardDragging: false, planDragging: false
  }, 'a loaded file inherited a replacement/drag mode from the old kitchen');
  assert.strictEqual(fresh.document.getElementById('cApplyToSet').hidden, true);

  api.dmEditInCustom(host.targetId);
  api.dmSelectOnly(host.targetId);
  assert.strictEqual(api.editingModule().id, host.targetId);
  const nextRoot = JSON.parse(JSON.stringify(host.recipe));
  nextRoot.name = 'Second placed root';
  assert.strictEqual(fresh.CM.loadAutoForEdit({
    recipe: nextRoot, edit_target_token: 'second-root'
  }), true);
  assert.strictEqual(api.editingModule(), null,
    'opening another placed root retained the previous root cabinet handoff');
  assert.deepStrictEqual(Array.from(api.selection()), [],
    'opening another root inherited the old root cabinet selection');
});

test('selected-line room-facing default survives the Free Design handoff', () => {
  const api = sandbox.__kcsAppTest;
  const previousTimeout = sandbox.setTimeout;
  const previousConfirm = sandbox.confirm;
  const builds = [];
  let saved = null;
  sandbox.confirm = function () { return true; };
  sandbox.setTimeout = function (fn) { fn(); return 1; };
  sandbox.sketchup = {
    cm_plan_auto_layout() {},
    cm_build_freeform_scene(raw) { builds.push(JSON.parse(raw)); },
    cm_save_config(raw) { saved = JSON.parse(raw); }
  };

  try {
    sandbox.CM.setSelectedLineData({
      display_label: 'linear', topology: { label: null }, tolerances: {},
      runs: [{ id: 'A', clear_length_mm: 3500, origin_mm: [50, 75],
        direction: [1, 0], room_facing_normal: [0, -1],
        room_facing_normal_status: 'inferred' }]
    });
    sandbox.document.getElementById('loadSelectedLines').fire('click');
    // Omit room_input deliberately: converting an older selected-line preview
    // must still stamp the transient picker state into its Free Design scene.
    sandbox.CM.receiveAutoRecipe({
      schema_id: 'kcs.auto_layout_recipe', recipe_version: 2,
      display_label: 'linear',
      runs: [{ id: 'A', kind: 'wall', clear_length_mm: 3500,
        origin_mm: [50, 75], direction: [1, 0], room_facing_normal: [0, -1],
        levels: { base: { cabinet_depth_mm: 619,
          module_ids_start_to_end: ['A1'] } } }],
      modules: [{ id: 'A1', run_id: 'A', level: 'base', kind: 'storage',
        front: 'door', width_mm: 3500, height_mm: 880, depth_mm: 619,
        drawers: 0, shelves: 1 }],
      build_settings: { resolved_dimensions: { base_height_mm: 880,
        cabinet_depth_mm: 619, wall_cabinet_height_mm: 800,
        wall_cabinet_depth_mm: 389, wall_mount_height_mm: 1500,
        tall_height_mm: 2100 } }
    }, sandbox.__kcsAppTest.autoPlanRequest(), { counts: {} }, false);

    sandbox.document.getElementById('autoStartScratch').fire('click');
    let scene = api.dmLoadedRecipe();
    assert.strictEqual(scene.schema_id, 'kcs.freeform_scene');
    assert.deepStrictEqual(
      [scene.room_input.mode, scene.room_input.room_side_confirmed],
      ['picked_run_edges', true],
      'Free Design did not retain the selected-line room-facing default'
    );
    assert.strictEqual(api.autoRoomSideConfirmationRequired(), true);

    const entry = sandbox.KCSFreeform.placementFromCard(scene, {
      category: 'Base', front: 'door', wmm: 600, hmm: 880, dmm: 619,
      drawers: 0, shelves: 1, name: 'Base 600'
    }, 'F1');
    scene = sandbox.KCSFreeform.insert(scene, entry, 'A', 0);
    assert.ok(scene, 'the free-design fixture could not place its cabinet');
    api.ffUpdateScene(scene);

    const create = sandbox.document.getElementById('autoCreate');
    assert.strictEqual(create.disabled, false,
      'a selected-line Free Design scene should be buildable without a second gate');
    assert.strictEqual(api.autoSelectedLinesConfirmed(), true);
    assert.strictEqual(api.dmLoadedRecipe().room_input.room_side_confirmed, true,
      'the room-facing default was not persisted into the Free Design scene');
    create.fire('click');
    assert.strictEqual(builds.length, 1);
    assert.strictEqual(builds[0].room_input.room_side_confirmed, true);

    sandbox.document.getElementById('autoSaveConfig').fire('click');
    assert.ok(saved, 'the confirmed Free Design scene was not saved');
    assert.strictEqual(saved.selected_line_data, null,
      'a Free Design file duplicated transient picker geometry');
    assert.strictEqual(saved.line_room_side_confirmed, true);
    assert.strictEqual(saved.recipe.room_input.room_side_confirmed, true);
  } finally {
    api.clearSelectedLineSource();
    sandbox.confirm = previousConfirm;
    sandbox.setTimeout = previousTimeout;
  }
});




test('Drawer layout menu applies and checks explicit profiles on Catalog and Custom', () => {
  const api = sandbox.__kcsAppTest;
  ['catalog', 'custom'].forEach((surface) => {
    if (surface === 'custom') {
      sandbox.document.getElementById('workflowCustom').fire('click');
      configureStandaloneCustom('Base', 'door');
    } else {
      sandbox.document.getElementById('workflowCatalog').fire('click');
      sandbox.CM.previewCard(standaloneCard('Base', false));
    }
    const adapter = surface === 'custom' ? api.dmCustomStandaloneAdapter() : api.dmCatalogStandaloneAdapter();
    adapter.setFront('drawers', 3, '25_25_50');
    assert.strictEqual(adapter.state().opts.drawer_profile, '25_25_50');
    resetMenu(api);
    if (surface === 'custom') api.dmShowCustomViewportMenu(120, 120);
    else api.dmShowCatalogViewportMenu(120, 120);
    const labels = menuButtonLabels(api.dmMenuElement());
    assert.ok(labels.some((label) => label.includes('✓') && label.includes('Deep bottom')));
    const equalChoice = menuButton(api.dmMenuElement(), 'Equal thirds · 33⅓ / 33⅓ / 33⅓');
    assert.ok(equalChoice && !equalChoice.disabled);
    equalChoice.fire('click');
    assert.strictEqual(adapter.state().opts.drawer_profile, 'equal');
    adapter.setFront('drawers', 4);
    assert.strictEqual(adapter.state().opts.drawer_profile, 'equal');
    assert.strictEqual(adapter.state().drawers, 4);

    adapter.setFront('drawers', 2, '30_70');
    resetMenu(api);
    if (surface === 'custom') api.dmShowCustomViewportMenu(120, 120);
    else api.dmShowCatalogViewportMenu(120, 120);
    const twoTrigger = menuButton(api.dmMenuElement(), '✓ 2 drawers ▸');
    assert.ok(twoTrigger, 'the two-drawer count must open a profile submenu');
    twoTrigger.fire('click');
    const deepTwo = menuButton(api.dmMenuElement(), '✓ Deep bottom · 30 / 70');
    assert.ok(deepTwo && !deepTwo.disabled,
      'the two-drawer deep-bottom profile is missing from the standalone menu');
    deepTwo.fire('click');
    assert.strictEqual(adapter.state().opts.drawer_profile, '30_70');
  });
});

test('Island drawer context menu exposes count profiles and applies them', () => {
  const fresh = bootFreshSandbox('en-US');
  const api = fresh.__kcsAppTest;
  fresh.document.getElementById('workflowIsland').fire('click');
  resetMenu(api);
  api.dmShowIslandViewportMenu(120, 120, 'M2');
  const stack = menuButton(api.dmMenuElement(), 'Drawer stack ▸');
  assert.ok(stack, 'the island module menu must expose Drawer stack');
  stack.fire('click');
  const two = menuButton(api.dmMenuElement(), '2 drawers ▸');
  assert.ok(two, 'the island drawer stack must expose the two-drawer count');
  two.fire('click');
  const deep = menuButton(api.dmMenuElement(), 'Deep bottom · 30 / 70');
  assert.ok(deep && !deep.disabled,
    'the island drawer stack must expose the two-drawer deep-bottom profile');
  deep.fire('click');
  const module = api.dmLoadedRecipe().modules[1];
  assert.strictEqual(module.drawers, 2);
  assert.strictEqual(module.drawer_profile, '30_70');
  assert.strictEqual(api.buildIslandRecipe().modules[1].drawer_profile, '30_70',
    'the island build payload must retain the selected drawer profile');
});

if (!process.exitCode) console.log(passed + ' app-load assertions passed');
