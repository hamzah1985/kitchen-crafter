// Node harness for the 3D direct-manipulation maths in html/app.js.
//
// app.js is one browser IIFE that touches `document` at load, so it cannot be
// required here. Instead the pure functions under test are extracted by name
// from the source and evaluated in isolation — which also means this test fails
// loudly if one of them is renamed or deleted, rather than silently passing.
'use strict';

const fs = require('fs');
const path = require('path');
const assert = require('assert');

const SOURCE = fs.readFileSync(
  path.join(__dirname, '..', 'kitchen_crafter', 'html', 'app.js'), 'utf8');

// Pull `function <name>(...) { ... }` out by brace matching from its header.
function extract(name) {
  const header = new RegExp('\\n  function ' + name + '\\s*\\(');
  const at = SOURCE.search(header);
  assert.ok(at >= 0, 'app.js no longer defines ' + name + '()');
  const open = SOURCE.indexOf('{', SOURCE.indexOf('(', at));
  let depth = 0, i = open;
  for (; i < SOURCE.length; i++) {
    const ch = SOURCE[i];
    if (ch === '{') depth++;
    else if (ch === '}') { depth--; if (!depth) break; }
  }
  return SOURCE.slice(at + 1, i + 1);
}

const NAMES = ['wasteSortingFront', 'barFridgeFront', 'autoStructuralCorner', 'dmModuleMap', 'dmBaseIds', 'dmTakeoffStart', 'dmTakeoffEnd',
  'dmRunCapacity', 'dmProjectOntoRun', 'dmSpans', 'dmSlotIndex', 'dmNearestRun',
  'dmFillerModule', 'dmBalanceRun', 'dmBalanceBaseBand', 'dmRunById', 'dmExactTallPlacement', 'dmTallPlacementMessage', 'dmClearRowsForFront', 'dmMovable',
  'dmLayoutOnlyRefusal', 'dmDimPositionMm', 'dmMoveModule', 'dmInsertModule', 'dmInvert4', 'dmApply4', 'dmHitBox',
  'autoConfigClone', 'dmCopyUiValue', 'dmRemoveModules', 'dmReplaceModule', 'dmMoveSelection', 'dmEditable', 'dmCardIsWall', 'dmCardIsAccessory',
  'supportedWallBlindDoorWidth', 'dmWallBlindCardDoorWidth',
  'dmBaseBlindDrawerDoorProfile',
  'dmCardIsExplicitBaseBlindProduct',
  'dmPreserveExplicitBaseBlindProductEnvelope', 'dmFreeformPlacementFromCard',
  'dmCardIsBaseStructuralBlind', 'dmCardIsWallStructuralBlind',
  'dmCardIsStructuralBlind', 'dmCardHasCompleteRows', 'dmCardIsListed', 'dmCardIsDroppable', 'dmAccessoryModule',
  'dmFinishingSideCapable', 'dmFinishingUpstandCapable', 'dmBoundFinishingNumber',
  'dmSideIsExposed', 'dmFinishingExposureMessage', 'dmFinishingExposureMessageForRuns',
  'dmFinishingParts', 'dmFinishingPartsFromCard',
  'dmModuleFromCard', 'dmFixedProductEntry', 'dmIsRefrigeratorEntry',
  'dmIsRefrigeratorCard', 'dmCanReplaceRefrigerator', 'dmCanReplaceTallCabinet', 'dmCanReplaceEntry',
  'normalizeSinkModel', 'normalizeOvenModel', 'dmOvenProduct', 'dmOvenModelId', 'dmOvenModelReference', 'dmCanSelectOven',
  'dmStoveProduct', 'dmStoveFitsHostWidth', 'dmCanAddStove',
  'dmCanReplaceWithWallMountedHood', 'dmApplyWallMountedHood',
  'dmCanReplaceWithFreestandingWashingMachine',
  'dmApplyFreestandingWashingMachine',
  // Wall band: the spans the upper units are laid into, and the arithmetic that
  // keeps them consumed exactly once the user starts dragging things up there.
  'dmWallBody', 'dmWallIds', 'dmWallSpans', 'dmWallHeightMm', 'dmWallDepthMm',
  'dmWallGapModule', 'dmWallLayout', 'dmBalanceWallBand', 'dmSyncWallAlignment',
  'dmBandOf', 'dmBandIds', 'dmSetBandIds', 'dmBalanceBand',
  // Resizing the run, including growth when a drop will not fit.
  'dmSnapshot', 'dmRestoreField', 'dmRestore', 'dmRunLengthInput',
  'dmWallJoinTakeoff', 'dmWallTakeoffStart', 'dmWallTakeoffEnd',
  'dmTallIntervals', 'dmWallBandRequiresReframe',
  'dmReframeStraightWallBand', 'dmReframeJoinedRun',
  'dmResizeRun', 'dmExtendRun', 'dmExtendStepMm',
  // The JS half of the wall-band ownership contract Ruby reads back out of
  // provenance.wall_manual_run_ids.
  'dmMarkWallManual', 'dmWallRunIds', 'dmMarkWallManualFor', 'dmEditScope',
  // The unit conversions a catalog drop runs its dimensions through. These are
  // extracted rather than stubbed because a card states its size in the DISPLAY
  // unit, and an identity stub would have made the mm round trip look correct
  // at any MM_PER_UNIT.
  'regionalNumber', 'uget', 'umm',
  // The REAL kind switch, not a stand-in. This harness used to hand
  // dmRemoveModules a hand-written autoApplyKind that never touched
  // `module.level`, so every assertion about the level a removal leaves behind
  // was testing the stub. autoApplyKind is precisely where the wall band was
  // being demoted to `level: "base"`, so it is the one function that had to be
  // the real one.
  'autoDefaultStorageDrawerCount', 'autoApplyKind', 'autoModuleMap', 'autoScratchifyRecipe'];

// Read the real table out of app.js rather than restating it, so a front added
// there cannot drift away from what this test believes is droppable.
const DROPPABLE_FRONTS = (() => {
  const m = SOURCE.match(/var DM_DROPPABLE_FRONTS = \{([\s\S]*?)\};/);
  assert.ok(m, 'app.js no longer declares DM_DROPPABLE_FRONTS');
  const table = {};
  m[1].split(',').forEach((pair) => {
    const kv = pair.split(':');
    if (kv.length === 2) table[kv[0].trim()] = Number(kv[1].trim());
  });
  assert.ok(Object.keys(table).length >= 4, 'droppable front table looks empty');
  return table;
})();

// Object literals the extracted functions close over. Injected verbatim from
// app.js for the same reason DM_DROPPABLE_FRONTS is read rather than restated:
// a front added there must not drift away from what this test believes.
function extractObject(name) {
  const m = SOURCE.match(new RegExp('var ' + name + ' = \\{[\\s\\S]*?\\n  \\};'));
  assert.ok(m, 'app.js no longer declares ' + name);
  return m[0];
}

const sandbox = {};
// The extracted functions reach for a handful of module-scope names that live
// outside them in app.js. They are declared here rather than extracted so the
// browser-only ones (document, the unit formatters) stay inert under Node.
const PREAMBLE =
  'var DM_MM = 1/25.4, DM_FIT_EPSILON = 0.5, DM_MIN_FILLER = 10;\n' +
  // cm is the display unit here, so a mm value and a display value are never
  // accidentally the same number.
  'var DM_MAX_RUN_MM = 12000, DM_MIN_WALL_SPAN_MM = 200, MM_PER_UNIT = 10, UNIT_DEC = 1, UNIT = "cm", NUMBER_LOCALE = undefined;\n' +
  'var WASTE_SORTING_HOST_W_MM = 600;\n' +
  'var BAR_FRIDGE_HOST_W_MM = 600, BAR_FRIDGE_MIN_H_MM = 820, BAR_FRIDGE_OPENING_D_MM = 580;\n' +
  'var CUSTOM_APPL_ROW_MIN_MM = 180;\n' +
  'var INTEGRATED_FRIDGE_540_MODEL_ID = "integrated_fridge_freezer_540";\n' +
  'var FREESTANDING_FRIDGE_AIR_GAP_MM = 50;\n' +
  'var FREESTANDING_FRIDGE_836_W_MM = 836 + 2 * FREESTANDING_FRIDGE_AIR_GAP_MM;\n' +
  'var FREESTANDING_FRIDGE_TOP_FREEZER_700_W_MM = 700 + 2 * FREESTANDING_FRIDGE_AIR_GAP_MM;\n' +
  'var COMBI_MICROWAVE_595_MODEL_ID = "built_in_combi_microwave_595";\n' +
  'var LEGACY_COMBI_MICROWAVE_595_MODEL_ID = "generic_combi_microwave_595";\n' +
  'var QUARTZ_DOUBLE_SINK_MODEL = "quartz_double_760";\n' +
  'var LEGACY_QUARTZ_DOUBLE_SINK_MODEL = "quartz_double_926";\n' +
  'var WALL_BLIND_CORNER_PROFILE = "wall_blind_corner_875_v2";\n' +
  'var WALL_BLIND_CORNER_DOOR_WIDTHS = [300, 400];\n' +
  'var BASE_BLIND_DRAWER_DOOR_PROFILES = ["base_blind_drawer_door_shelf_1275_v1", "base_blind_drawer_door_pullout_1275_v1"];\n' +
  'var BASE_BLIND_DRAWER_DOOR_DEFAULTS = { width: 1275, installedHeight: 880, railDepth: 675 };\n' +
  'var KCSFreeform = { placementFromCard: function (scene, card, id) {\n' +
  '  var opts = card && card.opts && typeof card.opts === "object" ? card.opts : {};\n' +
  '  var dims = scene && scene.build_settings && scene.build_settings.resolved_dimensions || {};\n' +
  '  return { id: id, width_mm: Number(card && card.wmm) || 600,\n' +
  '    height_mm: Number(dims.base_height_mm) || 880,\n' +
  '    depth_mm: Number(dims.cabinet_depth_mm) || 619,\n' +
  '    blind_profile: opts.blind_profile || card.blind_profile };\n' +
  '} };\n' +
  'var DM_WALL_MOUNTED_HOOD_FRONT = "wall_mounted_hood_598";\n' +
  'var DM_FREESTANDING_WASHING_MACHINE_FRONT = "freestanding_washing_machine_600";\n' +
  'var DM_HOOD_RESTORE_KEY = "__kcs_hood_restore";\n' +
  'var DM_SINK_STOVE_RESTORE_KEY = "__kcs_sink_stove_restore";\n' +
  'var DM_SIDE_PANEL_MODES = ["none", "end", "cover"];\n' +
  'function ffActive() { return false; }\n' +
  'var _autoState = { targetSpans: {} };\n' +
  'var _autoLineControlRunIds = {};\n' +
  'var _dmConfiguratorMenuRestores = {};\n' +
  'var document = { getElementById: function (id) { return { id: id }; } };\n' +
  // Several extracted helpers share the browser's legacy boolean normalizer.
  // Keep the focused maths harness self-contained instead of making it depend
  // on unrelated DOM/bootstrap code from app.js.
  'function legacyBooleanValue(value, fallback) {\n' +
  '  if (value === true || value === false) return value;\n' +
  '  if (value === 1 || value === "1" || value === "true" || value === "yes") return true;\n' +
  '  if (value === 0 || value === "0" || value === "false" || value === "no") return false;\n' +
  '  if (typeof value === "string") { var candidate = value.trim().toLowerCase();\n' +
  '    if (["true", "1", "yes"].indexOf(candidate) >= 0) return true;\n' +
  '    if (["false", "0", "no"].indexOf(candidate) >= 0) return false; }\n' +
  '  return fallback;\n' +
  '}\n' +
  'function dmEntryLocked(entry) { return !!entry && legacyBooleanValue(entry.locked, false); }\n' +
  'function dmEntryHidden(entry) { return !!entry && legacyBooleanValue(entry.hidden, false); }\n' +
  'function legacyRowLocked(row) { return !!row && legacyBooleanValue(row.locked, false); }\n' +
  extract('editorLength') + '\n' +
  'function fmtNum(v) { return String(v); }\n' +
  'function dmUnitLabel(mm) { return String(Number(mm)) + " mm"; }\n' +
  // Physical-envelope validation is covered by the full app-load harness. The
  // extracted arithmetic functions use this inert dependency so their focused
  // fit tests do not need to recreate the browser scene engine.
  'function dmAutoRecipeValidationError() { return ""; }\n' +
  // A refusal is a real outcome, not a no-op: the tests below check that the
  // module was left alone AND that the person was told why.
  'var DM_TOASTS = [];\n' +
  'function showToast(msg) { DM_TOASTS.push(msg); }\n';

new Function('exports',
  PREAMBLE +
  'var DM_DROPPABLE_FRONTS = ' + JSON.stringify(DROPPABLE_FRONTS) + ';\n' +
  extractObject('DM_ACCESSORY_MODULES') + '\n' +
  extractObject('DM_UNLISTED_ACCESSORY_FRONTS') + '\n' +
  extractObject('DM_FIXED_PRODUCT_FRONTS') + '\n' +
  extractObject('DM_STOVE_PRODUCTS') + '\n' +
  'var DM_DEFAULT_OVEN_MODEL = "generic_oven_600";\n' +
  extractObject('DM_OVEN_PRODUCTS') + '\n' +
  NAMES.map(extract).join('\n') + '\n' +
  NAMES.map(n => 'exports.' + n + ' = ' + n + ';').join('\n') + '\n' +
  'exports.dmToasts = DM_TOASTS; exports.autoState = _autoState;'
)(sandbox);

