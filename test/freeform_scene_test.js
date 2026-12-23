const assert = require("node:assert/strict");
const fs = require("node:fs");
const vm = require("node:vm");

const context = { window: {}, console };
vm.runInNewContext(
  fs.readFileSync("kitchen_crafter/html/freeform_scene.js", "utf8"),
  context,
  { filename: "freeform_scene.js" }
);
const Freeform = context.window.KCSFreeform;

const recipe = {
  schema_id: "kcs.auto_layout_recipe",
  shape: "g",
  build_settings: {
    resolved_dimensions: {
      base_height_mm: 880,
      cabinet_depth_mm: 619,
      wall_cabinet_height_mm: 800,
      wall_cabinet_depth_mm: 389,
      wall_mount_height_mm: 1500,
      tall_height_mm: 2100
    }
  },
  runs: [
    {
      id: "A", kind: "wall", clear_length_mm: 2600,
      origin_mm: [0, 0], direction: [1, 0], room_facing_normal: [0, -1],
      levels: { base: {}, wall: { mount_height_mm: 1500 } }
    },
    {
      id: "P", kind: "peninsula", clear_length_mm: 1200,
      origin_mm: [2600, 0], direction: [0, 1], room_facing_normal: [1, 0],
      levels: { base: {} }
    }
  ],
  joins: []
};

const scene = Freeform.sceneFromRecipe(recipe);
assert.equal(scene.schema_id, "kcs.freeform_scene");
assert.equal(scene.shape, "g");
assert.equal(scene.placements.length, 0);
assert.ok(scene.guides.length > 0);
const duplicateRunRecipe = JSON.parse(JSON.stringify(recipe));
duplicateRunRecipe.runs[1].id = " A ";
assert.throws(() => Freeform.sceneFromRecipe(duplicateRunRecipe),
  /Duplicate Free Design run id A\./,
  "normalized duplicate run IDs must be rejected before source references become ambiguous");
assert.deepEqual(Array.from(scene.runs).map((run) => run.id), ["A", "P"],
  "a valid recipe with unique run IDs must still convert successfully");
const reservedRecipe = JSON.parse(JSON.stringify(recipe));
reservedRecipe.runs[0].start_clearance_mm = 175;
reservedRecipe.runs[0].end_clearance_mm = 225;
const reservedScene = Freeform.sceneFromRecipe(reservedRecipe);
assert.equal(reservedScene.runs[0].start_clearance_mm, 175,
  "Free Design conversion discarded a source run's start reservation");
assert.equal(reservedScene.runs[0].end_clearance_mm, 225,
  "Free Design conversion discarded a source run's end reservation");
const peninsulaWallRecipe = JSON.parse(JSON.stringify(recipe));
peninsulaWallRecipe.runs[0].kind = "peninsula";
assert.throws(() => Freeform.sceneFromRecipe(peninsulaWallRecipe),
  /peninsula runs cannot declare a wall level/,
  "Free Design conversion accepted a wall level on a peninsula run");
const peninsulaFinishRecipe = JSON.parse(JSON.stringify(recipe));
peninsulaFinishRecipe.runs[1].back_treatment = " panel ";
peninsulaFinishRecipe.runs[1].exposed_end = " finished_panel ";
peninsulaFinishRecipe.runs[1].seating_overhang_mm = null;
const peninsulaFinishScene = Freeform.sceneFromRecipe(peninsulaFinishRecipe);
assert.equal(peninsulaFinishScene.runs[1].back_treatment, "panel");
assert.equal(peninsulaFinishScene.runs[1].exposed_end, "finished_panel");
assert.equal(peninsulaFinishScene.runs[1].seating_overhang_mm, 0);
const badPeninsulaTreatment = JSON.parse(JSON.stringify(peninsulaFinishRecipe));
badPeninsulaTreatment.runs[1].back_treatment = "banana";
assert.throws(() => Freeform.sceneFromRecipe(badPeninsulaTreatment),
  /unknown back treatment/,
  "an unknown peninsula back treatment must not survive source conversion");
const badPeninsulaOverhang = JSON.parse(JSON.stringify(peninsulaFinishRecipe));
badPeninsulaOverhang.runs[1].seating_overhang_mm = " ";
assert.throws(() => Freeform.sceneFromRecipe(badPeninsulaOverhang),
  /seating overhang must be finite and nonnegative/,
  "a malformed peninsula overhang must not be coerced to zero");
const falseIdRecipe = JSON.parse(JSON.stringify(recipe));
falseIdRecipe.runs = [JSON.parse(JSON.stringify(recipe.runs[0]))];
falseIdRecipe.runs[0].id = false;
falseIdRecipe.open_regions = [{
  run_id: "false", level: "base", position_mm: 0, width_mm: 100
}];
const falseIdScene = Freeform.sceneFromRecipe(falseIdRecipe);
assert.equal(falseIdScene.runs[0].id, "false",
  "an explicit false run id must not silently become the positional fallback id");
assert.equal(falseIdScene.open_regions[0].run_id, "false");
const joinedReservedRecipe = JSON.parse(JSON.stringify(reservedRecipe));
joinedReservedRecipe.joins = [{
  id: "J1", type: "inside_corner", run_ids: ["A", "P"],
  run_ends: { A: "start", P: "end" },
  levels: { base: { takeoff_mm: { A: 300, P: 0 } } }
}];
assert.equal(Freeform.sceneFromRecipe(joinedReservedRecipe).runs[0].start_clearance_mm, 300,
  "a larger structural join takeoff did not promote the source reservation");
const malformedJoinRecipe = JSON.parse(JSON.stringify(recipe));
malformedJoinRecipe.joins = [null];
assert.throws(() => Freeform.sceneFromRecipe(malformedJoinRecipe),
  /join 1 must be an object/,
  "a malformed source join must not reach takeoff or collision code");
const incompleteJoinRecipe = JSON.parse(JSON.stringify(recipe));
incompleteJoinRecipe.joins = [{
  id: "J1", type: "inside_corner", run_ids: ["A", "P"],
  run_ends: { A: "end", P: "start" }, levels: { base: {} }
}];
assert.throws(() => Freeform.sceneFromRecipe(incompleteJoinRecipe),
  /missing takeoff_mm/,
  "a source join without takeoffs must not be previewed as a valid corner");
const malformedOpenRegionRecipe = JSON.parse(JSON.stringify(recipe));
malformedOpenRegionRecipe.open_regions = [{
  run_id: "A", level: "base", position_mm: " ", width_mm: 600
}];
assert.throws(() => Freeform.sceneFromRecipe(malformedOpenRegionRecipe),
  /unsafe position/,
  "a malformed open-region position must not be coerced to zero");
assert.equal(Freeform.count({ placements: [{ front: "open" }] }), 0,
  "a non-manufacturing open-space record must not enable Generate");
const malformedProjection = Freeform.project(
  { origin_mm: [0, 0], direction: [1, 0], room_facing_normal: [0, "bad"] },
  [0, 1]
);
assert.equal(malformedProjection.along, 0);
assert.equal(malformedProjection.across, 1,
  "a malformed normal must fall back to the default room-facing direction");

const pickedRecipe = JSON.parse(JSON.stringify(recipe));
pickedRecipe.room_input = {
  mode: "picked_run_edges", room_side_confirmed: false,
  source_run_ids: ["picked-A"]
};
pickedRecipe.provenance = {
  layout_preferences: { fridge_side: "left" }
};
const pickedScene = Freeform.sceneFromRecipe(pickedRecipe);
assert.equal(JSON.stringify(pickedScene.room_input), JSON.stringify(pickedRecipe.room_input));
assert.equal(pickedScene.provenance.layout_preferences.fridge_side, "left");
assert.equal(pickedScene.provenance.scene_mode, "freeform");
const inferredNormalRecipe = JSON.parse(JSON.stringify(recipe));
inferredNormalRecipe.runs[0].room_facing_normal_status = "inferred";
assert.equal(Freeform.sceneFromRecipe(inferredNormalRecipe).runs[0]
  .room_facing_normal_status, "inferred",
  "Free Design conversion discarded an explicit inferred-normal audit status");
const unknownNormalStatusRecipe = JSON.parse(JSON.stringify(recipe));
unknownNormalStatusRecipe.runs[0].room_facing_normal_status = "probably";
assert.throws(() => Freeform.sceneFromRecipe(unknownNormalStatusRecipe),
  /unknown room-facing-normal status/,
  "Free Design conversion accepted an unknown room-facing-normal status");

const defaultL = Freeform.reshape(scene, "l", { back: 3000 });
assert.equal(defaultL.runs.find((run) => run.id === "B").clear_length_mm, 2600);
assert.equal(defaultL.runs.find((run) => run.id === "B").start_clearance_mm, 619,
  "the perpendicular L run must begin after the occupied corner square");