const {
  autoStructuralCorner, dmTakeoffStart, dmRunCapacity, dmProjectOntoRun, dmSpans, dmSlotIndex,
  dmNearestRun, dmBalanceRun, dmMoveModule, dmInsertModule, dmMovable,
  dmInvert4, dmApply4, dmHitBox, dmRemoveModules, dmReplaceModule, dmMoveSelection,
  dmEditable, dmCardIsWall, dmCardIsAccessory, dmCardIsExplicitBaseBlindProduct,
  dmFreeformPlacementFromCard,
  dmCardIsStructuralBlind, dmCardIsListed, dmCardIsDroppable,
  dmAccessoryModule, dmModuleFromCard,
  dmIsRefrigeratorEntry, dmIsRefrigeratorCard, dmCanReplaceRefrigerator, dmCanReplaceTallCabinet, dmCanReplaceEntry,
  dmOvenModelId, dmOvenModelReference, dmCanSelectOven,
  dmCanAddStove,
  dmCanReplaceWithWallMountedHood, dmApplyWallMountedHood,
  dmCanReplaceWithFreestandingWashingMachine,
  dmApplyFreestandingWashingMachine,
  dmWallIds, dmWallLayout, dmBalanceWallBand, dmSyncWallAlignment, dmBandOf,
  dmRunLengthInput, dmResizeRun, dmExtendRun, dmExtendStepMm, autoApplyKind,
  autoScratchifyRecipe, dmMarkWallManual, dmWallRunIds, dmEditScope, dmWallHeightMm
} = sandbox;

const POINTER = extract('dmBeginPointer');
const FREEFORM_POINTER = extract('ffBeginPointer');

let passed = 0;
function test(name, fn) {
  try { fn(); passed++; }
  catch (err) { console.error('FAIL: ' + name + '\n  ' + err.message); process.exitCode = 1; }
}

// ---- fixtures -------------------------------------------------------------
// Leg A: origin (0,0) along +X, room at -Y, 619 deep, 3000 long, no takeoffs.
// Leg B: the perpendicular leg of an L, corner takeoff 881 at its start.
function recipe() {
  return {
    build_settings: { resolved_dimensions: { base_height_mm: 880, cabinet_depth_mm: 619, tall_height_mm: 2000 } },
    runs: [
      { id: 'A', origin_mm: [0, 0], direction: [1, 0], room_facing_normal: [0, -1],
        clear_length_mm: 3000,
        levels: { base: { cabinet_depth_mm: 619, module_ids_start_to_end: ['A1', 'A2', 'A3'] } } },
      { id: 'B', origin_mm: [2381, 619], direction: [0, -1], room_facing_normal: [-1, 0],
        clear_length_mm: 2400,
        levels: { base: { cabinet_depth_mm: 619, module_ids_start_to_end: ['B1', 'B2'] } } }
    ],
    joins: [{ id: 'C1', type: 'inside_corner', run_ids: ['A', 'B'],
              run_ends: { A: 'end', B: 'start' },
              levels: { base: { takeoff_mm: { A: 0, B: 881 } } } }],
    modules: [
      { id: 'A1', run_id: 'A', level: 'base', kind: 'sink', width_mm: 600 },
      { id: 'A2', run_id: 'A', level: 'base', kind: 'storage', width_mm: 600 },
      { id: 'A3', run_id: 'A', level: 'base', kind: 'filler', width_mm: 1800 },
      { id: 'B1', run_id: 'B', level: 'base', kind: 'oven', width_mm: 600 },
      { id: 'B2', run_id: 'B', level: 'base', kind: 'filler', width_mm: 919 }
    ]
  };
}
const runA = r => r.runs[0];
const runB = r => r.runs[1];
const widthOf = (r, id) => r.modules.filter(m => m.id === id)[0].width_mm;
const idsOf = (r, id) => r.runs.filter(x => x.id === id)[0].levels.base.module_ids_start_to_end;

// ---- capacity and projection ---------------------------------------------

test('a run with no takeoff must hold its whole clear length', () => {
  const r = recipe();
  assert.strictEqual(dmTakeoffStart(r, runA(r)), 0);
  assert.strictEqual(dmRunCapacity(r, runA(r)), 3000);
});

test('a corner takeoff comes out of the run capacity', () => {
  const r = recipe();
  assert.strictEqual(dmTakeoffStart(r, runB(r)), 881);
  assert.strictEqual(dmRunCapacity(r, runB(r)), 2400 - 881);
});

test('the fixture legs already consume their capacity exactly', () => {
  const r = recipe();
  ['A', 'B'].forEach(id => {
    const total = idsOf(r, id).reduce((s, m) => s + widthOf(r, m), 0);
    const run = r.runs.filter(x => x.id === id)[0];
    assert.strictEqual(total, dmRunCapacity(r, run), 'run ' + id);
  });
});

test('a world point projects onto the run along and across it', () => {
  const r = recipe();
  const p = dmProjectOntoRun(runA(r), [1200, -300]);
  assert.strictEqual(p.along, 1200);
  // Room is at -Y, so a point in the room is NEGATIVE across (outside the band).
  assert.strictEqual(p.across, -300);
  assert.strictEqual(dmProjectOntoRun(runA(r), [1200, 300]).across, 300);
});

// ---- slot selection -------------------------------------------------------

test('a slot is chosen by crossing a neighbours midpoint', () => {
  const r = recipe();
  const spans = dmSpans(r, runA(r), sandbox.dmModuleMap(r), null);
  assert.deepStrictEqual(spans.map(s => s.start), [0, 600, 1200]);
  assert.strictEqual(dmSlotIndex(spans, 10), 0, 'before the first midpoint -> slot 0');
  assert.strictEqual(dmSlotIndex(spans, 299), 0);
  assert.strictEqual(dmSlotIndex(spans, 301), 1, 'past A1 midpoint -> after A1');
  assert.strictEqual(dmSlotIndex(spans, 2999), 3, 'past every midpoint -> last slot');
});

test('the dragged cabinet is left out of its own slot arithmetic', () => {
  const r = recipe();
  const spans = dmSpans(r, runA(r), sandbox.dmModuleMap(r), 'A1');
  assert.deepStrictEqual(spans.map(s => s.id), ['A2', 'A3']);
  assert.strictEqual(spans[0].start, 0, 'the gap it left must close up');
});

test('the nearest run is the one whose band the point is in', () => {
  const r = recipe();
  assert.strictEqual(dmNearestRun(r, [1200, 300]).run.id, 'A');
  assert.strictEqual(dmNearestRun(r, [2600, -900]).run.id, 'B');
});

// ---- the filler / leftover rule ------------------------------------------

test('a surplus is absorbed by widening an existing filler', () => {
  const r = recipe();
  idsOf(r, 'A').splice(1, 1);                       // remove A2 (600 wide)
  r.modules = r.modules.filter(m => m.id !== 'A2');
  assert.deepStrictEqual(dmBalanceRun(r, 'A'), { ok: true, shortfall: 0 });
  assert.strictEqual(widthOf(r, 'A3'), 2400, 'the filler must grow by the freed 600');
});

test('a run with no filler gets one created for the surplus', () => {
  const r = recipe();
  r.modules.filter(m => m.id === 'A3')[0].kind = 'storage';
  idsOf(r, 'A').splice(0, 1);                       // remove the 600 sink
  r.modules = r.modules.filter(m => m.id !== 'A1');
  assert.strictEqual(dmBalanceRun(r, 'A').ok, true);
  const ids = idsOf(r, 'A');
  const added = r.modules.filter(m => m.id === ids[ids.length - 1])[0];
  assert.strictEqual(added.kind, 'filler');
  assert.strictEqual(added.width_mm, 600);
});

test('a tiny surplus never changes the managed blind-corner width', () => {
  const r = recipe();
  r.modules = r.modules.filter(m => !['A1', 'A2', 'A3'].includes(m.id));
  r.modules.push(
    { id: 'A1', run_id: 'A', level: 'base', kind: 'storage', width_mm: 1725 },
    { id: 'A2', run_id: 'A', level: 'base', kind: 'blind_corner', front: 'blind', width_mm: 1270 }
  );
  runA(r).levels.base.module_ids_start_to_end = ['A1', 'A2'];

  assert.deepStrictEqual(dmBalanceRun(r, 'A'), { ok: true, shortfall: 0 });
  assert.strictEqual(widthOf(r, 'A2'), 1270, 'the catalog corner must remain canonical');
  assert.strictEqual(widthOf(r, 'A1'), 1730, 'the ordinary neighbour absorbs the 5 mm residual');
});

test('a shortfall eats filler space instead of failing', () => {
  const r = recipe();
  const fit = dmInsertModule(r, { id: 'X1', kind: 'storage', level: 'base', width_mm: 800 }, 'A', 1);
  assert.strictEqual(fit.ok, true, fit.message);
  assert.strictEqual(widthOf(r, 'A3'), 1000, 'the 1800 filler must give up 800');
  const total = idsOf(r, 'A').reduce((s, m) => s + widthOf(r, m), 0);
  assert.strictEqual(total, 3000, 'the run must still consume its length exactly');
});

test('a filler eaten to nothing is removed entirely', () => {
  const r = recipe();
  const fit = dmInsertModule(r, { id: 'X1', kind: 'storage', level: 'base', width_mm: 1800 }, 'A', 1);
  assert.strictEqual(fit.ok, true, fit.message);
  assert.ok(!idsOf(r, 'A').includes('A3'), 'the exhausted filler must not linger');
  assert.ok(!r.modules.some(m => m.id === 'A3'));
});

test('a cabinet with no room is refused, and the recipe is left untouched', () => {
  const r = recipe();
  const before = JSON.stringify(r);
  const fit = dmInsertModule(r, { id: 'X1', kind: 'storage', level: 'base', width_mm: 2400 }, 'A', 1);
  assert.strictEqual(fit.ok, false);
  assert.ok(/600 mm short/.test(fit.message), 'must say how short it is: ' + fit.message);
  assert.strictEqual(JSON.stringify(r), before, 'a refused drop must not mutate the recipe');
});

// ---- moving ---------------------------------------------------------------

test('reordering within a run keeps the run exactly full', () => {
  const r = recipe();
  const fit = dmMoveModule(r, 'A2', 'A', 0);
  assert.strictEqual(fit.ok, true, fit.message);
  assert.deepStrictEqual(idsOf(r, 'A'), ['A2', 'A1', 'A3']);
  const total = idsOf(r, 'A').reduce((s, m) => s + widthOf(r, m), 0);
  assert.strictEqual(total, 3000);
});

// dmSpans() leaves the moving cabinet out, so the slot it reports is already an
// index into the post-removal list. dmMoveModule used to decrement it again,
// which cancelled the move: dragging past exactly one neighbour put the cabinet
// back where it started and the drag looked broken.
test('dragging past one neighbour actually reorders, end to end', () => {
  const r = recipe();
  const spans = dmSpans(r, runA(r), sandbox.dmModuleMap(r), 'A1');   // dragging A1
  const slot = dmSlotIndex(spans, 1000);                             // dropped past A2
  assert.strictEqual(slot, 1, 'A1 should land between A2 and A3');
  const fit = dmMoveModule(r, 'A1', 'A', slot);
  assert.strictEqual(fit.ok, true, fit.message);
  assert.deepStrictEqual(idsOf(r, 'A'), ['A2', 'A1', 'A3'],
    'the cabinet must move, not snap back to where it started');
});

test('dragging to the far end of a run lands it last', () => {
  const r = recipe();
  const spans = dmSpans(r, runA(r), sandbox.dmModuleMap(r), 'A1');
  const fit = dmMoveModule(r, 'A1', 'A', dmSlotIndex(spans, 2900));
  assert.strictEqual(fit.ok, true, fit.message);
  assert.deepStrictEqual(idsOf(r, 'A'), ['A2', 'A3', 'A1']);
});

// Exhausted fillers were being purged from recipe.modules globally while only
// the balanced run's id list was cleaned, so an equally-empty filler on another
// run became a dangling reference that LayoutRecipe refuses.
test('balancing one run never strands another runs modules', () => {
  const r = recipe();
  r.modules.push({ id: 'B9', run_id: 'B', level: 'base', kind: 'filler', width_mm: 0 });
  idsOf(r, 'B').push('B9');
  const fit = dmInsertModule(r, { id: 'X1', kind: 'storage', level: 'base', width_mm: 800 }, 'A', 1);
  assert.strictEqual(fit.ok, true, fit.message);
  const present = {};
  r.modules.forEach(m => { present[m.id] = true; });
  ['A', 'B'].forEach(id => idsOf(r, id).forEach(mid => {
    assert.ok(present[mid], 'run ' + id + ' lists ' + mid + ' but it was deleted');
  }));
});

test('hopping a cabinet to the other leg rebalances both runs', () => {
  const r = recipe();
  const fit = dmMoveModule(r, 'A1', 'B', 0);
  assert.strictEqual(fit.ok, true, fit.message);
  assert.ok(idsOf(r, 'B').includes('A1'));
  assert.ok(!idsOf(r, 'A').includes('A1'));
  assert.strictEqual(r.modules.filter(m => m.id === 'A1')[0].run_id, 'B');
  ['A', 'B'].forEach(id => {
    const run = r.runs.filter(x => x.id === id)[0];
    const total = idsOf(r, id).reduce((s, m) => s + widthOf(r, m), 0);
    assert.strictEqual(total, dmRunCapacity(r, run), 'run ' + id + ' must stay exactly full');
  });
});

test('a move with nowhere to land is refused and rolled back', () => {
  const r = recipe();
  r.modules.filter(m => m.id === 'B2')[0].width_mm = 919;
  // Make B tight, then try to push a 600 cabinet in with only 100 of filler.
  r.modules.filter(m => m.id === 'B2')[0].kind = 'storage';
  r.modules.push({ id: 'B3', run_id: 'B', level: 'base', kind: 'filler', width_mm: 0 });
  idsOf(r, 'B').push('B3');
  const before = JSON.stringify(r);
  const fit = dmMoveModule(r, 'A1', 'B', 0);
  assert.strictEqual(fit.ok, false);
  assert.ok(/short/.test(fit.message), fit.message);
  assert.strictEqual(JSON.stringify(r), before, 'a refused move must roll back both runs');
});

test('the corner unit is structural and refuses to be dragged', () => {
  assert.strictEqual(dmMovable({ kind: 'corner', level: 'base' }), false);
  assert.strictEqual(dmMovable({ kind: 'corner', level: 'wall' }), false);
  assert.strictEqual(dmMovable({ kind: 'blind_corner', level: 'base' }), false);
  assert.strictEqual(dmEditable({ kind: 'blind_corner', level: 'base' }), false);
  // A wall unit moves too now — within its own band, not the base lineup.
  assert.strictEqual(dmMovable({ kind: 'storage', level: 'wall' }), true);
  assert.strictEqual(dmMovable({ kind: 'storage', level: 'base' }), true);
  const r = recipe();
  r.modules.filter(m => m.id === 'A2')[0].kind = 'corner';
  const fit = dmMoveModule(r, 'A2', 'A', 0);
  assert.strictEqual(fit.ok, false);
  assert.ok(/corner/.test(fit.message), fit.message);
});

// ---- removal leaves the space empty ---------------------------------------
//
// The lineup is measured against a fixed wall, so a removed cabinet's space is
// real and must STAY where it was. Closing the run up would silently slide every
// cabinet after it — the opposite of what the user asked for.

test('removing a cabinet from the middle leaves the gap in place', () => {
  const r = recipe();
  const order = idsOf(r, 'A').slice();
  const removed = dmRemoveModules(r, ['A2']);
  assert.strictEqual(removed, 1);
  assert.deepStrictEqual(idsOf(r, 'A'), order, 'the lineup order must not change');
  const gap = r.modules.filter(m => m.id === 'A2')[0];
  assert.strictEqual(gap.kind, 'filler', 'it becomes an open gap, not a deletion');
  assert.strictEqual(gap.width_mm, 600, 'the gap keeps the width it freed');
  const total = idsOf(r, 'A').reduce((s, m) => s + widthOf(r, m), 0);
  assert.strictEqual(total, 3000, 'the run stays exactly full');
});

test('removing several at once turns each into its own gap', () => {
  const r = recipe();
  assert.strictEqual(dmRemoveModules(r, ['A1', 'A2']), 2);
  ['A1', 'A2'].forEach(id => {
    assert.strictEqual(r.modules.filter(m => m.id === id)[0].kind, 'filler', id);
  });
  assert.deepStrictEqual(idsOf(r, 'A'), ['A1', 'A2', 'A3']);
});

// A removed cabinet must leave NOTHING there. Marking it `filler` alone was not
// enough: Builder builds a real filler PANEL for that front, so a board appeared
// where the user had just asked for empty space.
test('a removed cabinet becomes reserved space, not a filler board', () => {
  const r = recipe();
  dmRemoveModules(r, ['A2']);
  const gap = r.modules.filter(m => m.id === 'A2')[0];
  assert.strictEqual(gap.kind, 'filler');
  assert.strictEqual(gap.front, 'open', 'front must be `open` so nothing is built');
});

// ---- wall cabinets --------------------------------------------------------
//
// Wall units hang from declared spans rather than a cursor, so they cannot be
// dragged along a run — but they can still be removed and replaced.

test('wall cabinets are movable, editable and removable', () => {
  const wall = { kind: 'storage', level: 'wall' };
  assert.strictEqual(dmMovable(wall), true, 'a wall unit drags within its own band');
  assert.strictEqual(dmEditable(wall), true, 'and it must still be removable');
  assert.strictEqual(dmBandOf(wall), 'wall');
  assert.strictEqual(dmBandOf({ kind: 'storage', level: 'base' }), 'base');
  assert.strictEqual(dmBandOf({ kind: 'storage', level: 'tall' }), 'base',
    'a tall unit stands on the floor, so it belongs to the base lineup');
  assert.strictEqual(dmEditable({ kind: 'corner', level: 'base' }), false);
});

test('removing a wall cabinet leaves a wall-level gap', () => {
  const r = recipe();
  r.modules.push({ id: 'AW1', run_id: 'A', level: 'wall', kind: 'storage', width_mm: 600 });
  assert.strictEqual(dmRemoveModules(r, ['AW1']), 1);
  const gap = r.modules.filter(m => m.id === 'AW1')[0];
  assert.strictEqual(gap.front, 'open');
  assert.strictEqual(gap.level, 'wall', 'it must stay in the wall band it came from');
  assert.strictEqual(gap.width_mm, 600, 'the span still has to be consumed exactly');
});

// ---- the kind switch above the worktop ------------------------------------
//
// autoApplyKind is where the whole "wall cabinets cannot be removed" complaint
// came from: every branch stamped a floor level, so a wall unit came out at
// `level: "base"` while the run still listed it in its wall band. Ruby then
// refused the recipe — "Module W4 is not a wall module and cannot mirror a base
// module", and after the mirror pointer was cleared, "Module W2 has level base,
// which belongs to the base band, but it is listed in the wall band".

test('changing a wall cabinet kind never moves it out of the wall band', () => {
  const gap = { id: 'AW1', level: 'wall', kind: 'storage', front: 'door',
                width_mm: 600, mirrors_base_module_id: 'A2' };
  autoApplyKind(gap, 'filler');
  assert.strictEqual(gap.level, 'wall', 'a base level here is a hard Ruby refusal');
  assert.strictEqual(gap.kind, 'filler');
  assert.strictEqual(gap.front, 'open', 'a `filler` front hangs a bare panel in mid-air');
  assert.strictEqual(gap.drawers, 0);
  assert.strictEqual(gap.shelves, 0);
  assert.strictEqual(gap.width_mm, 600, 'the span must still be consumed exactly');
  assert.ok(!('mirrors_base_module_id' in gap),
    'the pointer named the cabinet that used to be here');

  const unit = { id: 'AW2', level: 'wall', kind: 'filler', front: 'open',
                 mirrors_base_module_id: 'A3' };
  autoApplyKind(unit, 'storage');
  assert.strictEqual(unit.level, 'wall');
  assert.strictEqual(unit.kind, 'storage');
  assert.strictEqual(unit.front, 'door');
  assert.strictEqual(unit.drawers, 0, 'wall units carry no drawers');
  assert.strictEqual(unit.shelves, 3, 'matches what LayoutUpperPlanner stamps on a planned one');
});

test('a wall front that belongs above the counter survives a kind change', () => {
  ['glass_door', 'open_shelf'].forEach((front) => {
    const unit = { level: 'wall', kind: 'filler', front: front };
    autoApplyKind(unit, 'storage');
    assert.strictEqual(unit.front, front, 'the Kind menu is not how a user gives up glass');
  });
});

test('a fridge, oven or sink cannot be hung above the worktop', () => {
  ['refrigeration', 'oven', 'sink'].forEach((kind) => {
    const unit = { id: 'AW1', level: 'wall', kind: 'storage', front: 'door', width_mm: 600 };
    const before = JSON.stringify(unit);
    const toasts = sandbox.dmToasts.length;
    autoApplyKind(unit, kind);
    assert.strictEqual(JSON.stringify(unit), before, kind + ' must change nothing at all');
    assert.strictEqual(sandbox.dmToasts.length, toasts + 1, 'and the person must be told why');
  });
});

test('base conversions work while exact Tall reservations stay protected', () => {
  const fridge = { level: 'base', kind: 'storage', front: 'door' };
  autoApplyKind(fridge, 'refrigeration');
  assert.strictEqual(fridge.level, 'tall');
  assert.deepStrictEqual(fridge.occupies_levels, ['base', 'wall']);
  assert.strictEqual(fridge.front, 'fridge_freezer');

  const removed = { level: 'tall', kind: 'refrigeration', front: 'fridge_freezer',
                    occupies_levels: ['base', 'wall'] };
  const removedBefore = JSON.stringify(removed);
  const toastCount = sandbox.dmToasts.length;
  autoApplyKind(removed, 'filler');
  assert.strictEqual(JSON.stringify(removed), removedBefore,
    'an exact Tall reservation must not be demoted into a stale wall band');
  assert.strictEqual(sandbox.dmToasts.length, toastCount + 1,
    'the blocked Tall edit must explain why it was refused');
});

test('a freestanding cooker cannot receive a second cooktop', () => {
  const cooker = {
    level: 'base', kind: 'oven', front: 'freestanding_cooker_600',
    width_mm: 600, depth_mm: 600
  };
  assert.strictEqual(dmCanAddStove(cooker, 'generic_gas_hob_600'), false);
});

test('switching away from a custom front clears its stale row contract', () => {
  const cabinet = {
    level: 'base', kind: 'storage', front: 'custom',
    rows: [{ type: 'door', height: 880 }]
  };
  autoApplyKind(cabinet, 'storage');
  assert.strictEqual(cabinet.rows, undefined);
});

// ---- wall band ownership --------------------------------------------------
//
// Ruby reads provenance.wall_manual_run_ids and leaves exactly those runs'
// wall bands alone. The key and its location are the contract: a flag on
// run.levels.wall would be dropped by normalize_level on the first round trip.

test('a wall edit stamps the run id into provenance', () => {
  const r = wallRecipe();
  dmMarkWallManual(r, 'A');
  dmMarkWallManual(r, 'A');
  assert.deepStrictEqual(r.provenance.wall_manual_run_ids, ['A'],
    'the marker is a set, not a log');
  assert.ok(!('wall_manual_run_ids' in runA(r).levels.wall),
    'normalize_level would silently drop a flag parked on the wall level');
});

test('marking preserves provenance a previous plan already wrote', () => {
  const r = wallRecipe();
  r.provenance = { alignment_policy: 'mirror_base_seams', manual_edit: true };
  dmMarkWallManual(r, 'A');
  assert.strictEqual(r.provenance.alignment_policy, 'mirror_base_seams');
  assert.strictEqual(r.provenance.manual_edit, true);
  assert.deepStrictEqual(r.provenance.wall_manual_run_ids, ['A']);
});

test('only a wall-only edit claims ownership and skips the reflow', () => {
  const r = wallRecipe();
  assert.deepStrictEqual(dmWallRunIds(r, ['AW1', 'A1']), ['A'],
    'a base cabinet owns nothing in the wall band');
  assert.strictEqual(dmEditScope(r, ['AW1', 'AW2']), 'wall');
  assert.strictEqual(dmEditScope(r, ['AW1', 'A1']), null,
    'a mixed edit moves base seams, and the wall spans are measured against those');
  assert.strictEqual(dmEditScope(r, []), null);
});

test('wall cards drop into the wall band, base cards into the base band', () => {
  const wallCard = { category: 'Wall', front: 'door', wmm: 600 };
  const baseCard = { category: 'Base', front: 'door', wmm: 600 };
  assert.strictEqual(dmCardIsWall(wallCard), true);
  assert.strictEqual(dmCardIsListed(wallCard), true, 'it must appear in the rail to be pickable');
  assert.strictEqual(dmCardIsDroppable(wallCard), true, 'and it must be droppable now');
  assert.strictEqual(sandbox.dmCardIsListed(baseCard), true);
  assert.strictEqual(dmCardIsDroppable(baseCard), true);
  assert.strictEqual(dmCardIsWall(baseCard), false);
  // The original Base blind family remains visible, but the join planner owns
  // its insertion and handing; it must never become ordinary run storage.
  const blindBase = {
    key: 'base_blind_1270', category: 'Base', front: 'blind',
    wmm: 1270, hmm: 880, dmm: 619
  };
  assert.strictEqual(dmCardIsStructuralBlind(blindBase), true);
  assert.strictEqual(dmCardIsListed(blindBase), true);
  assert.strictEqual(dmCardIsDroppable(blindBase), false);
  const genericBlind = dmModuleFromCard(recipe(), blindBase);
  assert.strictEqual(genericBlind.kind, 'blind_corner');
  assert.strictEqual(autoStructuralCorner(genericBlind), true);
  // Standalone Corner cards are also structural. Accessories appear in the
  // same rail, but use native placement rather than cabinet-only drop logic.
  assert.strictEqual(dmCardIsDroppable({ category: 'Corner', front: 'door' }), false);
  const accessory = { category: 'Accessories', front: 'countertop', wmm: 600 };
  assert.strictEqual(dmCardIsAccessory(accessory), true);
  assert.strictEqual(dmCardIsListed(accessory), true, 'accessories must appear in the rail');
  assert.strictEqual(dmCardIsDroppable(accessory), false,
    'accessories must not be treated as cabinet modules');

  const exteriorHood = {
    category: 'Accessories', build_category: 'Wall',
    front: 'wall_mounted_hood_598', wmm: 600, hmm: 630, dmm: 471
  };
  assert.strictEqual(dmCardIsAccessory(exteriorHood), true);
  assert.strictEqual(dmCardIsListed(exteriorHood), true,
    'the exterior hood belongs in the visible Accessories rail');
  assert.strictEqual(dmCardIsWall(exteriorHood), true,
    'its accessory role must still target the wall band');
  assert.deepStrictEqual(dmAccessoryModule(exteriorHood),
    { kind: 'hood', level: 'wall' });
});

test('profiled drawer-over-door Base blinds are exact droppable products', () => {
  const profiles = [
    ['base_blind_drawer_door_shelf_1275_v1', 1, false],
    ['base_blind_drawer_door_pullout_1275_v1', 0, true]
  ];
  profiles.forEach(([profile, shelves, nested]) => {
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
    const card = {
      key: shelves ? 'base_blind_1275_drawer_door_shelf' :
        'base_blind_1275_drawer_door_pullout',
      category: 'Base', front: 'blind',
      wmm: 1275, hmm: 880, dmm: 675,
      drawers: 1, shelves: shelves
    };
    if (nested) card.opts = productData;
    else Object.assign(card, productData);

    assert.strictEqual(dmCardIsExplicitBaseBlindProduct(card), true);
    assert.strictEqual(dmCardIsStructuralBlind(card), false,
      profile + ' was mistaken for the planner-owned generic blind');
    assert.strictEqual(dmCardIsListed(card), true);
    assert.strictEqual(dmCardIsDroppable(card), true);

    const r = recipe();
    r.build_settings.resolved_dimensions.base_height_mm = 910;
    r.build_settings.resolved_dimensions.cabinet_depth_mm = 710;
    const entry = dmModuleFromCard(r, card);
    assert.strictEqual(autoStructuralCorner(entry), false,
      profile + ' was locked as a join-owned corner after placement');
    assert.strictEqual(dmMovable(entry), true);
    assert.strictEqual(dmEditable(entry), true);
    assert.deepStrictEqual(
      [entry.kind, entry.level, entry.front, entry.width_mm,
       entry.height_mm, entry.depth_mm, entry.drawers, entry.shelves],
      ['blind_corner', 'base', 'blind', 1275, 880, 675, 1, shelves]
    );
    assert.deepStrictEqual(
      [entry.blind_profile, entry.product_model, entry.blind_door_width_mm,
       entry.system_depth_mm, entry.body_depth_mm, entry.rail_depth_mm,
       entry.clearance_width_mm, entry.shelf_width_mm, entry.shelf_depth_mm],
      [profile, productData.product_model, 600, 600, 665, 675, 75, 1229, 575]
    );
  });
});