assert.deepEqual(JSON.parse(JSON.stringify(defaultL.joins[0].run_ends)),
  { A: "end", B: "start" });
const defaultG = Freeform.reshape(scene, "g", { back: 3000 });
assert.equal(defaultG.runs.find((run) => run.id === "A").clear_length_mm, 2600);
assert.equal(defaultG.runs.find((run) => run.id === "C").clear_length_mm, 2600);
assert.equal(defaultG.runs.find((run) => run.id === "D").clear_length_mm, 1000);
assert.equal(defaultG.runs.find((run) => run.id === "B").start_clearance_mm, 619);
assert.equal(defaultG.runs.find((run) => run.id === "B").end_clearance_mm, 619);
assert.deepEqual(JSON.parse(JSON.stringify(defaultG.joins.find((join) => join.id === "P1").run_ends)),
  { C: "start", D: "end" },
  "the G peninsula must expose its start and attach its end to the right arm");
const defaultU = Freeform.reshape(scene, "u", { back: 3200, leg: 2500, right: 2700 });
assert.equal(defaultU.shape, "u");
assert.deepEqual(Array.from(defaultU.runs).map((run) => run.clear_length_mm),
  [2500, 3200, 2700]);
assert.deepEqual([
  defaultU.runs.find((run) => run.id === "B").start_clearance_mm,
  defaultU.runs.find((run) => run.id === "B").end_clearance_mm
], [619, 619], "the U back run must clear both occupied corner squares");
const defaultGalley = Freeform.reshape(scene, "galley", { back: 3400, leg: 3100 });
assert.equal(defaultGalley.shape, "galley");
assert.deepEqual(Array.from(defaultGalley.runs).map((run) => run.clear_length_mm),
  [3400, 3100]);
defaultU.runs.concat(defaultGalley.runs).forEach((run) => {
  const cross = run.room_facing_normal[0] * run.direction[1] -
    run.room_facing_normal[1] * run.direction[0];
  assert.equal(cross, 1, "reshaped Free Design runs must stay right-handed");
});
const linearRecipe = JSON.parse(JSON.stringify(recipe));
delete linearRecipe.shape;
linearRecipe.display_label = "linear";
assert.equal(Freeform.sceneFromRecipe(linearRecipe).shape, "straight",
  "the legacy linear label must not leave the shape select empty");
const labelledLRecipe = JSON.parse(JSON.stringify(recipe));
delete labelledLRecipe.shape;
labelledLRecipe.display_label = "l";
assert.equal(Freeform.sceneFromRecipe(labelledLRecipe).shape, "l",
  "a legacy recipe label must survive conversion when shape is omitted");
const malformedShapeRecipe = JSON.parse(JSON.stringify(recipe));
malformedShapeRecipe.shape = "octagon";
assert.throws(() => Freeform.sceneFromRecipe(malformedShapeRecipe),
  /Unsupported Free Design shape/,
  "an unknown source shape must not silently become a straight kitchen");
const blankShapeRecipe = JSON.parse(JSON.stringify(recipe));
blankShapeRecipe.shape = " ";
assert.throws(() => Freeform.sceneFromRecipe(blankShapeRecipe),
  /Unsupported Free Design shape/,
  "an explicit blank source shape must not silently use the fallback");
const scaledRunRecipe = JSON.parse(JSON.stringify(recipe));
scaledRunRecipe.runs[0].direction = [2, 0];
scaledRunRecipe.runs[0].room_facing_normal = [0, -3];
const scaledRunScene = Freeform.sceneFromRecipe(scaledRunRecipe);
assert.deepEqual(JSON.parse(JSON.stringify(scaledRunScene.runs[0].direction)), [1, 0],
  "source run directions must be normalized before browser projection");
assert.deepEqual(JSON.parse(JSON.stringify(scaledRunScene.runs[0].room_facing_normal)), [0, -1],
  "source room-facing normals must be normalized before browser projection");
const booleanVectorRecipe = JSON.parse(JSON.stringify(recipe));
booleanVectorRecipe.runs[0].direction = [true, 0];
assert.throws(() => Freeform.sceneFromRecipe(booleanVectorRecipe), /direction must be a nonzero finite vector/,
  "boolean direction coordinates must not be coerced into geometry");
const hexLengthRecipe = JSON.parse(JSON.stringify(recipe));
hexLengthRecipe.runs[0].clear_length_mm = "0x1000";
assert.throws(() => Freeform.sceneFromRecipe(hexLengthRecipe), /must be finite and positive/,
  "hexadecimal run lengths must not bypass the decimal source contract");
const booleanDimensionRecipe = JSON.parse(JSON.stringify(recipe));
booleanDimensionRecipe.build_settings.resolved_dimensions.front_thickness_mm = true;
assert.throws(() => Freeform.sceneFromRecipe(booleanDimensionRecipe), /front_thickness_mm must be numeric/,
  "boolean construction dimensions must not be coerced into millimetres");
const wrongSideRecipe = JSON.parse(JSON.stringify(recipe));
wrongSideRecipe.runs[0].room_facing_normal = [0, 1];
assert.throws(() => Freeform.sceneFromRecipe(wrongSideRecipe),
  /wrong side of the run/,
  "a source normal on the back side must not preview mirrored cabinets");
const unknownRunKindRecipe = JSON.parse(JSON.stringify(recipe));
unknownRunKindRecipe.runs[0].kind = "islandish";
assert.throws(() => Freeform.sceneFromRecipe(unknownRunKindRecipe),
  /unknown kind/,
  "an unknown source run kind must not silently become a wall run");
const malformedRunRecipe = JSON.parse(JSON.stringify(recipe));
malformedRunRecipe.runs[0] = null;
assert.throws(() => Freeform.sceneFromRecipe(malformedRunRecipe),
  /run 1 must be an object/,
  "a non-object source run must be rejected before property access");
const malformedSettingsRecipe = JSON.parse(JSON.stringify(recipe));
malformedSettingsRecipe.build_settings = "legacy-settings";
assert.throws(() => Freeform.sceneFromRecipe(malformedSettingsRecipe),
  /build_settings must be an object/,
  "malformed build settings must not be treated as an empty default");
const malformedBuilderOptionsRecipe = JSON.parse(JSON.stringify(recipe));
malformedBuilderOptionsRecipe.build_settings.builder_options = [];
assert.throws(() => Freeform.sceneFromRecipe(malformedBuilderOptionsRecipe),
  /builder_options must be an object/,
  "malformed builder options must not be treated as an empty default");
const malformedProvenanceRecipe = JSON.parse(JSON.stringify(recipe));
malformedProvenanceRecipe.provenance = "legacy-provenance";
assert.throws(() => Freeform.sceneFromRecipe(malformedProvenanceRecipe),
  /provenance must be an object/,
  "malformed provenance must not be copied into the scene");
const lowWallMountRecipe = JSON.parse(JSON.stringify(recipe));
lowWallMountRecipe.runs[0].levels.wall.mount_height_mm = 1300;
assert.throws(() => Freeform.sceneFromRecipe(lowWallMountRecipe),
  /below the minimum worktop clearance/,
  "wall cabinets below the minimum splashback clearance must not preview as buildable");
const malformedDimensionsRecipe = JSON.parse(JSON.stringify(recipe));
malformedDimensionsRecipe.build_settings.resolved_dimensions.cabinet_depth_mm = " ";
assert.throws(() => Freeform.sceneFromRecipe(malformedDimensionsRecipe),
  /cabinet_depth_mm must be numeric/,
  "an explicit blank construction dimension must not silently use a fallback");
const oversizedDimensionsRecipe = JSON.parse(JSON.stringify(recipe));
oversizedDimensionsRecipe.build_settings.resolved_dimensions.base_height_mm = 60001;
assert.throws(() => Freeform.sceneFromRecipe(oversizedDimensionsRecipe),
  /base_height_mm is outside the safe dimensions/,
  "an oversized construction dimension must not reach guide generation");
assert.equal(Freeform.MAX_RUN_LENGTH_MM, 60000);
assert.equal(Freeform.MAX_OPEN_REGIONS, 2000);
assert.equal(Freeform.reshape(scene, "straight", { back: 60001 }), null,
  "an unsafe shape length must be rejected before guide generation");
assert.equal(Freeform.reshape(scene, "l", { back: 3000, leg: 600 }), null,
  "an L leg shorter than its structural corner clearance must be rejected");
assert.equal(Freeform.reshape(scene, "u", { back: 1200, leg: 2600, right: 2600 }), null,
  "a U back shorter than its two structural corner clearances must be rejected");
assert.throws(() => Freeform.makeGuides({
  build_settings: scene.build_settings,
  runs: [{ id: "bomb", kind: "wall", clear_length_mm: 1e308 }]
}), /unsafe run extent/);
assert.throws(() => Freeform.makeGuides({
  build_settings: scene.build_settings,
  runs: [{ id: "blocked", kind: "wall", clear_length_mm: 1000,
    start_clearance_mm: 600, end_clearance_mm: 500 }]
}), /unsafe run extent/,
"guide generation must not hide a run consumed by contradictory clearances");