test('the Free Design card boundary preserves neutral blind profiles under hostile band defaults', () => {
  const scene = {
    build_settings: { resolved_dimensions: {
      base_height_mm: 910, cabinet_depth_mm: 710
    } }
  };
  [
    ['base_blind_drawer_door_shelf_1275_v1', false],
    ['base_blind_drawer_door_pullout_1275_v1', true]
  ].forEach(([profile, nested]) => {
    const card = {
      category: 'Base', front: 'blind', wmm: 1275, hmm: 880, dmm: 675
    };
    if (nested) card.opts = { blind_profile: profile };
    else card.blind_profile = profile;
    assert.strictEqual(Object.prototype.hasOwnProperty.call(
      card.opts || card, 'product_model'), false);
    const entry = dmFreeformPlacementFromCard(scene, card, 'F-neutral');
    assert.deepStrictEqual([
      entry.width_mm, entry.height_mm, entry.depth_mm, entry.blind_profile
    ], [1275, 880, 675, profile]);
    assert.strictEqual(Object.prototype.hasOwnProperty.call(entry, 'product_model'), false);
  });

  const generic = dmFreeformPlacementFromCard(scene, {
    category: 'Base', front: 'blind', wmm: 1270, hmm: 880, dmm: 619
  }, 'F-generic');
  assert.deepStrictEqual([generic.width_mm, generic.height_mm, generic.depth_mm],
    [1270, 910, 710], 'the generic planner-owned blind inherited product dimensions');

  assert.ok(extract('dmApplyCatalogReplacement').includes(
    'dmFreeformPlacementFromCard(next, replacementCard, id)'),
  'Free Design catalog replacement bypasses the fixed-profile boundary');
});

test('built-in custom and display row presets are visible and droppable', () => {
  const customRows = [
    { type: 'drawer', height: 200 },
    { type: 'door', height: 600 }
  ];
  const displayRows = [
    { type: 'door', height: 800, style: 'glass', shelves: 2 },
    { type: 'door', height: 1200, style: 'shaker', shelves: 3 }
  ];
  const customCard = {
    key: 'base_600_drawer_door', category: 'Base', front: 'custom',
    wmm: 600, hmm: 880, dmm: 619, rows: customRows
  };
  const displayCard = {
    key: 'tall_600_display_2080', category: 'Tall', front: 'display',
    wmm: 600, hmm: 2080, dmm: 619, rows: displayRows
  };
  const visible = [customCard, displayCard].filter(dmCardIsListed);
  assert.deepStrictEqual(visible.map(card => card.key),
    ['base_600_drawer_door', 'tall_600_display_2080']);
  assert.strictEqual(dmCardIsDroppable(customCard), true);
  assert.strictEqual(dmCardIsDroppable(displayCard), true);

  const custom = dmModuleFromCard(recipe(), customCard);
  assert.strictEqual(custom.height_mm, 880);
  assert.deepStrictEqual(custom.rows, customRows);
  const display = dmModuleFromCard(recipe(), displayCard);
  assert.strictEqual(display.level, 'tall');
  assert.strictEqual(display.height_mm, 2080,
    'the 2080 preset must not stretch to the recipe tall default');
  assert.deepStrictEqual(display.rows, displayRows);
});

test('a saved card carries finishing parts into the Configurator module', () => {
  const card = {
    category: 'Base', front: 'door', wmm: 600, hmm: 880, dmm: 619,
    opts: {
      left_side_panel: 'end', right_side_panel: 'cover',
      finish_panel_thickness: 21, upstand: true,
      upstand_height: 125, upstand_thickness: 18
    }
  };
  const module = dmModuleFromCard(recipe(), card);
  assert.deepStrictEqual(module.finishing_parts, {
    left_side: 'end', right_side: 'cover', panel_thickness_mm: 21,
    upstand: true, upstand_height_mm: 125, upstand_thickness_mm: 18
  });

  const fixed = dmModuleFromCard(recipe(), {
    category: 'Accessories', front: 'freestanding_cooker_600',
    wmm: 600, hmm: 900, dmm: 600,
    opts: { left_side_panel: 'cover', upstand: true }
  });
  assert.strictEqual(fixed.finishing_parts, undefined);
});

test('a saved sink card keeps its selected fixture model in the Configurator', () => {
  const quartz = dmModuleFromCard(recipe(), {
    category: 'Base', front: 'door', wmm: 800, hmm: 880, dmm: 619,
    opts: { sink: true, sink_model: 'quartz_double_760' }
  });
  assert.strictEqual(quartz.kind, 'sink');
  assert.deepStrictEqual(quartz.fixture_model, {
    id: 'quartz_double_760', version: 1, source: 'module_override'
  });

  const legacy = dmModuleFromCard(recipe(), {
    category: 'Base', front: 'door', wmm: 800, hmm: 880, dmm: 619,
    opts: { sink: true, sink_model: 'quartz_double_926' }
  });
  assert.strictEqual(legacy.fixture_model.id, 'quartz_double_760');
});

test('a saved door card keeps zero shelves, handing, leaf layout and opening', () => {
  const module = dmModuleFromCard(recipe(), {
    category: 'Base', front: 'door', wmm: 600, hmm: 880, dmm: 619,
    // The catalog-level value deliberately disagrees: saved opts are the
    // authoritative design choices restored by main.rb.
    shelves: 4, hinge: 'left', doors: 'auto',
    opts: { shelves: 0, hinge: 'right', doors: 'double', open: 65 }
  });
  assert.strictEqual(module.shelves, 0,
    'an explicit shelf-free interior reverted to the one-shelf default');
  assert.strictEqual(module.hinge, 'right');
  assert.strictEqual(module.doors, 'double');
  assert.strictEqual(module.open, 65);
});

test('changing a custom-section cabinet to a sink keeps its sections', () => {
  const rows = [{ type: 'door', height: 300 }, { type: 'drawer', height: 500 }];
  const entry = {
    level: 'base', kind: 'storage', front: 'custom', width_mm: 800,
    height_mm: 880, depth_mm: 619, rows: rows, drawers: 0, shelves: 0
  };
  autoApplyKind(entry, 'sink');
  assert.strictEqual(entry.kind, 'sink');
  assert.strictEqual(entry.front, 'custom');
  assert.deepStrictEqual(entry.rows, rows);
  assert.strictEqual(entry.fixture_model.id, 'apron_ceramic');
});

test('open shelving cabinets and standalone shelf accessories stay distinct', () => {
  const wallCard = {
    category: 'Wall', front: 'open_shelf',
    wmm: 600, hmm: 800, dmm: 389, shelves: 4
  };
  assert.strictEqual(dmAccessoryModule(wallCard), null);
  const cabinet = dmModuleFromCard(recipe(), wallCard);
  assert.deepStrictEqual(
    [cabinet.kind, cabinet.level, cabinet.width_mm, cabinet.height_mm,
      cabinet.depth_mm, cabinet.shelves],
    ['storage', 'wall', 600, 800, 389, 4]
  );

  const accessoryCard = {
    category: 'Accessories', front: 'open_shelf',
    wmm: 600, hmm: 300, dmm: 38, shelves: 4
  };
  assert.deepStrictEqual(dmAccessoryModule(accessoryCard),
    { kind: 'open_shelf', level: 'wall' });
  const accessory = dmModuleFromCard(recipe(), accessoryCard);
  assert.deepStrictEqual(
    [accessory.kind, accessory.level, accessory.width_mm,
      accessory.height_mm, accessory.depth_mm, accessory.shelves],
    ['open_shelf', 'wall', 600, 300, 38, 0]
  );
});

test('a row front without a complete valid layout stays out of the rail', () => {
  assert.strictEqual(dmCardIsListed({ category: 'Base', front: 'custom' }), false);
  assert.strictEqual(dmCardIsListed({
    category: 'Tall', front: 'display', hmm: 2080,
    rows: [{ type: 'door', height: 40 }]
  }), false);
  assert.strictEqual(dmCardIsListed({
    category: 'Base', front: 'custom', hmm: 880,
    rows: [{ type: 'unknown', height: 800 }]
  }), false);
  assert.strictEqual(dmCardIsListed({
    category: 'Tall', front: 'display', hmm: 2080,
    rows: [{ type: 'oven', height: 100 }, { type: 'door', height: 1900 }]
  }), false, 'an oven row below its appliance minimum is not buildable');
  assert.strictEqual(dmCardIsListed({
    category: 'Base', front: 'custom', hmm: 880,
    rows: [{ type: 'door', height: 800, shelves: 7 }]
  }), false, 'a row above the shelf limit is not buildable');
  assert.strictEqual(dmCardIsListed({
    category: 'Base', front: 'custom', hmm: 880,
    rows: [{ type: 'door', height: 800, style: 'x'.repeat(81) }]
  }), false, 'an overlong row style is not buildable');
  assert.strictEqual(dmCardIsListed({
    category: 'Base', front: 'custom', hmm: 880,
    rows: [{ type: 'door', height: 700 }]
  }), false, 'rows that do not fill the body are not buildable');
});

// ---- wall band ------------------------------------------------------------
//
// LayoutRecipe lays the wall modules into the declared spans and demands each
// span be consumed EXACTLY, so every edit up there has to leave the arithmetic
// true. These are the cases that used to be impossible because wall units
// simply refused to move.

// Leg A with a wall band: two spans, 0-1200 and 1800-3000, split by a tall unit.
function wallRecipe() {
  const r = recipe();
  r.build_settings.resolved_dimensions.wall_cabinet_height_mm = 600;
  r.build_settings.resolved_dimensions.wall_cabinet_depth_mm = 389;
  runA(r).levels.wall = {
    cabinet_depth_mm: 389, mount_height_mm: 1480,
    module_ids_start_to_end: ['AW1', 'AW2', 'AW3'],
    spans_mm: [[0, 1200], [1800, 3000]],
    reservations: [], alignment: { achieved: 'full' }
  };
  r.modules.push(
    { id: 'AW1', run_id: 'A', level: 'wall', kind: 'storage', width_mm: 600, height_mm: 600, depth_mm: 389 },
    { id: 'AW2', run_id: 'A', level: 'wall', kind: 'storage', width_mm: 600, height_mm: 600, depth_mm: 389 },
    { id: 'AW3', run_id: 'A', level: 'wall', kind: 'storage', width_mm: 1200, height_mm: 600, depth_mm: 389 }
  );
  return r;
}
function straightWallRecipe() {
  const r = wallRecipe();
  r.runs = [runA(r)];
  r.joins = [];
  r.modules = r.modules.filter(module => module.run_id === 'A');
  return r;
}
const wallIdsOf = r => runA(r).levels.wall.module_ids_start_to_end;
const spanTotals = (r) => {
  const map = {};
  r.modules.forEach(m => { map[m.id] = m; });
  const out = [];
  let at = 0;
  runA(r).levels.wall.spans_mm.forEach((span) => {
    const room = span[1] - span[0];
    let total = 0;
    while (at < wallIdsOf(r).length && total + map[wallIdsOf(r)[at]].width_mm <= room + 0.5) {
      total += map[wallIdsOf(r)[at]].width_mm; at++;
    }
    out.push({ room, total });
  });
  return out;
};

test('the wall fixture already consumes each span exactly', () => {
  const r = wallRecipe();
  spanTotals(r).forEach(s => assert.strictEqual(s.total, s.room));
  assert.deepStrictEqual(dmWallIds(runA(r)), ['AW1', 'AW2', 'AW3']);
});

test('wall modules lay out at the positions the builder will place them', () => {
  const r = wallRecipe();
  const map = sandbox.dmModuleMap(r);
  const laid = dmWallLayout(r, runA(r), map, null);
  assert.deepStrictEqual(laid.map(x => [x.id, x.start, x.end]), [
    ['AW1', 0, 600], ['AW2', 600, 1200], ['AW3', 1800, 3000]
  ], 'a module must never straddle the gap between two spans');
});

test('a narrower wall unit opens a gap so its span still adds up', () => {
  const r = wallRecipe();
  r.modules.filter(m => m.id === 'AW1')[0].width_mm = 400;
  const fit = dmBalanceWallBand(r, 'A');
  assert.strictEqual(fit.ok, true, fit.message);
  spanTotals(r).forEach(s => assert.strictEqual(s.total, s.room, 'span must stay exact'));
  const opened = r.modules.filter(m => m.level === 'wall' && m.kind === 'filler');
  assert.strictEqual(opened.length, 1);
  assert.strictEqual(opened[0].width_mm, 200);
  assert.strictEqual(opened[0].front, 'open',
    'a wall gap must build nothing — a filler front would hang a panel in mid-air');
});

test('a wall unit too wide for every span is refused, not silently dropped', () => {
  const r = wallRecipe();
  r.modules.filter(m => m.id === 'AW1')[0].width_mm = 2000;
  const fit = dmBalanceWallBand(r, 'A');
  assert.strictEqual(fit.ok, false);
  assert.ok(fit.shortfall > 0, 'the caller needs the millimetres to offer an extension');
});

test('a wall edit restates the alignment LayoutRecipe will recompute', () => {
  const r = wallRecipe();
  // 500 lands on no base seam (600/1200/3000) and no span bound, so the band
  // is only partially aligned and the recipe must say so.
  r.modules.filter(m => m.id === 'AW1')[0].width_mm = 500;
  dmBalanceWallBand(r, 'A');
  assert.strictEqual(runA(r).levels.wall.alignment.achieved, 'partial');

  const clean = wallRecipe();
  dmBalanceWallBand(clean, 'A');
  assert.strictEqual(runA(clean).levels.wall.alignment.achieved, 'full');
});

test('an empty wall band records alignment none', () => {
  const r = wallRecipe();
  runA(r).levels.wall.module_ids_start_to_end = [];
  dmSyncWallAlignment(r, runA(r));
  assert.strictEqual(runA(r).levels.wall.alignment.achieved, 'none');
});

test('moving a base cabinet restates the wall alignment it invalidates', () => {
  const r = wallRecipe();
  // Widening a base cabinet moves the seams the wall boundaries are measured
  // against; leaving `achieved` at its old value is a recipe Ruby refuses.
  r.modules.filter(m => m.id === 'A1')[0].width_mm = 550;
  const fit = dmBalanceRun(r, 'A');
  assert.strictEqual(fit.ok, true, fit.message);
  assert.strictEqual(runA(r).levels.wall.alignment.achieved, 'partial',
    'the wall boundaries no longer land on the new base seams');
});

test('a wall unit reorders within its own band and leaves the base alone', () => {
  const r = wallRecipe();
  const baseBefore = idsOf(r, 'A').slice();
  const fit = dmMoveModule(r, 'AW3', 'A', 0);
  assert.strictEqual(fit.ok, true, fit.message);
  assert.strictEqual(wallIdsOf(r)[0], 'AW3', 'it must take the slot it was dropped in');
  assert.deepStrictEqual(idsOf(r, 'A'), baseBefore, 'the base lineup must not move');
  spanTotals(r).forEach(s => assert.strictEqual(s.total, s.room, 'span must stay exact'));
});

test('a wall unit dropped into a full band reports how short the run is', () => {
  const r = wallRecipe();
  const added = { id: 'AWX', run_id: null, level: 'wall', kind: 'storage',
                  width_mm: 600, height_mm: 600, depth_mm: 389 };
  const fit = dmInsertModule(r, added, 'A', 0);
  assert.strictEqual(fit.ok, false);
  assert.strictEqual(fit.runId, 'A', 'the extend offer needs to know which run to grow');
  assert.ok(fit.shortfall >= 600, 'and by how much: ' + fit.shortfall);
});

test('a wall catalog card keeps its own height instead of the band default', () => {
  const r = wallRecipe();               // the run's own wall height is 600
  const tallCard = dmModuleFromCard(r, { category: 'Wall', front: 'door', wmm: 600, hmm: 1000 });
  assert.strictEqual(tallCard.level, 'wall');
  assert.strictEqual(tallCard.height_mm, 1000,
    'a 1000 mm wall card dragged in must not be flattened to the band default');

  const plainCard = dmModuleFromCard(r, { category: 'Wall', front: 'door', wmm: 600 });
  assert.strictEqual(plainCard.height_mm, 600, 'a card with no height takes the run default');
});

test('the wall height fallback names the height we actually ship', () => {
  // Only a recipe that predates resolved_dimensions reaches this. Naming the
  // old 600 here would rebuild such a set 200 mm short of the tall units its
  // tops are supposed to line up with.
  assert.strictEqual(dmWallHeightMm({}), 800);
  assert.strictEqual(dmWallHeightMm(null), 800);
  assert.strictEqual(dmWallHeightMm(wallRecipe()), 600,
    'a recipe that states its own height still wins');
});

test('a wall catalog drop keeps the card depth instead of the band default', () => {
  const r = recipe();
  const card = dmModuleFromCard(r, {
    category: 'Wall', front: 'door', wmm: 600, hmm: 720, dmm: 455
  });
  assert.strictEqual(card.depth_mm, 455);
});

test('a Tall catalog drop carries the recipe contract metadata', () => {
  const r = recipe();
  const added = dmModuleFromCard(r, { category: 'Tall', front: 'door', wmm: 600, drawers: 0 });
  assert.strictEqual(added.level, 'tall');
  assert.deepStrictEqual(added.occupies_levels, ['base', 'wall']);
});

test('an oven housing defaults to the standard oven and preserves a selected combi', () => {
  const r = recipe();
  const standard = dmModuleFromCard(r, {
    category: 'Base', front: 'oven_housing', wmm: 600
  });
  assert.strictEqual(standard.kind, 'oven');
  assert.strictEqual(standard.appliance_model.id, 'generic_oven_600');
  assert.strictEqual(dmCanSelectOven(standard), true);

  const combi = dmModuleFromCard(r, {
    category: 'Tall', front: 'oven_housing', wmm: 600,
    appliance_model: 'built_in_combi_microwave_595'
  });
  assert.strictEqual(combi.appliance_model.id, 'built_in_combi_microwave_595');
  assert.strictEqual(dmOvenModelId(combi.appliance_model), 'built_in_combi_microwave_595');
  assert.strictEqual(
    dmOvenModelId({ id: 'generic_combi_microwave_595' }),
    'built_in_combi_microwave_595'
  );
  assert.strictEqual(dmCanSelectOven(combi), true);

  const stack = dmModuleFromCard(r, {
    category: 'Tall', front: 'oven_micro', wmm: 600
  });
  assert.strictEqual(stack.kind, 'oven');
  assert.strictEqual(stack.appliance_model, undefined);
  assert.strictEqual(dmCanSelectOven(stack), false);
});

test('changing cabinet kind creates and clears the oven appliance reference', () => {
  const entry = { level: 'base', kind: 'storage', front: 'door', width_mm: 600 };
  autoApplyKind(entry, 'oven');
  assert.strictEqual(entry.kind, 'oven');
  assert.strictEqual(entry.front, 'oven_housing');
  assert.strictEqual(entry.appliance_model.id, 'generic_oven_600');
  entry.appliance_model = dmOvenModelReference('built_in_combi_microwave_595', 'module_override');
  autoApplyKind(entry, 'oven');
  assert.strictEqual(entry.appliance_model.id, 'built_in_combi_microwave_595');
  assert.strictEqual(entry.appliance_model.source, 'module_override');
  autoApplyKind(entry, 'storage');
  assert.strictEqual(entry.appliance_model, undefined);
});

test('changing an under-sink waste cabinet to storage clears waste and fixture models', () => {
  const entry = {
    level: 'base', kind: 'sink', front: 'under_sink_waste_sorting_600',
    width_mm: 600, drawers: 1, shelves: 0,
    fixture_model: { id: 'apron_ceramic', version: 1 },
    waste_model: { id: 'generic_under_sink_waste_20l', version: 1 }
  };
  autoApplyKind(entry, 'storage');
  assert.strictEqual(entry.kind, 'storage');
  assert.strictEqual(entry.fixture_model, undefined);
  assert.strictEqual(entry.waste_model, undefined);
});

test('the standalone combi card stays out of the configurator rail', () => {
  assert.strictEqual(dmCardIsListed({
    category: 'Accessories', front: 'built_in_combi_microwave_595'
  }), false);
});

test('replacing an oven housing preserves its selected appliance and a non-oven clears it', () => {
  const r = recipe();
  const oven = r.modules.find(entry => entry.id === 'B1');
  Object.assign(oven, {
    front: 'oven_housing', height_mm: 880, depth_mm: 619, drawers: 1, shelves: 0,
    appliance_model: dmOvenModelReference('built_in_combi_microwave_595', 'module_override')
  });
  let result = dmReplaceModule(r, 'B1', {
    category: 'Base', front: 'oven_housing', wmm: 600
  });
  assert.strictEqual(result.ok, true, result.message);
  assert.strictEqual(oven.appliance_model.id, 'built_in_combi_microwave_595');
  assert.strictEqual(oven.appliance_model.source, 'module_override');

  result = dmReplaceModule(r, 'B1', {
    category: 'Base', front: 'door', wmm: 600
  });
  assert.strictEqual(result.ok, true, result.message);
  assert.strictEqual(oven.appliance_model, undefined);
});

test('waste sorting cards and replacements preserve their matching models', () => {
  const r = recipe();
  const pullout = dmModuleFromCard(r, {
    category: 'Base', front: 'pullout_waste_sorting_600',
    wmm: 600, hmm: 880, dmm: 619
  });
  assert.strictEqual(pullout.kind, 'waste');
  assert.strictEqual(pullout.width_mm, 600);
  assert.strictEqual(pullout.drawers, 2);
  assert.strictEqual(pullout.shelves, 0);
  assert.strictEqual(pullout.waste_model.id, 'generic_waste_sorting_40l');

  const underSink = dmModuleFromCard(r, {
    category: 'Base', front: 'under_sink_waste_sorting_600',
    wmm: 600, hmm: 880, dmm: 619
  });
  assert.strictEqual(underSink.kind, 'sink');
  assert.strictEqual(underSink.drawers, 1);
  assert.strictEqual(underSink.fixture_model.id, 'apron_ceramic');
  assert.strictEqual(underSink.waste_model.id,
    'generic_under_sink_waste_20l');

  let result = dmReplaceModule(r, 'A2', {
    category: 'Base', front: 'pullout_waste_sorting_600',
    wmm: 600, hmm: 880, dmm: 619
  });
  assert.strictEqual(result.ok, true, result.message);
  const entry = r.modules.find(module => module.id === 'A2');
  assert.strictEqual(entry.waste_model.id, 'generic_waste_sorting_40l');

  result = dmReplaceModule(r, 'A2', {
    category: 'Base', front: 'under_sink_waste_sorting_600',
    wmm: 600, hmm: 880, dmm: 619
  });
  assert.strictEqual(result.ok, true, result.message);
  assert.strictEqual(entry.fixture_model.id, 'apron_ceramic');
  assert.strictEqual(entry.waste_model.id,
    'generic_under_sink_waste_20l');

  result = dmReplaceModule(r, 'A2', {
    category: 'Base', front: 'door', wmm: 600, hmm: 880, dmm: 619
  });
  assert.strictEqual(result.ok, true, result.message);
  assert.strictEqual(entry.waste_model, undefined);
});

test('catalog replacement transfers exact front metadata and clears the old product family', () => {
  const r = recipe();
  const entry = r.modules.find(module => module.id === 'A2');
  Object.assign(entry, {
    front: 'blind', hinge: 'left', doors: 'double', open: 100,
    blind_door_width_mm: 420, product_model: 'stale-product',
    blind_profile: 'stale-profile', system_depth_mm: 1000,
    body_depth_mm: 500, rail_depth_mm: 200, clearance_width_mm: 100,
    shelf_width_mm: 300, shelf_depth_mm: 250,
    __kcs_hood_restore: { stale: true },
    __kcs_sink_stove_restore: { id: 'generic_hob_400' }
  });

  let result = dmReplaceModule(r, 'A2', {
    category: 'Base', front: 'door', wmm: 600,
    opts: {
      hinge: 'right', doors: 'single', open: 0,
      cooktop_model: {
        id: 'generic_gas_hob_600', version: 1, source: 'module_override'
      }
    }
  });
  assert.strictEqual(result.ok, true, result.message);
  assert.deepStrictEqual([entry.hinge, entry.doors, entry.open],
    ['right', 'single', 0]);
  assert.deepStrictEqual(entry.cooktop_model, {
    id: 'generic_gas_hob_600', version: 1, source: 'module_override'
  });
  ['blind_door_width_mm', 'product_model', 'blind_profile',
   'system_depth_mm', 'body_depth_mm', 'rail_depth_mm',
   'clearance_width_mm', 'shelf_width_mm', 'shelf_depth_mm',
   '__kcs_hood_restore', '__kcs_sink_stove_restore'].forEach((key) => {
    assert.strictEqual(entry[key], undefined, key + ' survived the product swap');
  });

  result = dmReplaceModule(r, 'A2', {
    category: 'Base', front: 'blind', wmm: 900,
    opts: {
      blind_door_width: 300, product_model: 'ME test',
      blind_profile: 'rectangular', system_depth_mm: 900,
      body_depth_mm: 500, rail_depth_mm: 120,
      clearance_width_mm: 80, shelf_width_mm: 250, shelf_depth_mm: 300
    }
  });
  assert.strictEqual(result.ok, true, result.message);
  assert.deepStrictEqual(
    [entry.blind_door_width_mm, entry.product_model, entry.blind_profile,
      entry.system_depth_mm, entry.body_depth_mm, entry.rail_depth_mm,
      entry.clearance_width_mm, entry.shelf_width_mm, entry.shelf_depth_mm],
    [300, 'ME test', 'rectangular', 900, 500, 120, 80, 250, 300]
  );
  assert.strictEqual(entry.cooktop_model, undefined,
    'a blind replacement retained the previous configured cooktop');
});

test('the fixed freestanding refrigerator is a tall exact-size run member', () => {
  const r = recipe();
  const added = dmModuleFromCard(r, {
    category: 'Accessories', front: 'freestanding_fridge_836',
    wmm: 836, hmm: 1780, dmm: 702
  });
  assert.strictEqual(added.kind, 'refrigeration');
  assert.strictEqual(added.level, 'tall');
  assert.strictEqual(added.front, 'freestanding_fridge_836');
  // The product is 836 mm wide, but the planning slot includes 50 mm of
  // ventilation clearance on each side.
  assert.strictEqual(added.width_mm, 936);
  assert.strictEqual(added.height_mm, 1780);
  assert.strictEqual(added.depth_mm, 702);
  assert.deepStrictEqual(added.occupies_levels, ['base', 'wall']);
});