const narrow = Freeform.insert(scene, Freeform.placementFromCard(scene, {
  category: "Base", front: "door", wmm: 400, name: "Base 400"
}, "F-narrow"), "A", 0);
assert.ok(narrow);
const legacyWallCard = Freeform.placementFromCard(scene, {
  category: "Corner", wall: "true", front: "door",
  wmm: 600, hmm: 800, dmm: 389, name: "Legacy wall corner"
}, "F-legacy-wall");
assert.equal(legacyWallCard.level, "wall",
  "a legacy string wall flag must keep the placement in the wall band");
const legacyBaseCard = Freeform.placementFromCard(scene, {
  category: "Corner", wall: "false", front: "door",
  wmm: 600, hmm: 800, dmm: 619, name: "Legacy base corner"
}, "F-legacy-base");
assert.equal(legacyBaseCard.level, "base",
  "a legacy string false wall flag must not move a base placement upward");
const fragments = Freeform.guideFragments(narrow);
const baseFragments = fragments.filter((guide) => guide.level === "base");
const remainder = baseFragments.find((guide) =>
  guide.position_mm === 400 && guide.width_mm === 200
);
assert.ok(remainder);
assert.equal(remainder.guide_role, "remainder");
assert.equal(remainder.recommended_kind, "filler");
assert.match(remainder.id, /^[A-Z]+\d+$/);
assert.ok(baseFragments.some((guide) =>
  guide.position_mm === 600 && guide.width_mm === 600 && guide.guide_role === "standard"
));
const staleGuideScene = Freeform.clone(narrow);
staleGuideScene.guides = [{ id: "stale", run_id: "A", level: "base",
  position_mm: 0, width_mm: 600 }];
assert.ok(Freeform.guideFragments(staleGuideScene).some((guide) => guide.id !== "stale"),
  "stale imported guide records must not control Free Design recommendations");
assert.ok(!Freeform.guideFragments(staleGuideScene).some((guide) => guide.id === "stale"),
  "stale imported guide ids must be discarded");

const dismissed = Freeform.clone(narrow);
dismissed.open_regions = [{
  run_id: "A", level: "base", position_mm: 400, width_mm: 200,
  source_guide_id: remainder.source_guide_id
}];
const dismissedFragments = Freeform.guideFragments(dismissed).filter((guide) => guide.level === "base");
assert.ok(!dismissedFragments.some((guide) =>
  guide.position_mm === 400 && guide.width_mm === 200
), "a dismissed recommendation remains genuinely open and unmanufactured");
assert.ok(dismissedFragments.some((guide) =>
  guide.position_mm === 600 && guide.width_mm === 600
), "dismissing one fragment does not hide later recommendations");

const broadDismissal = Freeform.clone(scene);
broadDismissal.open_regions = [{
  run_id: "A", level: "base", position_mm: 0, width_mm: 1200,
  source_guide_id: "Z1"
}];
const insertedIntoDismissal = Freeform.insert(
  broadDismissal,
  Freeform.placementFromCard(broadDismissal, {
    category: "Base", front: "door", wmm: 400, name: "Base 400"
  }, "F-dismissal"),
  "A", 400
);
assert.ok(insertedIntoDismissal);
assert.equal(JSON.stringify(insertedIntoDismissal.open_regions.map((region) => [
  region.position_mm, region.width_mm
])), JSON.stringify([[0, 400], [800, 400]]),
"placing a cabinet did not split the stale dismissed region around it");

const splitScene = Freeform.insert(narrow, Freeform.placementFromCard(narrow, {
  category: "Base", front: "door", wmm: 200, name: "Base 200"
}, "F-split"), "A", 400);
assert.ok(splitScene);
const wallGuide = splitScene.guides.find((guide) =>
  guide.level === "wall" && guide.position_mm === 0 && guide.width_mm === 600
);
assert.ok(wallGuide);
assert.equal(JSON.stringify(Freeform.baseMatchSegments(splitScene, wallGuide)), JSON.stringify([
  { position_mm: 0, width_mm: 400 },
  { position_mm: 400, width_mm: 200 }
]));

const shortRecipe = JSON.parse(JSON.stringify(recipe));
shortRecipe.build_settings.resolved_dimensions.wall_cabinet_height_mm = 600;
const shortScene = Freeform.sceneFromRecipe(shortRecipe);
assert.equal(shortScene.guides.find((guide) => guide.level === "wall").height_mm, 800);

const cabinet = Freeform.placementFromCard(scene, {
  category: "Base", front: "door", wmm: 600, name: "Base 600"
}, "F1");
assert.match(Freeform.placementContractError(
  Object.assign({}, cabinet, { width_mm: 55 }), scene
), /too narrow for its two carcass sides/);
assert.match(Freeform.placementContractError(
  Object.assign({}, cabinet, { height_mm: 135 }), scene
), /too little carcass body height/);
assert.match(Freeform.placementContractError(
  Object.assign({}, cabinet, { depth_mm: 54 }), scene
), /too little carcass depth behind its front/);
assert.match(Freeform.placementContractError(
  Object.assign({}, cabinet, { width_mm: 0 }), scene
), /finite positive dimensions/);
assert.match(Freeform.placementContractError(
  Object.assign({}, cabinet, { height_mm: NaN }), scene
), /finite positive dimensions/);
assert.match(Freeform.placementContractError(
  Object.assign({}, cabinet, { depth_mm: Infinity }), scene
), /finite positive dimensions/);
assert.match(Freeform.placementContractError(
  Object.assign({}, cabinet, { width_mm: true }), scene
), /finite positive dimensions/);
assert.match(Freeform.placementContractError(
  Object.assign({}, cabinet, { height_mm: "0x400" }), scene
), /finite positive dimensions/);
assert.match(Freeform.placementContractError(
  Object.assign({}, cabinet, { open: " " }), scene
), /open amount/);
assert.match(Freeform.placementContractError(
  Object.assign({}, cabinet, { shelves: 7 }), scene
), /unsupported shelf count/);
assert.match(Freeform.placementContractError(
  Object.assign({}, cabinet, { drawers: " " }), scene
), /unsupported drawer count/);
assert.match(Freeform.placementContractError(
  Object.assign({}, cabinet, { front: "drawers", drawers: 0, shelves: 0 }), scene
), /needs at least one drawer/);
assert.match(Freeform.placementContractError(
  Object.assign({}, cabinet, { front: "drawers", drawers: 9, shelves: 0 }), scene
), /unsupported drawer count/);
assert.match(Freeform.placementContractError(
  Object.assign({}, cabinet, {
    front: "drawers", height_mm: 136, drawers: 3, shelves: 0
  }), scene
), /too little height for its drawer-front count/);
assert.match(Freeform.placementContractError({
  id: "RF-counts", run_id: "A", level: "tall", kind: "refrigeration",
  front: "fridge_freezer", width_mm: 600, height_mm: 2080, depth_mm: 619,
  drawers: 1, shelves: 1, occupies_levels: ["base", "wall"]
}, scene), /storage counts that do not match its fixed product/);
const savedDoor = Freeform.placementFromCard(scene, {
  category: "Base", front: "door", wmm: 600, shelves: 4,
  hinge: "left", doors: "auto",
  opts: { shelves: 0, hinge: "right", doors: "double", open: 65 }
}, "F-saved");
assert.equal(savedDoor.shelves, 0);
assert.equal(savedDoor.hinge, "right");
assert.equal(savedDoor.doors, "double");
assert.equal(savedDoor.open, 65);
const fractionalShelves = Freeform.placementFromCard(scene, {
  category: "Base", front: "door", wmm: 600, shelves: 1.5,
  name: "Fractional shelves"
}, "F-fractional-shelves");
assert.equal(fractionalShelves.shelves, 1.5,
  "the browser must not round a fractional shelf count before validation");
assert.match(Freeform.placementContractError(fractionalShelves, scene),
  /unsupported shelf count/);

const savedCooktop = Freeform.placementFromCard(scene, {
  category: "Base", front: "door", wmm: 600,
  opts: {
    cooktop_model: {
      id: "generic_gas_hob_600", version: 1, source: "module_override"
    }
  }
}, "F-cooktop");
assert.deepEqual(JSON.parse(JSON.stringify(savedCooktop.cooktop_model)), {
  id: "generic_gas_hob_600", version: 1, source: "module_override"
});
assert.equal(Freeform.placementContractError(savedCooktop, scene), "");
const incompatibleCooktop = Freeform.placementFromCard(scene, {
  category: "Base", front: "door", wmm: 400,
  opts: { cooktop_model: { id: "generic_gas_hob_600", version: 1 } }
}, "F-narrow-cooktop");
assert.equal(incompatibleCooktop.cooktop_model, undefined,
  "an incompatible saved-card cooktop survived placement");