test('refrigerator reservations can be replaced only by another refrigerator', () => {
  const r = recipe();
  const fridge = r.modules.find(module => module.id === 'A1');
  Object.assign(fridge, {
    level: 'tall', kind: 'refrigeration', front: 'fridge_freezer',
    width_mm: 600, height_mm: 2080, depth_mm: 619,
    occupies_levels: ['base', 'wall']
  });
  assert.strictEqual(dmCanReplaceRefrigerator(fridge), true);
  assert.strictEqual(dmCanReplaceEntry(fridge), true);

  let result = dmReplaceModule(r, 'A1', {
    category: 'Tall', front: 'fridge_freezer', wmm: 600, hmm: 2280, dmm: 619,
    drawers: 8, shelves: 6,
    appliance_model: 'integrated_fridge_freezer_540'
  });
  assert.strictEqual(result.ok, true, result.message);
  assert.strictEqual(fridge.front, 'fridge_freezer');
  assert.strictEqual(fridge.level, 'tall');
  assert.strictEqual(fridge.height_mm, 2280);
  assert.strictEqual(fridge.drawers, 0);
  assert.strictEqual(fridge.shelves, 0);
  assert.deepStrictEqual(fridge.occupies_levels, ['base', 'wall']);

  result = dmReplaceModule(r, 'A1', {
    category: 'Base', front: 'door', wmm: 600, hmm: 880, dmm: 619
  });
  assert.strictEqual(result.ok, false);
  assert.ok(/tall|fridge|refrigerator/i.test(result.message));
});

test('a freestanding refrigerator replacement does not retain an integrated appliance model', () => {
  const r = recipe();
  const added = dmModuleFromCard(r, {
    category: 'Accessories', front: 'freestanding_fridge_836',
    wmm: 836, hmm: 1780, dmm: 702
  });
  assert.strictEqual(added.kind, 'refrigeration');
  assert.strictEqual(added.appliance_model, undefined);
});

test('a wider refrigerator reports the exact run shortfall before extension', () => {
  const r = recipe();
  r.runs[0].clear_length_mm = 1200;
  r.runs[0].levels.base.module_ids_start_to_end = ['A1', 'A2'];
  r.modules = [
    { id: 'A1', run_id: 'A', level: 'tall', kind: 'refrigeration',
      front: 'fridge_freezer', width_mm: 600, height_mm: 2080, depth_mm: 619,
      occupies_levels: ['base', 'wall'] },
    { id: 'A2', run_id: 'A', level: 'base', kind: 'storage',
      front: 'door', width_mm: 600, height_mm: 880, depth_mm: 619 }
  ];
  const replacement = {
    category: 'Accessories', front: 'freestanding_fridge_836',
    wmm: 836, hmm: 1780, dmm: 702
  };
  const changed = dmReplaceModule(r, 'A1', replacement);
  assert.strictEqual(changed.ok, false);
  assert.strictEqual(changed.runId, 'A');
  assert.strictEqual(changed.shortfall, 336);
  assert.ok(/short/.test(changed.message));
  assert.strictEqual(r.modules.find(module => module.id === 'A1').width_mm, 600);
});

test('a joined L run reframes its wall reservation when the refrigerator grows', () => {
  const r = recipe();
  const fridge = r.modules.find(module => module.id === 'A1');
  Object.assign(fridge, {
    level: 'tall', kind: 'refrigeration', front: 'fridge_freezer',
    height_mm: 2080, depth_mm: 619, occupies_levels: ['base', 'wall']
  });
  runA(r).levels.wall = {
    cabinet_depth_mm: 389, mount_height_mm: 1480,
    spans_mm: [[600, 2381]],
    reservations: [{ code: 'TALL_UNIT', interval_mm: [0, 600], over_module_id: 'A1' }],
    module_ids_start_to_end: ['AW1'], alignment: { achieved: 'full' }
  };
  r.joins[0].levels.wall = { takeoff_mm: { A: 619, B: 619 } };
  r.modules.push({ id: 'AW1', run_id: 'A', level: 'wall', kind: 'storage',
    front: 'door', width_mm: 1781, height_mm: 600, depth_mm: 389 });

  const replacement = {
    category: 'Accessories', front: 'freestanding_fridge_836',
    wmm: 836, hmm: 1780, dmm: 702
  };
  let result = dmReplaceModule(r, 'A1', replacement);
  assert.strictEqual(result.ok, false, 'the unchanged L cannot hide the wider fridge');
  assert.strictEqual(result.shortfall, 336);
  assert.strictEqual(r.modules.find(module => module.id === 'A1').width_mm, 600,
    'a refused replacement must roll back');

  result = dmResizeRun(r, 'A', 3336);
  assert.strictEqual(result.ok, true, JSON.stringify(result));
  result = dmReplaceModule(r, 'A1', replacement);
  assert.strictEqual(result.ok, true, result.message);
  assert.deepStrictEqual(runA(r).levels.wall.spans_mm, [[936, 2717]]);
  assert.deepStrictEqual(runA(r).levels.wall.reservations[0].interval_mm, [0, 936]);
});

test('the fixed freestanding cooker is a base-level exact-size run member', () => {
  const r = recipe();
  const added = dmModuleFromCard(r, {
    category: 'Accessories', front: 'freestanding_cooker_600',
    wmm: 600, hmm: 900, dmm: 600
  });
  assert.strictEqual(added.kind, 'oven');
  assert.strictEqual(added.level, 'base');
  assert.strictEqual(added.front, 'freestanding_cooker_600');
  assert.strictEqual(added.width_mm, 600);
  assert.strictEqual(added.height_mm, 900);
  assert.strictEqual(added.depth_mm, 600);
  assert.strictEqual(added.drawers, 0);
  assert.strictEqual(added.shelves, 0);
  assert.strictEqual(added.occupies_levels, undefined);
});

test('the fixed washing machine card canonicalizes a hostile payload', () => {
  const r = recipe();
  const added = dmModuleFromCard(r, {
    category: 'Accessories', front: 'freestanding_washing_machine_600',
    wmm: 900, hmm: 2100, dmm: 300, drawers: 4, shelves: 6,
    appliance_model: { id: 'generic_dishwasher_598', version: 1 },
    fixture_model: { id: 'apron_ceramic', version: 1 },
    opts: { left_side_panel: 'cover', upstand: true }
  });
  assert.strictEqual(added.kind, 'laundry');
  assert.strictEqual(added.level, 'base');
  assert.strictEqual(added.front, 'freestanding_washing_machine_600');
  assert.deepStrictEqual(
    [added.width_mm, added.height_mm, added.depth_mm],
    [600, 850, 659]
  );
  assert.deepStrictEqual([added.drawers, added.shelves], [0, 0]);
  ['occupies_levels', 'appliance_model', 'fixture_model', 'finishing_parts']
    .forEach((key) => {
      assert.strictEqual(added[key], undefined, key + ' survived canonicalization');
    });
});

test('the washing machine replaces one editable 600 mm base cabinet in place', () => {
  const base = {
    id: 'A2', run_id: 'A', level: 'base', kind: 'dishwasher',
    front: 'built_in_dishwasher_598', width_mm: 600,
    height_mm: 880, depth_mm: 619, drawers: 0, shelves: 0,
    appliance_model: { id: 'generic_dishwasher_598', version: 1 },
    fixture_model: { id: 'apron_ceramic', version: 1 },
    cooktop_model: { id: 'generic_hob_600', version: 1 },
    finishing_parts: { left_side: 'cover', upstand: true },
    open: 100, __kcs_hood_restore: { id: 'old' },
    __kcs_sink_stove_restore: { id: 'old' }
  };

  assert.strictEqual(dmCanReplaceWithFreestandingWashingMachine(base), true);
  assert.strictEqual(dmCanReplaceWithFreestandingWashingMachine(
    Object.assign({}, base, { width_mm: 599 })
  ), false);
  assert.strictEqual(dmCanReplaceWithFreestandingWashingMachine(
    Object.assign({}, base, { level: 'wall' })
  ), false);
  assert.strictEqual(dmCanReplaceWithFreestandingWashingMachine(
    Object.assign({}, base, { front: 'freestanding_cooker_600', kind: 'oven' })
  ), false);

  const replaced = dmApplyFreestandingWashingMachine(base);
  assert.strictEqual(replaced.id, 'A2');
  assert.strictEqual(replaced.run_id, 'A');
  assert.strictEqual(replaced.level, 'base');
  assert.strictEqual(replaced.kind, 'laundry');
  assert.strictEqual(replaced.front, 'freestanding_washing_machine_600');
  assert.deepStrictEqual(
    [replaced.width_mm, replaced.height_mm, replaced.depth_mm],
    [600, 850, 659]
  );
  assert.deepStrictEqual([replaced.drawers, replaced.shelves], [0, 0]);
  ['appliance_model', 'fixture_model', 'cooktop_model', 'finishing_parts',
   'open', '__kcs_hood_restore', '__kcs_sink_stove_restore'].forEach((key) => {
    assert.strictEqual(replaced[key], undefined, key + ' survived replacement');
  });
  assert.strictEqual(dmCanReplaceWithFreestandingWashingMachine(replaced), false);
});

test('the Accessories exterior hood keeps its fixed wall-module role', () => {
  const r = recipe();
  const added = dmModuleFromCard(r, {
    category: 'Accessories', build_category: 'Wall',
    front: 'wall_mounted_hood_598',
    wmm: 800, hmm: 900, dmm: 619, drawers: 4, shelves: 6,
    hood_model: { id: 'generic_hood_wall_low', version: 1 }
  });
  assert.strictEqual(added.kind, 'hood');
  assert.strictEqual(added.level, 'wall');
  assert.strictEqual(added.front, 'wall_mounted_hood_598');
  assert.deepStrictEqual(
    [added.width_mm, added.height_mm, added.depth_mm],
    [600, 630, 471]
  );
  assert.strictEqual(added.drawers, 0);
  assert.strictEqual(added.shelves, 0);
  assert.strictEqual(added.hood_model, undefined);
  assert.strictEqual(added.occupies_levels, undefined);
});

test('the exterior hood replaces one editable 600 mm wall cabinet in place', () => {
  const wall = {
    id: 'W1', run_id: 'A', level: 'wall', kind: 'storage', front: 'door',
    width_mm: 600, height_mm: 800, depth_mm: 389,
    drawers: 2, shelves: 3, rows: [{ type: 'door', height: 800 }],
    mirrors_base_module_id: 'A2',
    hood_model: { id: 'generic_hood_wall_low', version: 1 },
    fixture_model: { id: 'apron_ceramic', version: 1 }
  };

  assert.strictEqual(dmCanReplaceWithWallMountedHood(wall), true);
  assert.strictEqual(dmCanReplaceWithWallMountedHood(
    Object.assign({}, wall, { width_mm: 800 })
  ), false);
  assert.strictEqual(dmCanReplaceWithWallMountedHood(
    Object.assign({}, wall, { level: 'base' })
  ), false);
  assert.strictEqual(dmCanReplaceWithWallMountedHood(
    Object.assign({}, wall, { kind: 'filler', front: 'open' })
  ), false);

  const replaced = dmApplyWallMountedHood(wall);
  assert.strictEqual(replaced.id, 'W1');
  assert.strictEqual(replaced.run_id, 'A');
  assert.strictEqual(replaced.level, 'wall');
  assert.strictEqual(replaced.kind, 'hood');
  assert.strictEqual(replaced.front, 'wall_mounted_hood_598');
  assert.deepStrictEqual(
    [replaced.width_mm, replaced.height_mm, replaced.depth_mm],
    [600, 630, 471]
  );
  assert.deepStrictEqual([replaced.drawers, replaced.shelves], [0, 0]);
  ['rows', 'mirrors_base_module_id', 'hood_model', 'fixture_model'].forEach((key) => {
    assert.strictEqual(replaced[key], undefined, key + ' survived replacement');
  });
  assert.strictEqual(dmCanReplaceWithWallMountedHood(replaced), false);
});