const savedQuartzSink = Freeform.placementFromCard(scene, {
  category: "Base", front: "door", wmm: 800,
  opts: { sink: true, sink_model: "quartz_double_760" }
}, "F-sink");
assert.equal(savedQuartzSink.kind, "sink");
assert.equal(savedQuartzSink.fixture_model.id, "quartz_double_760");
assert.equal(savedQuartzSink.fixture_model.source, "module_override");
const legacyQuartzSink = Freeform.placementFromCard(scene, {
  category: "Base", front: "door", wmm: 800,
  opts: { sink: true, sink_model: "quartz_double_926" }
}, "F-legacy-sink");
assert.equal(legacyQuartzSink.fixture_model.id, "quartz_double_760");
const narrowApronSink = JSON.parse(JSON.stringify(savedQuartzSink));
narrowApronSink.fixture_model = { id: "apron_ceramic", version: 1 };
narrowApronSink.width_mm = 599;
assert.match(Freeform.placementContractError(narrowApronSink, scene), /too narrow/,
  "the browser contract accepted an apron sink in a sub-600 mm cabinet");
const shallowApronSink = JSON.parse(JSON.stringify(narrowApronSink));
shallowApronSink.width_mm = 600;
shallowApronSink.depth_mm = 569;
assert.match(Freeform.placementContractError(shallowApronSink, scene), /too shallow/,
  "the browser contract accepted a fitted sink in a shallow cabinet");
const globalQuartzScene = JSON.parse(JSON.stringify(scene));
globalQuartzScene.build_settings.builder_options = {
  sink_model: "quartz_double_760"
};
const implicitSink = JSON.parse(JSON.stringify(shallowApronSink));
implicitSink.depth_mm = 619;
delete implicitSink.fixture_model;
assert.match(Freeform.placementContractError(implicitSink, globalQuartzScene), /too narrow/,
  "a recipe-wide quartz model was ignored when the sink had no local reference");
implicitSink.fixture_model = {
  id: "apron_ceramic", version: 1, source: "module_override"
};
assert.equal(Freeform.placementContractError(implicitSink, globalQuartzScene), "",
  "a deliberate module-local apron sink did not override the recipe default");
const barFridge = Freeform.placementFromCard(scene, {
  category: "Wall", front: "under_counter_fridge", wmm: 400,
  hmm: 700, dmm: 500, drawers: 4, shelves: 5, hinge: "left",
  open: 60, opts: {
    left_side_panel: "cover", right_side_panel: "end", upstand: true
  }
}, "BF1");
assert.equal(barFridge.level, "base");
assert.equal(barFridge.kind, "refrigeration");
assert.equal(barFridge.width_mm, 600);
assert.equal(barFridge.height_mm, 820);
assert.equal(barFridge.depth_mm, 599);
assert.equal(barFridge.drawers, 0);
assert.equal(barFridge.shelves, 0);
assert.equal(barFridge.hinge, "left");
assert.equal(barFridge.open, 60);
assert.ok(!barFridge.finishing_parts);
assert.ok(!barFridge.occupies_levels);
const inserted = Freeform.insert(scene, cabinet, "A", 100);
assert.ok(inserted);
assert.equal(inserted.placements[0].position_mm, 100);

const wallCabinet = Freeform.placementFromCard(scene, {
  category: "Wall", front: "door", wmm: 600, hmm: 800, dmm: 389,
  name: "Wall 600"
}, "W1");
const blindCabinet = Freeform.placementFromCard(scene, {
  category: "Base", front: "blind", wmm: 1270, hmm: 880, dmm: 619,
  name: "Blind corner"
}, "BC1");
assert.equal(blindCabinet.kind, "blind_corner",
  "a blind catalog card must not enter Free Design as ordinary storage");
assert.equal(Freeform.placementContractError(blindCabinet, scene), "");
assert.match(Freeform.placementContractError(
  Object.assign({}, blindCabinet, { kind: "storage" }), scene
), /without the blind-corner kind/);
assert.match(Freeform.placementContractError(
  Object.assign({}, blindCabinet, { front: "door" }), scene
), /without the blind front/);
assert.match(Freeform.placementContractError(
  Object.assign({}, blindCabinet, { width_mm: 868 }), scene
), /too narrow/);
assert.match(Freeform.placementContractError(
  Object.assign({}, cabinet, { kind: "filler", front: "door" }), scene
), /filler slot with a non-filler front/);
assert.match(Freeform.placementContractError(
  Object.assign({}, cabinet, { kind: "storage", front: "open" }), scene
), /without the filler kind/);
assert.match(Freeform.placementContractError(
  Object.assign({}, cabinet, { kind: "plinth", front: "door" }), scene
), /without the plinth-panel front/);
assert.match(Freeform.placementContractError(
  Object.assign({}, wallCabinet, { kind: "open_shelf", front: "door" }), scene
), /open-shelf accessory with the wrong front/);

const pantryCabinet = Freeform.placementFromCard(scene, {
  category: "Tall", front: "pantry", wmm: 400, hmm: 2080, dmm: 619,
  name: "Tall pantry"
}, "P1");
assert.deepEqual([pantryCabinet.kind, pantryCabinet.level], ["storage", "tall"]);
assert.equal(Freeform.placementContractError(pantryCabinet, scene), "");
assert.match(Freeform.placementContractError(
  Object.assign({}, pantryCabinet, { level: "base", occupies_levels: [] }), scene
), /only as tall storage/);
assert.match(Freeform.placementContractError(
  Object.assign({}, pantryCabinet, { height_mm: 979 }), scene
), /900 mm of carcass body height/);
const normalBaseAndWall = Freeform.insert(
  Freeform.insert(scene, Object.assign({}, cabinet, { id: "B-normal" }), "A", 0),
  wallCabinet, "A", 0
);
assert.ok(normalBaseAndWall,
  "a normally mounted wall cabinet should remain valid above a base cabinet");
const tallCustomBase = Object.assign({}, cabinet, {
  id: "B-too-tall", height_mm: 1600
});
const tallBaseScene = Freeform.insert(scene, tallCustomBase, "A", 0);
assert.ok(tallBaseScene);
assert.equal(Freeform.insert(tallBaseScene,
  Object.assign({}, wallCabinet, { id: "W-overlap" }), "A", 0), null,
"a wall cabinet was allowed to pass through a tall custom base cabinet");
const upstandBase = Object.assign({}, cabinet, {
  id: "B-upstand", finishing_parts: {
    left_side: "none", right_side: "none", panel_thickness_mm: 19,
    upstand: true, upstand_height_mm: 600, upstand_thickness_mm: 20
  }
});
const upstandScene = Freeform.insert(scene, upstandBase, "A", 0);
assert.ok(upstandScene);
assert.equal(Freeform.insert(upstandScene,
  Object.assign({}, wallCabinet, { id: "W-upstand-overlap" }), "A", 0), null,
"a tall rear upstand was allowed to pass through a wall cabinet");

const clearedRunScene = Freeform.clone(scene);
clearedRunScene.runs[0].start_clearance_mm = 250;
assert.equal(Freeform.insert(clearedRunScene,
  Object.assign({}, cabinet, { id: "F-before-start" }), "A", 100), null,
"a placement must not enter a run's structural start clearance");
const afterClearance = Freeform.insert(clearedRunScene,
  Object.assign({}, cabinet, { id: "F-after-start" }), "A", 250);
assert.ok(afterClearance);
assert.equal(Freeform.move(afterClearance, "F-after-start", "A", 100, true), null,
  "an exact move must not bypass the structural start clearance");

const oddClearanceScene = Freeform.clone(scene);
oddClearanceScene.runs[0].start_clearance_mm = 610;
oddClearanceScene.guides = Freeform.makeGuides(oddClearanceScene);
const firstOddGuide = oddClearanceScene.guides.find((guide) => guide.level === "base");
assert.equal(firstOddGuide.position_mm, 625,
  "a recommendation must use the same upward-safe 25 mm grid as insertion");
assert.ok(Freeform.insert(oddClearanceScene,
  Object.assign({}, cabinet, { id: "F-odd-clearance" }), "A", firstOddGuide.position_mm),
"the first visible recommendation after an odd structural clearance must be placeable");

const openCabinet = Freeform.placementFromCard(scene, {
  category: "Wall", front: "open_shelf",
  wmm: 600, hmm: 800, dmm: 389, shelves: 4, name: "Open wall cabinet"
}, "OW1");
assert.deepEqual(
  [openCabinet.kind, openCabinet.level, openCabinet.width_mm,
    openCabinet.height_mm, openCabinet.depth_mm, openCabinet.shelves],
  ["storage", "wall", 600, 800, 389, 4]
);