test('Shift-click reaches the multi-selection branch', () => {
  assert.ok(!/ev\.button !== 0 \|\| ev\.shiftKey/.test(POINTER),
    'the initial pointer guard must not reject Shift-click');
  assert.ok(/if \(ev\.shiftKey\) \{ dmToggleSelect\(id\)/.test(POINTER),
    'Shift-click must toggle selection before starting a drag');
  assert.ok(/var guide = ffGuideById\(ffScene\(\), id\)/.test(FREEFORM_POINTER),
    'freeform pointer handling must resolve recommendation guides');
  assert.ok(/if \(guide\) \{\s*if \(ev\.shiftKey\) dmToggleSelect\(id\);\s*else dmSelectOnly\(id\);/s.test(FREEFORM_POINTER),
    'Shift-click on a blue guide must toggle the guide selection');
});

test('starting a repeat drag does not read an undefined width', () => {
  assert.ok(/_dmDrag = \{ id: id, target: null \}/.test(POINTER));
  assert.ok(!/_dmDrag = \{ id: id, width: width,/.test(POINTER));
});

// ---- extending the run ----------------------------------------------------
//
// Accepting "Extend the kitchen line?" grows clear_length_mm. Everything the
// recipe measures against that length has to move with it — LayoutRecipe.parse
// runs BEFORE reflow_manual and rejects the whole recipe otherwise, which is
// what made the extension look like it did nothing until Regenerate.

test('L leg controls follow source run ids after the planner sorts legs', () => {
  const r = recipe();
  r.runs[0].source_run_id = 'B';
  r.runs[1].source_run_id = 'A';
  assert.strictEqual(dmRunLengthInput(r, 'A').id, 'autoLegB');
  assert.strictEqual(dmRunLengthInput(r, 'B').id, 'autoRunLength');
});

test('G controls follow their explicit source run ids', () => {
  const r = recipe();
  r.display_label = 'g';
  // Output A/C are intentionally opposite their typed source roles, as happens
  // when the right arm is longer and becomes the planner's cold arm.
  r.runs[0].source_run_id = 'C';
  r.runs[1].source_run_id = 'B';
  r.runs.push({ id: 'C', source_run_id: 'A', clear_length_mm: 2400,
    levels: { base: { module_ids_start_to_end: [] } } });
  r.runs.push({ id: 'P', source_run_id: 'D', clear_length_mm: 1000,
    levels: { base: { module_ids_start_to_end: [] } } });
  assert.strictEqual(dmRunLengthInput(r, 'A').id, 'autoLegC');
  assert.strictEqual(dmRunLengthInput(r, 'B').id, 'autoRunLength');
  assert.strictEqual(dmRunLengthInput(r, 'C').id, 'autoLegB');
  assert.strictEqual(dmRunLengthInput(r, 'P').id, 'autoPeninsulaLength');

  r.room_input = { mode: 'picked_run_edges' };
  assert.strictEqual(dmRunLengthInput(r, 'A').id, 'autoLegB');
  assert.strictEqual(dmRunLengthInput(r, 'C').id, 'autoLegC');
});

test('starting from scratch preserves exact capacity as open reservations', () => {
  const original = wallRecipe();
  const scratch = autoScratchifyRecipe(original);
  assert.strictEqual(scratch.provenance.scratch_mode, true);
  scratch.runs.forEach(run => {
    const ids = idsOf(scratch, run.id);
    const total = ids.reduce((sum, id) => sum + widthOf(scratch, id), 0);
    assert.strictEqual(total, dmRunCapacity(scratch, run), 'run remains exact');
    ids.forEach(id => {
      const module = scratch.modules.filter(entry => entry.id === id)[0];
      assert.strictEqual(module.kind, 'filler');
      assert.strictEqual(module.front, 'open');
    });
  });
  const wall = runA(scratch).levels.wall;
  assert.ok(wall, 'wall runs remain valid drop targets');
  wall.module_ids_start_to_end.forEach(id => {
    const module = scratch.modules.filter(entry => entry.id === id)[0];
    assert.strictEqual(module.level, 'wall');
    assert.strictEqual(module.front, 'open');
  });
});

test('extending a run grows its clear length', () => {
  const r = wallRecipe();
  assert.strictEqual(dmExtendRun(r, 'A', 600), true);
  assert.strictEqual(runA(r).clear_length_mm, 3600);
});

test('restoring a resized recipe clears the derived target-span cache', () => {
  const r = wallRecipe();
  sandbox.autoState.targetSpans = { A: 3000 };
  const before = sandbox.dmSnapshot(r);
  assert.strictEqual(dmExtendRun(r, 'A', 600), true);
  // Reading a fit target after the extension would cache 3600 in the browser.
  sandbox.autoState.targetSpans.A = 3600;

  sandbox.dmRestore(r, before);

  assert.strictEqual(runA(r).clear_length_mm, 3000);
  assert.deepStrictEqual(sandbox.autoState.targetSpans, {},
    'undo kept the later run span and would report the restored run under-filled');
});

test('Auto checkpoints restore work-centre and worktop surface contracts', () => {
  const r = recipe();
  r.schema_id = 'kcs.auto_layout_recipe';
  r.build_settings.resolved_dimensions.worktop_thickness_mm = 20;
  r.work_centers = {
    cleanup: { module_id: 'A1', dishwasher_module_id: null },
    cooking: { module_id: 'B1' }
  };
  r.surfaces = {
    worktop: { owner: 'layout_root', thickness_mm: 20, seams: [] }
  };
  const before = sandbox.dmSnapshot(r);

  r.build_settings.resolved_dimensions.worktop_thickness_mm = 38;
  r.work_centers.cleanup.module_id = 'REMOVED';
  r.surfaces.worktop.thickness_mm = 38;
  sandbox.dmRestore(r, before);

  assert.strictEqual(r.build_settings.resolved_dimensions.worktop_thickness_mm, 20);
  assert.deepStrictEqual(r.work_centers, {
    cleanup: { module_id: 'A1', dishwasher_module_id: null },
    cooking: { module_id: 'B1' }
  }, 'undo kept the appliance index from the later cabinet roles');
  assert.strictEqual(r.surfaces.worktop.thickness_mm, 20,
    'undo left surfaces.worktop disagreeing with resolved_dimensions');
});

test('free-design snapshots restore shape and joins as one graph', () => {
  const scene = {
    schema_id: 'kcs.freeform_scene', shape: 'straight', joins: [],
    runs: [{ id: 'A', clear_length_mm: 3000 }], placements: [],
    guides: [{ id: 'Z1' }], open_regions: [], build_settings: {},
    room_input: { mode: 'picked_run_edges', room_side_confirmed: false }
  };
  const before = sandbox.dmSnapshot(scene);
  scene.shape = 'g';
  scene.runs = [{ id: 'A' }, { id: 'B' }, { id: 'C' }, { id: 'D' }];
  scene.joins = [{ id: 'P1', type: 'peninsula_terminal' }];
  scene.room_input = { mode: 'manual_runs', room_side_confirmed: true };

  sandbox.dmRestore(scene, before);

  assert.strictEqual(scene.shape, 'straight');
  assert.deepStrictEqual(scene.runs.map(run => run.id), ['A']);
  assert.deepStrictEqual(scene.joins, [],
    'undo restored the old runs but left a join from the newer shape');
  assert.deepStrictEqual(scene.room_input,
    { mode: 'picked_run_edges', room_side_confirmed: false },
    'undo restored picked geometry without restoring its room-side safety gate');
});

test('resizing an L run keeps its joined corner fixed in world space', () => {
  const r = recipe();
  const cornerBefore = [
    runA(r).origin_mm[0] + runA(r).direction[0] * runA(r).clear_length_mm,
    runA(r).origin_mm[1] + runA(r).direction[1] * runA(r).clear_length_mm
  ];
  const legBefore = runB(r).origin_mm.slice();

  assert.strictEqual(dmResizeRun(r, 'A', 3600).ok, true);
  assert.deepStrictEqual(runA(r).origin_mm, [-600, 0],
    'the exterior end should move instead of pushing the corner through the other leg');
  assert.deepStrictEqual([
    runA(r).origin_mm[0] + runA(r).direction[0] * runA(r).clear_length_mm,
    runA(r).origin_mm[1] + runA(r).direction[1] * runA(r).clear_length_mm
  ], cornerBefore);
  assert.deepStrictEqual(runB(r).origin_mm, legBefore,
    'the anchored perpendicular leg moved with an already-fixed corner');
});

test('resizing a run between two corners moves the downstream joined branch', () => {
  const r = {
    build_settings: { resolved_dimensions: { base_height_mm: 880, cabinet_depth_mm: 619 } },
    runs: [
      { id: 'A', origin_mm: [0, 0], direction: [0, 1], clear_length_mm: 2400,
        levels: { base: { module_ids_start_to_end: ['AF'] } } },
      { id: 'B', origin_mm: [0, 0], direction: [1, 0], clear_length_mm: 3000,
        levels: { base: { module_ids_start_to_end: ['BF'] } } },
      { id: 'C', origin_mm: [3000, 0], direction: [0, 1], clear_length_mm: 2400,
        levels: { base: { module_ids_start_to_end: ['CF'] } } },
      { id: 'P', origin_mm: [3000, 2400], direction: [-1, 0], clear_length_mm: 1000,
        levels: { base: { module_ids_start_to_end: ['PF'] } } }
    ],
    joins: [
      { id: 'C1', type: 'inside_corner', run_ids: ['A', 'B'],
        run_ends: { A: 'start', B: 'start' }, levels: { base: { takeoff_mm: { A: 0, B: 0 } } } },
      { id: 'C2', type: 'inside_corner', run_ids: ['B', 'C'],
        run_ends: { B: 'end', C: 'start' }, levels: { base: { takeoff_mm: { B: 0, C: 0 } } } },
      { id: 'P1', type: 'peninsula_terminal', run_ids: ['C', 'P'],
        run_ends: { C: 'end', P: 'start' }, levels: { base: { takeoff_mm: { C: 0, P: 0 } } } }
    ],
    modules: [
      { id: 'AF', run_id: 'A', level: 'base', kind: 'filler', width_mm: 2400 },
      { id: 'BF', run_id: 'B', level: 'base', kind: 'filler', width_mm: 3000 },
      { id: 'CF', run_id: 'C', level: 'base', kind: 'filler', width_mm: 2400 },
      { id: 'PF', run_id: 'P', level: 'base', kind: 'filler', width_mm: 1000 }
    ]
  };

  assert.strictEqual(dmResizeRun(r, 'B', 3600).ok, true);
  assert.deepStrictEqual(r.runs[0].origin_mm, [0, 0], 'the anchored U arm moved');
  assert.deepStrictEqual(r.runs[2].origin_mm, [3600, 0], 'the far U arm did not follow the back wall');
  assert.deepStrictEqual(r.runs[3].origin_mm, [3600, 2400],
    'the peninsula downstream of the moved arm was left behind');
});

test('a tee parent cannot shrink past its peninsula attachment', () => {
  const r = {
    build_settings: { resolved_dimensions: { base_height_mm: 880, cabinet_depth_mm: 619 } },
    runs: [
      { id: 'A', origin_mm: [0, 0], direction: [1, 0], clear_length_mm: 3600,
        levels: { base: { module_ids_start_to_end: ['AF'] } } },
      { id: 'P', origin_mm: [2500, 0], direction: [0, 1], clear_length_mm: 1000,
        levels: { base: { module_ids_start_to_end: ['PF'] } } }
    ],
    joins: [{ id: 'P1', type: 'peninsula_tee', run_ids: ['A', 'P'],
      run_ends: { A: 'middle', P: 'start' }, attachment_mm: { A: 2500 },
      levels: { base: { takeoff_mm: { A: 0, P: 0 } } } }],
    modules: [
      { id: 'AF', run_id: 'A', level: 'base', kind: 'filler', width_mm: 3600 },
      { id: 'PF', run_id: 'P', level: 'base', kind: 'filler', width_mm: 1000 }
    ]
  };
  const before = JSON.stringify(r);
  const fit = dmResizeRun(r, 'A', 2400);
  assert.strictEqual(fit.ok, false);
  assert.strictEqual(fit.band, 'topology');
  assert.deepStrictEqual(r, JSON.parse(before), 'the refused tee shrink changed the recipe');
});

test('extending leaves the BASE band consuming the longer run exactly', () => {
  // LayoutRecipe#verify_base_band! measures the base modules plus the corner
  // takeoffs against clear_length_mm. Growing the run and stretching only the
  // wall band left the base lineup short by the extension, so LayoutRecipe.parse
  // rejected the whole recipe and the extension looked like it did nothing.
  // A base drop hid this because its retried insert absorbed the extra length;
  // a WALL drop does not touch the base band at all.
  const r = wallRecipe();
  const total = () => idsOf(r, 'A').reduce((sum, id) => sum + widthOf(r, id), 0);
  assert.strictEqual(total(), runA(r).clear_length_mm, 'the fixture starts exact');

  dmExtendRun(r, 'A', 600);
  assert.strictEqual(runA(r).clear_length_mm, 3600);
  assert.strictEqual(total(), 3600,
    'the base band is short by the extension and Ruby refuses the recipe');
});

test('an edited run can grow and shrink through its residual filler space', () => {
  const r = straightWallRecipe();
  assert.strictEqual(dmResizeRun(r, 'A', 3600).ok, true);
  assert.strictEqual(runA(r).clear_length_mm, 3600);
  assert.strictEqual(dmResizeRun(r, 'A', 3200).ok, true);
  assert.strictEqual(runA(r).clear_length_mm, 3200);
  assert.strictEqual(idsOf(r, 'A').reduce((sum, id) => sum + widthOf(r, id), 0), 3200,
    'the base band must remain exact after shrinking');
  spanTotals(r).forEach(s => assert.strictEqual(s.total, s.room,
    'the wall band must remain exact after shrinking'));
});

test('shrinking an edited run never narrows real cabinets and rolls back cleanly', () => {
  const r = straightWallRecipe();
  r.modules.filter(m => m.id === 'A3')[0].kind = 'storage';
  const before = JSON.stringify(r);
  const fit = dmResizeRun(r, 'A', 2800);
  assert.strictEqual(fit.ok, false);
  assert.ok(fit.shortfall > 0, 'the refusal identifies how much space must be freed');
  assert.deepStrictEqual(r, JSON.parse(before), 'a refused resize must change nothing');
});

test('resizing a straight run moves the wall reservation with an end refrigerator', () => {
  const r = straightWallRecipe();
  const map = sandbox.dmModuleMap(r);
  map.A1.kind = 'storage';
  map.A2.kind = 'filler';
  map.A2.width_mm = 1800;
  map.A3.width_mm = 600;
  map.A3.kind = 'refrigeration';
  map.A3.level = 'tall';
  map.A3.occupies_levels = ['base', 'wall'];
  runA(r).levels.wall.spans_mm = [[0, 2400]];
  runA(r).levels.wall.reservations = [
    { code: 'TALL_UNIT', interval_mm: [2400, 3000], over_module_id: 'A3' }
  ];

  const fit = dmResizeRun(r, 'A', 3200);
  assert.strictEqual(fit.ok, true, JSON.stringify(fit));
  assert.deepStrictEqual(runA(r).levels.wall.reservations[0].interval_mm, [2600, 3200],
    'the refrigerator reservation follows its rebalanced base position');
  assert.deepStrictEqual(runA(r).levels.wall.spans_mm, [[0, 2600]],
    'the upper span ends where the moved refrigerator begins');
  spanTotals(r).forEach(s => assert.strictEqual(s.total, s.room));
});

test('a base drop still fits the space an extension just opened', () => {
  // The other half of the same fix: re-balancing the base band up front must
  // not close the door on the drop the extension was offered for. The insert's
  // own balance eats the new filler straight back out.
  const r = wallRecipe();
  dmExtendRun(r, 'A', 600);
  const added = { id: 'DX', run_id: null, level: 'base', kind: 'storage',
                  width_mm: 600, front: 'door' };
  const fit = dmInsertModule(r, added, 'A', 1);
  assert.strictEqual(fit.ok, true, fit.message);
  assert.strictEqual(idsOf(r, 'A').reduce((sum, id) => sum + widthOf(r, id), 0), 3600);
});

test('extending stretches the wall band AND leaves every span consumed exactly', () => {
  const r = wallRecipe();
  dmExtendRun(r, 'A', 600);

  const spans = runA(r).levels.wall.spans_mm;
  assert.deepStrictEqual(spans[spans.length - 1], [1800, 3600],
    'the new space must be reachable in the wall band too');

  // The invariant LayoutRecipe#walk_wall_spans! enforces.
  const map = sandbox.dmModuleMap(r);
  const ids = dmWallIds(runA(r));
  let at = 0;
  spans.forEach((span) => {
    let position = span[0];
    while (at < ids.length && position < span[1] - 0.5) {
      position += map[ids[at]].width_mm;
      at++;
    }
    assert.strictEqual(position, span[1],
      'span ' + JSON.stringify(span) + ' is not consumed exactly; modules reach ' + position);
  });
  assert.strictEqual(at, ids.length, 'no wall module may be left over');
});

test('extending restates the alignment LayoutRecipe recomputes', () => {
  const r = wallRecipe();
  dmExtendRun(r, 'A', 600);
  const achieved = runA(r).levels.wall.alignment.achieved;
  assert.ok(achieved === 'full' || achieved === 'partial', achieved);

  // Recompute it independently the way verify_alignment_achieved! does.
  const map = sandbox.dmModuleMap(r);
  const key = (v) => Math.round(v * 1000);
  const marks = {};
  let cursor = 0;
  marks[key(cursor)] = true;
  idsOf(r, 'A').forEach((id) => { cursor += map[id].width_mm; marks[key(cursor)] = true; });
  runA(r).levels.wall.spans_mm.forEach((s) => { marks[key(s[0])] = true; marks[key(s[1])] = true; });

  const ids = dmWallIds(runA(r));
  let stray = false, at = 0;
  runA(r).levels.wall.spans_mm.forEach((span) => {
    let position = span[0];
    if (!marks[key(position)]) stray = true;
    while (at < ids.length && position < span[1] - 0.5) {
      position += map[ids[at]].width_mm;
      if (!marks[key(position)]) stray = true;
      at++;
    }
  });
  assert.strictEqual(achieved, stray ? 'partial' : 'full',
    'a recorded value that disagrees with the geometry is rejected by Ruby');
});

test('a run cannot be extended past the planner maximum', () => {
  const r = wallRecipe();
  runA(r).clear_length_mm = 11900;
  assert.strictEqual(dmExtendRun(r, 'A', 600), false,
    '12000 mm is LayoutPlanner MAX_RUN_MM');
  assert.strictEqual(runA(r).clear_length_mm, 11900, 'a refused extension changes nothing');
});

test('the extension is rounded up to a whole unit', () => {
  assert.strictEqual(dmExtendStepMm(1), 10);
  assert.strictEqual(dmExtendStepMm(600), 600);
  assert.strictEqual(dmExtendStepMm(601), 610);
});

test('the corner unit cannot be removed', () => {
  const r = recipe();
  r.modules.filter(m => m.id === 'A2')[0].kind = 'corner';
  assert.strictEqual(dmRemoveModules(r, ['A2']), 0);
  assert.strictEqual(r.modules.filter(m => m.id === 'A2')[0].kind, 'corner');
});

// ---- multi-selection moves ------------------------------------------------

test('a multi-selection lands contiguously and keeps its run order', () => {
  const r = recipe();
  const fit = dmMoveSelection(r, ['A1', 'A2'], 'A', { base: 1 });  // after A3
  assert.strictEqual(fit.ok, true, fit.message);
  assert.deepStrictEqual(idsOf(r, 'A'), ['A3', 'A1', 'A2']);
  const total = idsOf(r, 'A').reduce((s, m) => s + widthOf(r, m), 0);
  assert.strictEqual(total, 3000);
});

test('a multi-selection lands at the slot it was dropped on, not the end', () => {
  const r = recipe();
  const fit = dmMoveSelection(r, ['A3'], 'A', { base: 0 });   // to the very front
  assert.strictEqual(fit.ok, true, fit.message);
  assert.deepStrictEqual(idsOf(r, 'A'), ['A3', 'A1', 'A2']);
});

test('a multi-selection can hop legs and rebalances both runs', () => {
  const r = recipe();
  // Give leg B room for the pair by widening its filler out of leg A's surplus.
  r.modules.filter(m => m.id === 'B2')[0].width_mm = 919;
  const fit = dmMoveSelection(r, ['A1', 'A2'], 'B', { base: 0 });
  assert.strictEqual(fit.ok === true || /short/.test(fit.message), true, fit.message);
  if (fit.ok) {
    ['A', 'B'].forEach(id => {
      const run = r.runs.filter(x => x.id === id)[0];
      const total = idsOf(r, id).reduce((s, m) => s + widthOf(r, m), 0);
      assert.strictEqual(total, dmRunCapacity(r, run), 'run ' + id + ' must stay exactly full');
    });
  }
});

test('a refused multi-move rolls every touched run back', () => {
  const r = recipe();
  const before = JSON.stringify(r);
  // B has only 919 of filler; 1200 of cabinets cannot fit.
  const fit = dmMoveSelection(r, ['A1', 'A2'], 'B', { base: 0 });
  if (!fit.ok) assert.strictEqual(JSON.stringify(r), before, 'must roll back both runs');
});

// Shift-click a base cabinet AND the wall unit over it, then drag the pair.
// Each half reorders in its own band; both land at the same point along the run.
test('a selection spanning both bands moves as one gesture', () => {
  const r = wallRecipe();
  const baseBefore = idsOf(r, 'A').slice();
  const wallBefore = dmWallIds(runA(r)).slice();

  const fit = dmMoveSelection(r, ['A1', 'AW3'], 'A', { base: 1, wall: 0 });
  assert.strictEqual(fit.ok, true, fit.message);

  assert.notDeepStrictEqual(idsOf(r, 'A'), baseBefore, 'the base cabinet must have moved');
  assert.notDeepStrictEqual(dmWallIds(runA(r)), wallBefore, 'the wall unit must have moved too');
  assert.strictEqual(idsOf(r, 'A').indexOf('A1'), 1, 'base half lands in its own slot');
  assert.strictEqual(dmWallIds(runA(r)).indexOf('AW3'), 0, 'wall half lands in its own slot');

  // Both bands must still satisfy the invariants Ruby re-checks.
  const run = runA(r);
  const total = idsOf(r, 'A').reduce((s, m) => s + widthOf(r, m), 0);
  assert.strictEqual(total, dmRunCapacity(r, run), 'base band still exactly full');
  spanTotals(r).forEach(s => assert.strictEqual(s.total, s.room, 'wall span still exact'));
});

test('a mixed move that will not fit rolls BOTH bands back', () => {
  const r = wallRecipe();
  const before = JSON.stringify(r);
  // Nothing movable can make room for an extra 2 m of wall unit.
  r.modules.filter(m => m.id === 'AW3')[0].width_mm = 2000;
  const fit = dmMoveSelection(r, ['A1', 'AW3'], 'A', { base: 0, wall: 0 });
  if (!fit.ok) {
    r.modules.filter(m => m.id === 'AW3')[0].width_mm = 1200;
    assert.strictEqual(JSON.stringify(r), before, 'a refused mixed move changes nothing');
  }
});

test('dragging a multi-selection leaves all of them out of the slot maths', () => {
  const r = recipe();
  const spans = dmSpans(r, runA(r), sandbox.dmModuleMap(r), ['A1', 'A2']);
  assert.deepStrictEqual(spans.map(s => s.id), ['A3']);
  assert.strictEqual(spans[0].start, 0, 'the freed space must close up for the preview');
});

// ---- Custom-tab round trip ------------------------------------------------
//
// "Edit in Custom" writes a module into the builder form and the Update button
// writes it back. The two conversions must be exact inverses or a cabinet grows
// or shrinks every time it is opened. Depth is the trap: the form field holds
// the CARCASS depth while the module records the TOTAL, which differ by one
// front thickness.

// Scoped to the two functions themselves — app.js fills cDcarc in more than one
// place, and matching the file at large silently tested the wrong one.
//
// Comments are stripped first: these functions are heavily commented and the
// prose names the very identifiers under test, so matching raw text passed even
// when the CODE had been changed out from under it.
function codeOf(body) {
  return body.replace(/^[ \t]*\/\/.*$/gm, '').replace(/\/\*[\s\S]*?\*\//g, '');
}
const EDIT_OUT = codeOf(extract('dmEditInCustom'));
const EDIT_IN = codeOf(extract('dmApplyCustomToSet'));

test('the Custom round trip converts depth symmetrically', () => {
  assert.ok(/set\("cDcarc"/.test(EDIT_OUT), 'the edit path no longer fills cDcarc');
  assert.ok(/currentFrontThicknessMm|frontT/.test(EDIT_OUT),
    'writing the form must subtract the front thickness, since cDcarc is the carcass');
  assert.ok(/entry\.depth_mm/.test(EDIT_IN), 'the update path no longer writes a depth');
  assert.ok(/getTotalDepth/.test(EDIT_IN),
    'reading it back must add the front thickness again, or the cabinet drifts');
});

test('the Custom round trip converts height symmetrically', () => {
  // Base/Tall cH is the BODY height; the module records body + plinth.
  assert.ok(/- plinth/.test(EDIT_OUT), 'the edit path must strip the plinth off the module height');
  assert.ok(/\+ plinth/.test(EDIT_IN), 'the update path must add the plinth back');
});

test('the Custom update reads the retained set while the Configurator is hidden', () => {
  assert.ok(/dmLoadedRecipe\(\)/.test(EDIT_IN),
    'the update must read the loaded set independently of the visible workflow');
  assert.ok(!/dmActiveRecipe\(\)/.test(EDIT_IN),
    'dmActiveRecipe is Configurator-only and is always null while Custom is visible');
  assert.ok(/dmReturnToConfigurator\(\)/.test(EDIT_IN),
    'a successful update must return to the Configurator');
  assert.ok(/_skipAutoPlanOnce\s*=\s*true/.test(codeOf(extract('dmReturnToConfigurator'))),
    'returning must not start an extra recommendation pass over the edited set');
});

test('a refused Custom update leaves the set untouched', () => {
  assert.ok(/dmSnapshot\(recipe\)|JSON\.stringify\(\{ runs: recipe\.runs/.test(EDIT_IN),
    'the update must snapshot before mutating');
  assert.ok(/dmBalanceBand|dmBalanceRun/.test(EDIT_IN),
    'a width change must settle against the filler rule');
  assert.ok(/recipe\.runs = restored\.runs|dmRestore\(/.test(EDIT_IN),
    'a run that cannot fit the new size must roll back');
});

test('layout mutators refuse a free-design scene instead of half-rolling it back', () => {
  // Their rollback only restores { runs, modules }; a scene keeps placements.
  const scene = {
    schema_id: 'kcs.freeform_scene', shape: 'straight', joins: [],
    runs: [{ id: 'A', clear_length_mm: 3000,
             levels: { base: { module_ids_start_to_end: ['P1'] } } }],
    placements: [{ id: 'P1', run_id: 'A', level: 'base', kind: 'storage', width_mm: 600 }]
  };
  const before = JSON.stringify(scene);
  [
    () => dmMoveModule(scene, 'P1', 'A', 0),
    () => dmReplaceModule(scene, 'P1', { category: 'Base', front: 'door' }),
    () => dmMoveSelection(scene, ['P1'], 'A', { base: 0 }),
    () => dmInsertModule(scene, { id: 'P2', level: 'base', kind: 'storage', width_mm: 600 }, 'A', 0)
  ].forEach((call, index) => {
    const result = call();
    assert.strictEqual(result.ok, false, 'mutator ' + index + ' accepted a free-design scene');
    assert.ok(result.message, 'mutator ' + index + ' refused silently');
  });
  assert.strictEqual(JSON.stringify(scene), before, 'a refused edit changed the scene');
});

test('an unknown dimension position stays unknown instead of becoming 0 mm', () => {
  const r = recipe();
  const a2 = r.modules[1];
  a2.position_mm = null;
  assert.strictEqual(sandbox.dmDimPositionMm(r, runA(r), a2), 600,
    'a null position_mm must fall through to the band walk, not Number(null) === 0');
  const stray = { id: 'X9', run_id: 'A', level: 'base', width_mm: 600 };
  assert.strictEqual(sandbox.dmDimPositionMm(r, runA(r), stray), null);
  assert.ok(/position == null \|\| !isFinite\(position\)/.test(extract('dmDimensionPoints')),
    'dmDimensionPoints must reject the null "position unknown" sentinel; isFinite(null) is true');
});

// ---- picking maths --------------------------------------------------------

test('a matrix inverse round-trips a point', () => {
  const m = [2,0,0,0, 0,3,0,0, 0,0,4,0, 5,6,7,1];
  const back = dmApply4(dmInvert4(m), dmApply4(m, [1, 2, 3]));
  [0, 1, 2].forEach(i => assert.ok(Math.abs(back[i] - [1, 2, 3][i]) < 1e-9));
});

test('a ray hits a box in front of it and misses one behind', () => {
  const box = { min: [0, 0, 0], max: [1, 1, 1] };
  assert.ok(dmHitBox({ o: [0.5, 0.5, 5], d: [0, 0, -1] }, box.min, box.max, 0) !== null);
  assert.strictEqual(dmHitBox({ o: [0.5, 0.5, 5], d: [0, 0, 1] }, box.min, box.max, 0), null);
  assert.strictEqual(dmHitBox({ o: [9, 9, 5], d: [0, 0, -1] }, box.min, box.max, 0), null);
});

test('pick tolerance lets a near miss still count', () => {
  const box = { min: [0, 0, 0], max: [1, 1, 1] };
  const ray = { o: [1.2, 0.5, 5], d: [0, 0, -1] };
  assert.strictEqual(dmHitBox(ray, box.min, box.max, 0), null);
  assert.ok(dmHitBox(ray, box.min, box.max, 12) !== null, '12mm of slop should catch it');
});

if (!process.exitCode) console.log(passed + ' direct-manipulation assertions passed');