const displayShelf = Freeform.placementFromCard(scene, {
  category: "Accessories", front: "open_shelf",
  wmm: 600, hmm: 300, dmm: 38, shelves: 4, name: "Display shelf"
}, "OS1");
assert.deepEqual(
  [displayShelf.kind, displayShelf.level, displayShelf.width_mm,
    displayShelf.height_mm, displayShelf.depth_mm, displayShelf.shelves],
  ["open_shelf", "wall", 600, 300, 38, 0]
);

const replacement = Freeform.replace(inserted, "F1", Freeform.placementFromCard(scene, {
  category: "Base", front: "drawers", wmm: 500, name: "Replacement Base 500"
}, "replacement-id"));
assert.ok(replacement);
assert.equal(replacement.placements.length, 1);
assert.equal(replacement.placements[0].id, "F1");
assert.equal(replacement.placements[0].run_id, "A");
assert.equal(replacement.placements[0].position_mm, 100);
assert.equal(replacement.placements[0].width_mm, 500);

const finishedCabinet = Freeform.placementFromCard(scene, {
  category: "Base", front: "door", wmm: 600, name: "Finished Base 600",
  opts: {
    left_side_panel: "end", right_side_panel: "cover",
    finish_panel_thickness: 21, upstand: true,
    upstand_height: 125, upstand_thickness: 18
  }
}, "FF1");
assert.deepEqual(JSON.parse(JSON.stringify(finishedCabinet.finishing_parts)), {
  left_side: "end", right_side: "cover", panel_thickness_mm: 21,
  upstand: true, upstand_height_mm: 125, upstand_thickness_mm: 18
});

const dishwasher = Freeform.placementFromCard(scene, {
  category: "Base", front: "built_in_dishwasher_598",
  wmm: 600, hmm: 880, dmm: 619, name: "Integrated dishwasher"
}, "DW1");
assert.equal(dishwasher.level, "base");
assert.equal(dishwasher.kind, "dishwasher");
assert.equal(dishwasher.front, "built_in_dishwasher_598");
assert.equal(dishwasher.width_mm, 600);
assert.equal(dishwasher.shelves, 0);
assert.equal(dishwasher.appliance_model.id, "generic_dishwasher_598");

const wastePullout = Freeform.placementFromCard(scene, {
  category: "Base", front: "pullout_waste_sorting_600",
  wmm: 600, hmm: 880, dmm: 619, name: "Waste sorting"
}, "W1");
assert.equal(wastePullout.level, "base");
assert.equal(wastePullout.kind, "waste");
assert.equal(wastePullout.width_mm, 600);
assert.equal(wastePullout.drawers, 2);
assert.equal(wastePullout.shelves, 0);
assert.equal(wastePullout.waste_model.id, "generic_waste_sorting_40l");

const underSinkWaste = Freeform.placementFromCard(scene, {
  category: "Base", front: "under_sink_waste_sorting_600",
  wmm: 600, hmm: 880, dmm: 619, name: "Under-sink waste"
}, "W2");
assert.equal(underSinkWaste.level, "base");
assert.equal(underSinkWaste.kind, "sink");
assert.equal(underSinkWaste.width_mm, 600);
assert.equal(underSinkWaste.drawers, 1);
assert.equal(underSinkWaste.shelves, 0);
assert.equal(underSinkWaste.fixture_model.id, "apron_ceramic");
assert.equal(underSinkWaste.waste_model.id,
  "generic_under_sink_waste_20l");

const standardOven = Freeform.placementFromCard(scene, {
  category: "Base", front: "oven_housing",
  wmm: 600, hmm: 880, dmm: 619, name: "Built-in oven"
}, "OV1");
assert.equal(standardOven.kind, "oven");
assert.equal(standardOven.front, "oven_housing");
assert.equal(standardOven.appliance_model.id, "generic_oven_600");

const combiOven = Freeform.placementFromCard(scene, {
  category: "Tall", front: "oven_housing", appliance_model: "built_in_combi_microwave_595",
  wmm: 600, hmm: 2100, dmm: 619, name: "Combi microwave housing"
}, "OV2");
assert.equal(combiOven.kind, "oven");
assert.equal(combiOven.level, "tall");
assert.equal(combiOven.appliance_model.id, "built_in_combi_microwave_595");
const oversizedCombiHost = JSON.parse(JSON.stringify(combiOven));
oversizedCombiHost.width_mm = 700;
assert.match(Freeform.placementContractError(oversizedCombiHost, scene),
  /exactly 600 mm wide/,
  "the browser product contract missed the combi microwave's exact host width");
assert.equal(Freeform.insert(scene, oversizedCombiHost, "A", 0), null,
  "a Free Design primitive accepted an invalid combi-microwave host");
const shallowStandardOven = JSON.parse(JSON.stringify(standardOven));
shallowStandardOven.depth_mm = 569;
assert.match(Freeform.placementContractError(shallowStandardOven, scene),
  /too shallow/,
  "the browser product contract missed the standard oven's host depth");
assert.equal(Freeform.insert(scene, shallowStandardOven, "A", 0), null,
  "a Free Design primitive accepted a shallow standard-oven host");
const wrongDishwasherHost = JSON.parse(JSON.stringify(standardOven));
wrongDishwasherHost.kind = "dishwasher";
wrongDishwasherHost.front = "door";
wrongDishwasherHost.appliance_model = { id: "generic_dishwasher_598", version: 1 };
assert.match(Freeform.placementContractError(wrongDishwasherHost, scene),
  /integrated-dishwasher host/,
  "the browser product contract allowed a dishwasher reference on a plain door");

const integratedFridge = {
  id: "IR1", run_id: "A", level: "tall", kind: "refrigeration",
  front: "fridge_freezer", position_mm: 0,
  width_mm: 600, height_mm: 2080, depth_mm: 619,
  drawers: 0, shelves: 0,
  appliance_model: { id: "integrated_fridge_freezer_540", version: 1 }
};
assert.equal(Freeform.placementContractError(integratedFridge, scene), "");
const fridgeFromCard = Freeform.placementFromCard(scene, {
  category: "Tall", front: "fridge_freezer",
  wmm: 600, hmm: 2080, dmm: 619, name: "Integrated refrigerator"
}, "IR-card");
assert.equal(fridgeFromCard.appliance_model.id, "integrated_fridge_freezer_540",
  "a catalog refrigerator must retain the exact model used by the builder");
const implicitFridge = JSON.parse(JSON.stringify(integratedFridge));
delete implicitFridge.appliance_model;
assert.equal(Freeform.placementContractError(implicitFridge, scene), "",
  "a legacy refrigerator without a model reference bypassed its implicit product contract");
const malformedFixedFridge = JSON.parse(JSON.stringify(fridgeFromCard));
malformedFixedFridge.front = "freestanding_fridge_836";
malformedFixedFridge.kind = "refrigeration";
malformedFixedFridge.level = "tall";
malformedFixedFridge.width_mm = 936;
malformedFixedFridge.height_mm = 1781;
malformedFixedFridge.depth_mm = 700;
assert.match(Freeform.placementContractError(malformedFixedFridge, scene),
  /fixed freestanding_fridge_836 envelope/,
  "the browser contract accepted a hand-edited fixed-fridge envelope");
const malformedFixedCooker = Freeform.placementFromCard(scene, {
  category: "Accessories", front: "freestanding_cooker_600",
  wmm: 600, hmm: 900, dmm: 600
}, "FC1");
malformedFixedCooker.depth_mm = 619;
assert.match(Freeform.placementContractError(malformedFixedCooker, scene),
  /fixed freestanding_cooker_600 envelope/,
  "the browser contract accepted a hand-edited fixed-cooker envelope");
const tallPlinthScene = JSON.parse(JSON.stringify(scene));
tallPlinthScene.build_settings.resolved_dimensions.plinth_height_mm = 207;
assert.match(Freeform.placementContractError(integratedFridge, tallPlinthScene),
  /clear cavity height/,
  "the browser contract ignored the refrigerator cavity above a tall plinth");
const thickFrontScene = JSON.parse(JSON.stringify(scene));
thickFrontScene.build_settings.resolved_dimensions.front_thickness_mm = 30;
assert.match(Freeform.placementContractError(integratedFridge, thickFrontScene),
  /carcass depth/,
  "the browser contract ignored refrigerator frame depth after a thick front");
const thickCarcassScene = JSON.parse(JSON.stringify(scene));
thickCarcassScene.build_settings.resolved_dimensions.carcass_thickness_mm = 30;
assert.match(Freeform.placementContractError(integratedFridge, thickCarcassScene),
  /side clearance/,
  "the browser contract ignored refrigerator clearance after thick side panels");
const narrowShelfScene = JSON.parse(JSON.stringify(scene));
narrowShelfScene.build_settings.resolved_dimensions.carcass_thickness_mm = 25;
assert.match(Freeform.placementContractError(integratedFridge, narrowShelfScene),
  /ventilated refrigerator shelf/,
  "the browser contract ignored the refrigerator support-shelf width");
const lowPlinthScene = JSON.parse(JSON.stringify(scene));
lowPlinthScene.build_settings.resolved_dimensions.plinth_height_mm = 64;
assert.match(Freeform.placementContractError(integratedFridge, lowPlinthScene),
  /intake grille/,
  "a solid plinth without enough intake height was accepted");
lowPlinthScene.build_settings.builder_options = { base: "legs" };
assert.equal(Freeform.placementContractError(integratedFridge, lowPlinthScene), "",
  "an open leg base was incorrectly treated as a blocked refrigerator plinth");

const implicitWideOven = JSON.parse(JSON.stringify(standardOven));
delete implicitWideOven.appliance_model;
implicitWideOven.width_mm = 605;
assert.match(Freeform.placementContractError(implicitWideOven, scene),
  /exactly 600 mm wide/,
  "a legacy oven without a model reference bypassed its real host width");
const tightOvenScene = JSON.parse(JSON.stringify(scene));
tightOvenScene.build_settings.resolved_dimensions.carcass_thickness_mm = 22;
assert.match(Freeform.placementContractError(standardOven, tightOvenScene),
  /clear internal width/,
  "configured oven side thickness was not included in the clear opening");
const deepFrontOvenScene = JSON.parse(JSON.stringify(scene));
deepFrontOvenScene.build_settings.resolved_dimensions.front_thickness_mm = 30;
const shallowFrameOven = JSON.parse(JSON.stringify(standardOven));
shallowFrameOven.depth_mm = 599;
assert.match(Freeform.placementContractError(shallowFrameOven, deepFrontOvenScene),
  /carcass depth/,
  "configured front thickness was not included in the oven frame depth");

const deepHoodScene = JSON.parse(JSON.stringify(scene));
deepHoodScene.build_settings.resolved_dimensions.front_thickness_mm = 30;
deepHoodScene.build_settings.builder_options = { back_thickness: 20 };
const implicitHood = {
  id: "H-contract", run_id: "A", level: "wall", kind: "storage",
  front: "hood_wall_low", position_mm: 0,
  width_mm: 600, height_mm: 800, depth_mm: 389,
  drawers: 0, shelves: 0
};
assert.match(Freeform.placementContractError(implicitHood, deepHoodScene),
  /clear internal depth/,
  "a legacy integrated hood ignored configured front and back thickness");

const thickWasteScene = JSON.parse(JSON.stringify(scene));
thickWasteScene.build_settings.resolved_dimensions.carcass_thickness_mm = 26;
assert.match(Freeform.placementContractError(wastePullout, thickWasteScene),
  /clear internal width/,
  "the waste carrier width ignored configured side thickness");
const tightUnderSinkScene = JSON.parse(JSON.stringify(scene));
tightUnderSinkScene.build_settings.resolved_dimensions.front_thickness_mm = 30;
tightUnderSinkScene.build_settings.builder_options = { back_thickness: 20 };
const shallowUnderSinkWaste = JSON.parse(JSON.stringify(underSinkWaste));
shallowUnderSinkWaste.depth_mm = 597;
assert.match(Freeform.placementContractError(shallowUnderSinkWaste, tightUnderSinkScene),
  /clear internal depth/,
  "the under-sink waste system ignored configured front and back thickness");

const ovenStack = Freeform.placementFromCard(scene, {
  category: "Tall", front: "oven_micro",
  wmm: 600, hmm: 2100, dmm: 619, name: "Oven and microwave stack"
}, "OV3");
assert.equal(ovenStack.kind, "oven");
assert.equal(ovenStack.appliance_model, undefined,
  "the stacked oven/microwave front keeps its own geometry and has no appliance selector");

const pantryPullout = Freeform.placementFromCard(scene, {
  category: "Tall", front: "pantry_pullout",
  wmm: 400, hmm: 2280, dmm: 619, drawers: 5, shelves: 6,
  name: "Full-height pull-out pantry"
}, "PP1");
assert.equal(pantryPullout.level, "tall");
assert.equal(pantryPullout.kind, "storage");
assert.equal(pantryPullout.front, "pantry_pullout");
assert.equal(pantryPullout.width_mm, 400);
assert.equal(pantryPullout.height_mm, 2280,
  "the chosen pull-out pantry height must survive free-design placement");
assert.equal(pantryPullout.depth_mm, 619);
assert.equal(pantryPullout.drawers, 0);
assert.equal(pantryPullout.shelves, 0);
assert.deepEqual(Array.from(pantryPullout.occupies_levels), ["base", "wall"]);
const shallowPantry = JSON.parse(JSON.stringify(pantryPullout));
shallowPantry.depth_mm = 551;
assert.match(Freeform.placementContractError(shallowPantry, scene),
  /clear internal depth/,
  "the pull-out pantry accepted less depth than its real carrier geometry");
const thickFrontBarScene = JSON.parse(JSON.stringify(scene));
thickFrontBarScene.build_settings.resolved_dimensions.front_thickness_mm = 30;
thickFrontBarScene.build_settings.resolved_dimensions.cabinet_depth_mm = 590;
const configuredBarFridge = Freeform.placementFromCard(thickFrontBarScene, {
  category: "Base", front: "under_counter_fridge",
  wmm: 600, hmm: 880, dmm: 619, name: "Built-in bar fridge"
}, "BF1");
assert.equal(configuredBarFridge.depth_mm, 610,
  "the bar-fridge host did not preserve its 580 mm opening with a thick front");

const extended = Freeform.insert(inserted, Freeform.placementFromCard(scene, {
  category: "Base", front: "door", wmm: 700, name: "Base 700"
}, "F3"), "A", 2500);
assert.ok(extended);
assert.ok(extended.runs[0].clear_length_mm >= 3200);
const lAttachedGrowth = Freeform.insert(defaultL,
  Freeform.placementFromCard(defaultL, {
    category: "Base", front: "door", wmm: 600, name: "Cross-corner base"
  }, "L-cross"), "A", 2800);
assert.equal(lAttachedGrowth, null,
  "a drop must not extend a joined run through its attached corner");
const lFreeEndGrowth = Freeform.insert(defaultL,
  Freeform.placementFromCard(defaultL, {
    category: "Base", front: "door", wmm: 600, name: "Free-terminal base"
  }, "L-free"), "B", 2600);
assert.ok(lFreeEndGrowth,
  "the unjoined end of a Free Design run should retain automatic growth");
assert.equal(lFreeEndGrowth.runs.find((run) => run.id === "B").clear_length_mm, 3200);
const lSafeCorner = Freeform.insert(defaultL,
  Freeform.placementFromCard(defaultL, {
    category: "Base", front: "door", wmm: 600, dmm: 619, name: "Corner owner"
  }, "L-owner"), "A", 2400);
assert.ok(lSafeCorner);
const lSafePair = Freeform.insert(lSafeCorner,
  Freeform.placementFromCard(lSafeCorner, {
    category: "Base", front: "door", wmm: 600, dmm: 619, name: "Corner neighbour"
  }, "L-neighbour"), "B", 625);
assert.ok(lSafePair,
"the first upward-grid position after a standard corner reservation must remain usable");
const panelAtCorner = JSON.parse(JSON.stringify(
  lSafePair.placements.find((entry) => entry.id === "L-neighbour")
));
panelAtCorner.finishing_parts = {
  left_side: "end", right_side: "none", panel_thickness_mm: 19,
  upstand: false, upstand_height_mm: 100, upstand_thickness_mm: 20
};
assert.equal(Freeform.collision(lSafePair, panelAtCorner, panelAtCorner.id), true,
  "a side panel crossing the perpendicular corner cabinet escaped collision");
assert.equal(Freeform.replace(lSafePair, panelAtCorner.id, panelAtCorner), null,
  "a transactional panel edit accepted intersecting manufactured geometry");
const lDeepCorner = Freeform.insert(defaultL,
  Object.assign(Freeform.placementFromCard(defaultL, {
    category: "Base", front: "door", wmm: 600, dmm: 700, name: "Deep corner owner"
  }, "L-deep-owner"), { depth_mm: 700 }), "A", 2400);
assert.ok(lDeepCorner);
assert.equal(Freeform.insert(lDeepCorner,
  Freeform.placementFromCard(lDeepCorner, {
    category: "Base", front: "door", wmm: 600, dmm: 619, name: "Cross-run collision"
  }, "L-deep-neighbour"), "B", 625), null,
"perpendicular runs must reject real cabinet footprints that overlap across a corner");
const wallBlindScene = {
  build_settings: { resolved_dimensions: {
    base_height_mm: 880, cabinet_depth_mm: 619,
    wall_cabinet_depth_mm: 389, wall_mount_height_mm: 1500
  } },
  runs: [
    { id: "A", kind: "wall", clear_length_mm: 3600,
      origin_mm: [0, 0], direction: [1, 0], room_facing_normal: [0, -1],
      levels: { base: { cabinet_depth_mm: 619 }, wall: { mount_height_mm: 1500 } } },
    { id: "B", kind: "wall", clear_length_mm: 2400,
      origin_mm: [3600, 0], direction: [0, 1], room_facing_normal: [1, 0],
      levels: { base: { cabinet_depth_mm: 619 }, wall: { mount_height_mm: 1500 } } }
  ],
  joins: [{
    id: "C1", type: "inside_corner", run_ids: ["A", "B"],
    run_ends: { A: "end", B: "start" },
    levels: {
      base: { takeoff_mm: { A: 0, B: 619 } },
      wall: { solution: "blind_corner", owner_run_id: "A", module_id: "C1W",
        corner_side_mm: 875, corner_projection_mm: 475,
        takeoff_mm: { A: 0, B: 475 } }
    }
  }],
  placements: [
    { id: "C1W", run_id: "A", level: "wall", kind: "blind_corner", front: "blind",
      position_mm: 2725, width_mm: 875, height_mm: 800, depth_mm: 389,
      blind_profile: "wall_blind_corner_875_v2", corner_projection_mm: 475 },
    { id: "BW1", run_id: "B", level: "wall", kind: "storage", front: "door",
      position_mm: 475, width_mm: 230, height_mm: 800, depth_mm: 389 }
  ]
};
assert.equal(Freeform.collision(wallBlindScene, wallBlindScene.placements[0], "C1W"), false,
  "the exact planner-owned wall blind return was treated as a user collision");
const deepWallBlindNeighbor = JSON.parse(JSON.stringify(wallBlindScene));
deepWallBlindNeighbor.placements[1].depth_mm = 476;
assert.equal(Freeform.collision(
  deepWallBlindNeighbor, deepWallBlindNeighbor.placements[0], "C1W"
), true, "a deeper wall cabinet escaped through the structural blind exception");
const undeclaredWallBlind = JSON.parse(JSON.stringify(wallBlindScene));
undeclaredWallBlind.joins[0].levels.wall.module_id = "not-C1W";
assert.equal(Freeform.collision(
  undeclaredWallBlind, undeclaredWallBlind.placements[0], "C1W"
), true, "an undeclared blind cabinet escaped cross-run collision checking");
assert.equal(Freeform.insert(inserted, Freeform.placementFromCard(scene, {
  category: "Base", front: "door", wmm: 700, name: "Unsafe Base"
}, "F-limit"), "A", 59500), null,
"a placement must not grow a run past the Free Design safety limit");
const unsafeEnvelope = Freeform.placementFromCard(scene, {
  category: "Base", front: "door", wmm: 600, name: "Unsafe envelope"
}, "F-envelope");
unsafeEnvelope.height_mm = 60001;
assert.equal(Freeform.insert(scene, unsafeEnvelope, "A", 0), null,
  "a primitive insertion accepted an oversized cabinet height");
unsafeEnvelope.height_mm = 880;
unsafeEnvelope.depth_mm = Infinity;
assert.equal(Freeform.replace(inserted, "F1", unsafeEnvelope), null,
  "a primitive replacement accepted an unsafe cabinet depth");
assert.equal(Freeform.insert(inserted, Freeform.placementFromCard(scene, {
  category: "Base", front: "door", wmm: 600, name: "Unknown run"
}, "F-unknown"), "missing", 0), null,
"a browser insertion must not create a placement on an unknown run");

const edgeTarget = Freeform.target(inserted, [1000, 0],
  Object.assign({}, cabinet, { id: "F-edge" }));
assert.ok(edgeTarget);
assert.equal(edgeTarget.position_mm, 700,
  "a new cabinet should snap to the existing cabinet's right edge");
assert.equal(edgeTarget.collision, false);

const overlapping = Freeform.target(inserted, [400, 0], Object.assign({}, cabinet, { id: "F2" }));
assert.equal(overlapping.collision, true);

const second = Freeform.placementFromCard(scene, {
  category: "Wall", front: "door", wmm: 600, hmm: 720, name: "Wall 600"
}, "F2");
const wallInsert = Freeform.insert(inserted, second, "A", 900);
assert.ok(wallInsert);
assert.equal(wallInsert.placements.length, 2);

const fridge = Freeform.placementFromCard(scene, {
  category: "Accessories", front: "freestanding_fridge_836",
  wmm: 836, hmm: 1780, dmm: 702, name: "Freestanding refrigerator"
}, "RF1");
assert.equal(fridge.level, "tall");
assert.equal(fridge.kind, "refrigeration");
assert.equal(fridge.width_mm, 936);
assert.equal(fridge.height_mm, 1780);
assert.equal(fridge.depth_mm, 702);
assert.deepEqual(Array.from(fridge.occupies_levels), ["base", "wall"]);
assert.match(Freeform.placementContractError(
  Object.assign({}, fridge, { id: "RF-stale-slot", width_mm: 836 }), scene
), /planning slot/);
const topFreezerFridge = Freeform.placementFromCard(scene, {
  category: "Accessories", front: "freestanding_fridge_top_freezer_700",
  wmm: 700, hmm: 1845, dmm: 725, name: "Top-freezer refrigerator"
}, "RF2");
assert.equal(topFreezerFridge.width_mm, 800,
  "the top-freezer card must reserve its 50 mm planning gap on each side");
const withFridge = Freeform.insert(scene, fridge, "A", 0);
const bottomFreezerFridge = Freeform.placementFromCard(scene, {
  category: "Accessories", front: "freestanding_fridge_bottom_freezer_595",
  wmm: 595, hmm: 1900, dmm: 650, name: "Grey glass bottom-freezer refrigerator"
}, "BF1");
assert.equal(bottomFreezerFridge.width_mm, 695);
assert.equal(bottomFreezerFridge.height_mm, 1900);
assert.equal(bottomFreezerFridge.depth_mm, 650);
assert.equal(bottomFreezerFridge.level, "tall");
assert.deepEqual(Array.from(bottomFreezerFridge.occupies_levels), ["base", "wall"]);
assert.match(Freeform.placementContractError(
  Object.assign({}, bottomFreezerFridge, {width_mm: 595}), scene
), /planning slot/);
const withBottomFreezer = Freeform.insert(scene, bottomFreezerFridge, "A", 0);
assert.ok(withBottomFreezer);
assert.equal(Freeform.insert(withBottomFreezer, second, "A", 100), null);
assert.ok(withFridge);
assert.equal(Freeform.insert(withFridge, second, "A", 100), null,
  "the freestanding refrigerator must reserve the wall band too");

const cooker = Freeform.placementFromCard(scene, {
  category: "Accessories", front: "freestanding_cooker_600",
  wmm: 600, hmm: 900, dmm: 600, name: "Freestanding cooker",
  opts: { left_side_panel: "cover", upstand: true }
}, "FC1");
assert.equal(cooker.level, "base");
assert.equal(cooker.kind, "oven");
assert.equal(cooker.width_mm, 600);
assert.equal(cooker.height_mm, 900);
assert.equal(cooker.depth_mm, 600);
assert.equal(cooker.drawers, 0);
assert.equal(cooker.shelves, 0);
assert.equal(cooker.occupies_levels, undefined);
assert.equal(cooker.finishing_parts, undefined,
  "fixed freestanding products cannot inherit cabinet finishing panels");
assert.ok(Freeform.insert(scene, cooker, "A", 0));

const washingMachine = Freeform.placementFromCard(scene, {
  category: "Accessories", front: "freestanding_washing_machine_600",
  wmm: 800, hmm: 2100, dmm: 300, drawers: 4, shelves: 6,
  appliance_model: { id: "generic_dishwasher_598", version: 1 },
  fixture_model: { id: "apron_ceramic", version: 1 },
  opts: { left_side_panel: "cover", upstand: true },
  name: "Freestanding washing machine"
}, "WM1");
assert.equal(washingMachine.level, "base");
assert.equal(washingMachine.kind, "laundry");
assert.equal(washingMachine.front, "freestanding_washing_machine_600");
assert.equal(washingMachine.width_mm, 600);
assert.equal(washingMachine.height_mm, 850);
assert.equal(washingMachine.depth_mm, 659);
assert.equal(washingMachine.drawers, 0);
assert.equal(washingMachine.shelves, 0);
assert.equal(washingMachine.occupies_levels, undefined);
assert.equal(washingMachine.appliance_model, undefined);
assert.equal(washingMachine.fixture_model, undefined);
assert.equal(washingMachine.finishing_parts, undefined,
  "the complete washing machine cannot inherit cabinet finishing panels");
assert.ok(Freeform.insert(scene, washingMachine, "A", 0));

const exteriorHood = Freeform.placementFromCard(scene, {
  category: "Accessories", build_category: "Wall",
  front: "wall_mounted_hood_598",
  wmm: 800, hmm: 900, dmm: 619, drawers: 4, shelves: 6,
  hood_model: "generic_hood_wall_low", name: "Exterior wall hood"
}, "WH1");
assert.equal(exteriorHood.level, "wall");
assert.equal(exteriorHood.kind, "hood");
assert.equal(exteriorHood.front, "wall_mounted_hood_598");
assert.equal(exteriorHood.width_mm, 600);
assert.equal(exteriorHood.height_mm, 630);
assert.equal(exteriorHood.depth_mm, 471);
assert.equal(exteriorHood.drawers, 0);
assert.equal(exteriorHood.shelves, 0);
assert.equal(exteriorHood.hood_model, undefined);
assert.ok(Freeform.insert(scene, exteriorHood, "A", 0));

const displayRows = [
  { type: "door", height: 800, style: "glass", shelves: 2 },
  { type: "door", height: 1200, style: "shaker", shelves: 3 }
];
const display = Freeform.placementFromCard(scene, {
  category: "Tall", front: "display", wmm: 600, hmm: 2080, dmm: 619,
  rows: displayRows, name: "Tall display 2080"
}, "FD1");
assert.equal(display.level, "tall");
assert.equal(display.height_mm, 2080);
assert.deepEqual(JSON.parse(JSON.stringify(display.rows)), displayRows,
  "freeform drops must keep the row layout used by the leaf builder");

const moved = Freeform.move(wallInsert, "F1", "P", 300);
assert.ok(moved);
assert.equal(moved.placements.find((entry) => entry.id === "F1").run_id, "P");

const preciselyMoved = Freeform.move(wallInsert, "F1", "A", 137, true);
assert.ok(preciselyMoved);
assert.equal(preciselyMoved.placements.find((entry) => entry.id === "F1").position_mm, 137,
  "the exact-position editor must not snap a freeform cabinet to the grid");

const removed = Freeform.remove(moved, ["F1", "F2"]);
assert.equal(removed.placements.length, 0);
assert.ok(removed.guides.some((guide) => guide.level === "base" &&
  guide.position_mm === 0 && guide.width_mm === 600),
  "removing cabinets must restore the now-open recommendation guides");

// Browser primitives are also used before a Ruby round trip. Keep malformed
// portable records from throwing inside guide/collision code or entering a
// scene that Ruby would later reject.
const missingId = Object.assign({}, cabinet);
delete missingId.id;
assert.match(Freeform.placementContractError(missingId, scene), /missing its id/);
assert.equal(Freeform.insert(scene, missingId, "A", 0), null);
const malformedOccupancy = Object.assign({}, cabinet, {
  id: "bad-occupancy", occupies_levels: "wall"
});
assert.match(Freeform.placementContractError(malformedOccupancy, scene),
  /malformed occupied-band/);
assert.equal(Freeform.insert(scene, malformedOccupancy, "A", 0), null,
  "malformed occupied-band metadata crashed or entered a scene");
assert.match(Freeform.placementContractError(Object.assign({}, cabinet, {
  id: "unknown-band", occupies_levels: ["ceiling"]
}), scene), /unknown occupied band/);

const legacyTall = JSON.parse(JSON.stringify(pantryCabinet));
legacyTall.id = "legacy-tall";
delete legacyTall.occupies_levels;
const withLegacyTall = Freeform.insert(scene, legacyTall, "A", 0);
assert.ok(withLegacyTall);
assert.equal(Freeform.insert(withLegacyTall,
  Object.assign({}, wallCabinet, { id: "wall-through-tall" }), "A", 0), null,
  "a legacy tall cabinet without explicit metadata failed to reserve the wall band");

const badMetadata = Object.assign({}, cabinet, {
  id: "bad-metadata", label: "x".repeat(81), locked: "yes",
  hidden: 1, open: 101, hinge: "middle", doors: "triple"
});
assert.match(Freeform.placementContractError(badMetadata, scene), /label longer/);
badMetadata.label = "ok";
assert.match(Freeform.placementContractError(badMetadata, scene), /locked must be true or false/);
badMetadata.locked = true;
assert.match(Freeform.placementContractError(badMetadata, scene), /hidden must be true or false/);
badMetadata.hidden = false;
assert.match(Freeform.placementContractError(badMetadata, scene), /open amount/);
badMetadata.open = 50;
assert.match(Freeform.placementContractError(badMetadata, scene), /hinge side/);
badMetadata.hinge = "left";
assert.match(Freeform.placementContractError(badMetadata, scene), /door layout/);

const malformedRows = Object.assign({}, cabinet, {
  id: "bad-rows", front: "custom", rows: { type: "door", height: 800 }
});
assert.match(Freeform.placementContractError(malformedRows, scene), /malformed custom rows/);
malformedRows.rows = [{ type: "swing", height: 800 }];
assert.match(Freeform.placementContractError(malformedRows, scene), /row 1 is malformed/);
malformedRows.rows = [{ type: "oven", height: 100 }];
assert.match(Freeform.placementContractError(malformedRows, scene), /unsafe height/);
malformedRows.rows = [{ type: "door", height: 700 }];
assert.match(Freeform.placementContractError(malformedRows, scene), /do not fill/);
malformedRows.rows = [{ type: "door", height: 800, shelves: " " }];
assert.match(Freeform.placementContractError(malformedRows, scene),
  /unsupported shelf count/);
malformedRows.rows = [{ type: "door", height: 800, style: "x".repeat(81) }];
assert.match(Freeform.placementContractError(malformedRows, scene), /overlong style/);

const malformedFinishing = Object.assign({}, cabinet, {
  id: "bad-finishing", finishing_parts: {
    left_side: "wing", right_side: "none", panel_thickness_mm: 19,
    upstand: false, upstand_height_mm: 100, upstand_thickness_mm: 20
  }
});
assert.match(Freeform.placementContractError(malformedFinishing, scene),
  /unknown side-panel mode/);
malformedFinishing.finishing_parts.left_side = "none";
malformedFinishing.finishing_parts.upstand = "yes";
assert.match(Freeform.placementContractError(malformedFinishing, scene), /upstand flag/);
malformedFinishing.finishing_parts.upstand = false;
malformedFinishing.finishing_parts.panel_thickness_mm = 100;
assert.match(Freeform.placementContractError(malformedFinishing, scene),
  /unsafe finishing-part dimension/);

assert.equal(Freeform.reshape(scene, "octagon", { back: 3000 }), null,
  "an unknown shape silently erased the scene into a straight kitchen");
assert.equal(Freeform.reshape(scene, "straight", { back: 0 }), null,
  "an explicit zero shape length silently became the default length");
assert.equal(Freeform.reshape(scene, "straight", { back: -1 }), null);
assert.equal(Freeform.reshape(scene, "straight", { back: "0x1000" }), null,
  "a hexadecimal shape length must not bypass the decimal source contract");
assert.equal(Freeform.reshape(scene, "straight", { back: true }), null,
  "a boolean shape length must not be coerced into a one-millimetre run");
assert.equal(Freeform.insert(scene, Object.assign({}, cabinet, { id: "bad-position" }),
  "A", NaN), null, "an invalid drop position silently moved to the run start");
assert.equal(Freeform.insert(scene, Object.assign({}, cabinet, { id: "blank-position" }),
  "A", " "), null, "a blank drop position must not be coerced to the run start");
assert.equal(Freeform.move(inserted, "F1", "A", Infinity, true), null,
  "an invalid exact position silently moved a cabinet to the run start");
assert.equal(Freeform.move(inserted, "F1", "A", "0x100", true), null,
  "a hexadecimal exact position must not bypass the decimal source contract");

const blockedTarget = Freeform.target(defaultL, [3100, 0],
  Object.assign({}, cabinet, { id: "joined-end-target" }));
assert.ok(blockedTarget && blockedTarget.collision,
  "the drop ghost advertised a placement that would extend through a joined end");

const islandSource = JSON.parse(JSON.stringify(recipe));
islandSource.runs.push({
  id: "I1", kind: "island", clear_length_mm: 1200,
  origin_mm: [0, 1800], direction: [1, 0], levels: {}
});
assert.ok(!Freeform.sceneFromRecipe(islandSource).runs.some((run) => run.id === "I1"),
  "an Auto island was converted into a fictitious Free Design wall");
const unsafeSource = JSON.parse(JSON.stringify(recipe));
unsafeSource.runs[0].start_clearance_mm = -1;
assert.throws(() => Freeform.sceneFromRecipe(unsafeSource), /unsafe structural clearance/);
unsafeSource.runs[0].start_clearance_mm = 0;
unsafeSource.runs[0].clear_length_mm = 0;
assert.throws(() => Freeform.sceneFromRecipe(unsafeSource), /run length/);

console.log("freeform_scene_test.js: ok");
