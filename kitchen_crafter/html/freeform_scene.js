// Kitchen Crafter Freeform Scene client contract.
// ES5 on purpose: the SketchUp HtmlDialog browser is not a current Chrome tab.
(function (global) {
  "use strict";

  var SCHEMA_ID = "kcs.freeform_scene";
  var SCENE_VERSION = 1;
  var MAX_RUN_LENGTH_MM = 60000;
  var MAX_COORDINATE_MM = 1000000000;
  var MAX_RUNS = 16;
  var MAX_PLACEMENTS = 2000;
  var MAX_OPEN_REGIONS = 2000;
  var MAX_JOINS = 32;
  var JOIN_TYPES = ["inside_corner", "peninsula_terminal", "peninsula_tee"];
  var PENINSULA_BACK_TREATMENTS = ["cabinets", "panel", "seating_overhang"];
  var PENINSULA_EXPOSED_ENDS = ["finished_panel", "wall"];
  var SHAPES = ["straight", "l", "u", "galley", "g"];
  var LEVELS = ["base", "wall", "tall"];
  var AUDIT_STATUSES = ["user_confirmed", "inferred", "assumed"];
  var DEFAULT_DIMENSIONS = {
    base_height_mm: 880,
    cabinet_depth_mm: 619,
    carcass_thickness_mm: 18,
    wall_cabinet_height_mm: 800,
    wall_cabinet_depth_mm: 389,
    wall_mount_height_mm: 1500,
    min_wall_mount_clearance_above_worktop_mm: 500,
    worktop_thickness_mm: 38,
    front_thickness_mm: 19,
    plinth_height_mm: 80,
    tall_height_mm: 2100
  };
  // Planning envelopes for freestanding refrigerators. The catalog card's
  // wmm is the physical appliance width, while a scene reserves the appliance
  // plus 50 mm of ventilation clearance on each side.
  var FRIDGE_AIR_GAP_MM = 50;
  var FREESTANDING_FRIDGE_836_SLOT_WIDTH_MM = 836 + 2 * FRIDGE_AIR_GAP_MM;
  var FREESTANDING_FRIDGE_TOP_FREEZER_700_SLOT_WIDTH_MM =
    700 + 2 * FRIDGE_AIR_GAP_MM;
  var FREESTANDING_FRIDGE_BOTTOM_FREEZER_595_SLOT_WIDTH_MM =
    595 + 2 * FRIDGE_AIR_GAP_MM;
  var BAR_FRIDGE_HOST_WIDTH_MM = 600;
  var BAR_FRIDGE_MIN_HEIGHT_MM = 820;
  var BAR_FRIDGE_OPENING_DEPTH_MM = 580;
  var QUARTZ_DOUBLE_SINK_MODEL = "quartz_double_760";
  var LEGACY_QUARTZ_DOUBLE_SINK_MODEL = "quartz_double_926";
  var MODEL_ALIASES = {
    quartz_double_926: "quartz_double_760",
    generic_combi_microwave_595: "built_in_combi_microwave_595"
  };
  // Browser-side mirror of LayoutContract::MODEL_REGISTRY's host fields. It
  // guards Configurator edits before the next Ruby round trip; Ruby remains the
  // persisted/build authority and the tests keep the two contracts in parity.
  var MODEL_REQUIREMENTS = {
    apron_ceramic: { role: "sink", min_width: 600, min_depth: 570 },
    quartz_double_760: { role: "sink", min_width: 800, min_depth: 570 },
    integrated_fridge_freezer_540: {
      role: "refrigeration", required_width: 600, width_tolerance: 4,
      min_height: 2080, min_depth: 619, frame_depth: 600,
      min_cavity_height: 1856, support_shelf_height: 20,
      appliance_width: 540, min_side_clearance: 2,
      min_vented_plinth_height: 65, min_ventilated_shelf_width: 551
    },
    generic_fridge_600: {
      role: "refrigeration", required_width: 600, width_tolerance: 4,
      min_height: 2080, min_depth: 619, frame_depth: 600,
      min_cavity_height: 1856, support_shelf_height: 20,
      appliance_width: 540, min_side_clearance: 2,
      min_vented_plinth_height: 65, min_ventilated_shelf_width: 551
    },
    generic_hob_600: { role: "hob", min_width: 600, mounting_plane_height: 43 },
    generic_hob_400: { role: "hob", min_width: 400, mounting_plane_height: 43 },
    generic_gas_hob_600: {
      role: "hob", required_width: 600, min_width: 600,
      width_tolerance: 0.5, min_depth: 570, min_clear_width: 555,
      clear_width_tolerance: 0.5, mounting_plane_height: 55
    },
    generic_gas_hob_780: {
      role: "hob", required_width: 800, min_width: 800,
      width_tolerance: 0.5, min_depth: 570, min_clear_width: 700,
      clear_width_tolerance: 0.5, mounting_plane_height: 100
    },
    generic_hood_wall_low: {
      role: "hood", required_width: 600, min_width: 600,
      width_tolerance: 0.5, min_height: 260, min_depth: 389,
      min_clear_width: 563, frame_depth: 358, min_clear_depth: 346,
      body_height_before_top_panel: 233
    },
    generic_hood_wall_high: {
      role: "hood", required_width: 600, min_width: 600,
      width_tolerance: 0.5, min_height: 260, min_depth: 389,
      min_clear_width: 563, frame_depth: 358, min_clear_depth: 346,
      body_height_before_top_panel: 233
    },
    generic_wall_mounted_hood_598: { role: "hood" },
    generic_oven_600: {
      role: "oven", required_width: 600, min_width: 596,
      width_tolerance: 4, min_height: 880, min_depth: 570,
      frame_depth: 570, min_clear_width: 557,
      base_face_height: 595, tall_cavity_height: 599
    },
    built_in_combi_microwave_595: {
      role: "oven", required_width: 600, min_width: 600,
      width_tolerance: 0.5, min_height: 880, min_depth: 569,
      frame_depth: 570, min_clear_width: 560,
      base_face_height: 455, tall_clear_height: 450,
      oven_fronts: ["oven_housing"]
    },
    generic_dishwasher_598: {
      role: "dishwasher", required_width: 600, min_width: 600,
      width_tolerance: 0.5, min_height: 820, min_depth: 599,
      frame_depth: 580, frame_depth_tolerance: 0.5
    },
    generic_waste_sorting_40l: {
      role: "waste", required_width: 600, min_width: 600,
      width_tolerance: 0.5, min_height: 650, min_depth: 597,
      min_clear_depth: 484, clear_depth_tolerance: 0.5,
      min_clear_width: 549
    },
    generic_under_sink_waste_20l: {
      role: "waste", required_width: 600, min_width: 600,
      width_tolerance: 0.5, min_height: 710, min_body_height: 630,
      min_depth: 597, min_clear_depth: 562, clear_depth_tolerance: 0.5
    }
  };
  var MODULE_LEVELS_BY_KIND = {
    refrigeration: ["base", "tall"], sink: ["base"], hob: ["base"],
    oven: ["base", "tall"], microwave: ["base", "wall", "tall"],
    dishwasher: ["base"], laundry: ["base"], waste: ["base"],
    storage: ["base", "wall", "tall"], pantry: ["base", "wall", "tall"],
    open_shelf: ["base", "wall", "tall"], wine: ["base", "wall", "tall"],
    corner: ["base", "wall"], blind_corner: ["base", "wall"],
    filler: ["base", "wall"], panel: ["base", "wall"],
    plinth: ["base", "wall"], hood: ["wall"], worktop: []
  };
  var MODULE_FRONTS = [
    "door", "drawers", "glass_door", "open_shelf", "fridge_freezer",
    "freestanding_fridge_836", "freestanding_fridge_top_freezer_700", "freestanding_fridge_bottom_freezer_595",
    "freestanding_cooker_600", "freestanding_washing_machine_600",
    "oven_housing", "oven_micro", "pantry", "pantry_pullout",
    "built_in_dishwasher_598", "under_counter_fridge",
    "pullout_waste_sorting_600", "under_sink_waste_sorting_600",
    "blind", "filler", "open", "plinth_panel", "countertop", "display",
    "custom", "integrated_hood_600", "wall_mounted_hood_598",
    "hood_wall_low", "hood_wall_high"
  ];

  function clone(value) {
    return JSON.parse(JSON.stringify(value));
  }

  function number(value, fallback) {
    var n = Number(value);
    return isFinite(n) ? n : fallback;
  }

  // Keep browser-side contract checks aligned with Ruby's Float parser. Plain
  // Number(value) accepts booleans, arrays, hex strings, and blank strings;
  // those values either become surprising geometry or are rejected only after
  // a different coercion path. Contract fields use decimal numeric values,
  // while legacy numeric strings remain supported.
  function contractNumber(value) {
    if (typeof value === "number") return isFinite(value) ? value : NaN;
    if (typeof value !== "string") return NaN;
    var text = value.trim();
    if (!text || !/^[+-]?(?:\d+(?:\.\d*)?|\.\d+)(?:[eE][+-]?\d+)?$/.test(text)) {
      return NaN;
    }
    var n = Number(text);
    return isFinite(n) ? n : NaN;
  }

  // Saved catalog cards from older dialog versions may carry booleans as
  // strings or 0/1 values.  `"false"` is truthy in JavaScript, so the
  // Free Design placement adapter must normalize these before deriving sink
  // and upstand geometry.
  function legacyBooleanValue(value, fallback) {
    if (value === true || value === false) return value;
    if (value === 1 || value === "1" || value === "true" || value === "yes") return true;
    if (value === 0 || value === "0" || value === "false" || value === "no") return false;
    if (typeof value === "string") {
      var candidate = value.trim().toLowerCase();
      if (["true", "1", "yes"].indexOf(candidate) >= 0) return true;
      if (["false", "0", "no"].indexOf(candidate) >= 0) return false;
    }
    return fallback;
  }

  function boundedConstruction(value, fallback, low, high, allowZero) {
    var n = number(value, fallback);
    if (allowZero ? n < 0 : n <= 0) n = fallback;
    return Math.max(low, Math.min(high, n));
  }

  function referenceId(value) {
    return value && typeof value === "object"
      ? String(value.id || "") : String(value || "");
  }

  function normalizeSinkModel(value) {
    var id = referenceId(value);
    if (id === LEGACY_QUARTZ_DOUBLE_SINK_MODEL) id = QUARTZ_DOUBLE_SINK_MODEL;
    return id === QUARTZ_DOUBLE_SINK_MODEL ? id : "apron_ceramic";
  }

  function placementContractError(entry, scene) {
    if (!entry || typeof entry !== "object") return "cabinet entry is missing";
    var id = String(entry.id || "cabinet");
    if (!String(entry.id || "")) return "cabinet entry is missing its id";
    var kind = String(entry.kind || "");
    var level = String(entry.level || "");
    var front = String(entry.front || "");
    var permitted = MODULE_LEVELS_BY_KIND[kind];
    if (!permitted) return id + " has an unknown cabinet kind";
    if (permitted.indexOf(level) < 0) {
      return id + " cannot use level " + level + " with kind " + kind;
    }
    if (MODULE_FRONTS.indexOf(front) < 0) return id + " has an unknown cabinet front";
    if (front === "blind" && kind !== "blind_corner") {
      return id + " uses blind geometry without the blind-corner kind";
    }
    if (kind === "blind_corner" && front !== "blind") {
      return id + " is a blind corner without the blind front";
    }
    if (front === "pantry" &&
        (level !== "tall" || ["storage", "pantry"].indexOf(kind) < 0)) {
      return id + " may use the pantry front only as tall storage";
    }
    if (kind === "filler" && ["filler", "open"].indexOf(front) < 0) {
      return id + " is a filler slot with a non-filler front";
    }
    if (["filler", "open"].indexOf(front) >= 0 && kind !== "filler") {
      return id + " uses a filler or open front without the filler kind";
    }
    if (kind === "plinth" && front !== "plinth_panel") {
      return id + " is a plinth run member without the plinth-panel front";
    }
    if (front === "plinth_panel" && kind !== "plinth") {
      return id + " uses a plinth-panel front without the plinth kind";
    }
    if (kind === "open_shelf" && front !== "open_shelf") {
      return id + " is an open-shelf accessory with the wrong front";
    }
    if (front === "open_shelf" && ["storage", "open_shelf"].indexOf(kind) < 0) {
      return id + " uses an open-shelf front with an incompatible kind";
    }

    var fixedKinds = {
      freestanding_fridge_836: "refrigeration",
      freestanding_fridge_top_freezer_700: "refrigeration",
      freestanding_fridge_bottom_freezer_595: "refrigeration",
      freestanding_cooker_600: "oven",
      freestanding_washing_machine_600: "laundry",
      wall_mounted_hood_598: "hood",
      under_counter_fridge: "refrigeration"
    };
    if (fixedKinds[front] && kind !== fixedKinds[front]) {
      return id + " has the wrong kind for its fixed product front";
    }
    if (entry.occupies_levels != null && !Array.isArray(entry.occupies_levels)) {
      return id + " has malformed occupied-band metadata";
    }
    var occupiedMetadata = entry.occupies_levels || [];
    for (var occupiedIndex = 0; occupiedIndex < occupiedMetadata.length;
         occupiedIndex += 1) {
      if (["base", "wall"].indexOf(String(occupiedMetadata[occupiedIndex])) < 0) {
        return id + " has an unknown occupied band";
      }
    }
    if (entry.label != null && String(entry.label).length > 80) {
      return id + " has a label longer than 80 characters";
    }
    for (var flagIndex = 0; flagIndex < 2; flagIndex += 1) {
      var flag = flagIndex === 0 ? "locked" : "hidden";
      if (entry[flag] != null && entry[flag] !== true && entry[flag] !== false) {
        return id + " " + flag + " must be true or false";
      }
    }
    var openAmount = entry.open == null ? null : contractNumber(entry.open);
    if (entry.open != null &&
        (!isFinite(openAmount) || openAmount < 0 || openAmount > 100)) {
      return id + " open amount must be between 0 and 100";
    }
    if (entry.hinge != null && ["left", "right"].indexOf(String(entry.hinge)) < 0) {
      return id + " has an unknown hinge side";
    }
    if (entry.doors != null &&
        ["auto", "single", "double"].indexOf(String(entry.doors)) < 0) {
      return id + " has an unknown door layout";
    }
    var fixedTallFront = front === "freestanding_fridge_836" ||
      front === "freestanding_fridge_top_freezer_700" ||
      front === "freestanding_fridge_bottom_freezer_595";
    if (scene && scene.schema_id === "kcs.auto_layout_recipe" && level === "tall" &&
        !fixedTallFront) {
      var occupied = Array.isArray(entry.occupies_levels)
        ? entry.occupies_levels.slice().sort().join("|") : "";
      if (occupied !== "base|wall") {
        return id + " is tall but does not reserve both cabinet bands";
      }
    }

    var dimensions = dims(scene);
    var builderOptions = scene && scene.build_settings &&
      scene.build_settings.builder_options || {};
    var panelThickness = number(dimensions.carcass_thickness_mm, 18);
    var frontThickness = number(dimensions.front_thickness_mm, 19);
    var plinthHeight = number(dimensions.plinth_height_mm, 80);
    var worktopThickness = number(dimensions.worktop_thickness_mm, 20);
    var backThickness = boundedConstruction(builderOptions.back_thickness,
      16, 3, 20, false);
    var frontReveal = boundedConstruction(builderOptions.front_reveal,
      2, 1, 8, false);
    var cooktopGap = boundedConstruction(builderOptions.cooktop_oven_gap,
      10, 0, 50, true);
    var baseStyle = String(builderOptions.base || "plinth");
    var entryWidth = contractNumber(entry.width_mm);
    var entryHeight = contractNumber(entry.height_mm);
    var entryDepth = contractNumber(entry.depth_mm);
    if (!isFinite(entryWidth) || entryWidth <= 0 ||
        !isFinite(entryHeight) || entryHeight <= 0 ||
        !isFinite(entryDepth) || entryDepth <= 0) {
      return id + " must have finite positive dimensions";
    }
    var fixedPlanningWidth = front === "freestanding_fridge_836"
      ? FREESTANDING_FRIDGE_836_SLOT_WIDTH_MM
      : front === "freestanding_fridge_top_freezer_700"
        ? FREESTANDING_FRIDGE_TOP_FREEZER_700_SLOT_WIDTH_MM
      : front === "freestanding_fridge_bottom_freezer_595"
        ? FREESTANDING_FRIDGE_BOTTOM_FREEZER_595_SLOT_WIDTH_MM
        : null;
    if (fixedPlanningWidth != null &&
        (!isFinite(entryWidth) || Math.abs(entryWidth - fixedPlanningWidth) > 0.5)) {
      return id + " must reserve a " + fixedPlanningWidth +
        " mm planning slot for its fixed refrigerator";
    }
    // Fixed purchased fronts are canonicalized to one manufactured envelope on
    // the Ruby boundary. Reject a hand-edited/browser-only record that changes
    // that envelope instead of previewing a product at dimensions the builder
    // will silently replace on the next round trip.
    var fixedProduct = {
      freestanding_fridge_836: {
        level: "tall", kind: "refrigeration", width: FREESTANDING_FRIDGE_836_SLOT_WIDTH_MM,
        height: 1780, depth: 702
      },
      freestanding_fridge_top_freezer_700: {
        level: "tall", kind: "refrigeration", width: FREESTANDING_FRIDGE_TOP_FREEZER_700_SLOT_WIDTH_MM,
        height: 1845, depth: 725
      },
      freestanding_fridge_bottom_freezer_595: {
        level: "tall", kind: "refrigeration", width: FREESTANDING_FRIDGE_BOTTOM_FREEZER_595_SLOT_WIDTH_MM,
        height: 1900, depth: 650
      },
      freestanding_cooker_600: {
        level: "base", kind: "oven", width: 600, height: 900, depth: 600
      },
      freestanding_washing_machine_600: {
        level: "base", kind: "laundry", width: 600, height: 850, depth: 659
      },
      wall_mounted_hood_598: {
        level: "wall", kind: "hood", width: 600, height: 630, depth: 471
      }
    }[front];
    if (fixedProduct) {
      if (level !== fixedProduct.level || kind !== fixedProduct.kind) {
        return id + " has the wrong level or kind for its fixed product";
      }
      if (Math.abs(entryWidth - fixedProduct.width) > 0.5 ||
          Math.abs(entryHeight - fixedProduct.height) > 0.5 ||
          Math.abs(entryDepth - fixedProduct.depth) > 0.5) {
        return id + " must keep the fixed " + front + " envelope";
      }
    }
    var defaultDrawerCount = ["drawers", "pantry"].indexOf(front) >= 0 ? 3 :
      (["oven_housing", "oven_micro"].indexOf(front) >= 0 ? 2 : 0);
    var drawerCount = entry.drawers == null ? defaultDrawerCount :
      contractNumber(entry.drawers);
    var drawerProfile = entry.drawer_profile == null ? "" :
      String(entry.drawer_profile);
    if (drawerProfile === "25/25/50" || drawerProfile === "25-25-50") {
      drawerProfile = "25_25_50";
    }
    if (drawerProfile && ["equal", "30_70", "25_25_50", "20_20_30_30"].indexOf(drawerProfile) < 0) {
      return id + " has an unknown drawer profile";
    }
    var profileCounts = { "30_70": 2, "25_25_50": 3, "20_20_30_30": 4 };
    if (profileCounts[drawerProfile] && (front !== "drawers" ||
        drawerCount !== profileCounts[drawerProfile])) {
      return id + " needs exactly " + profileCounts[drawerProfile] +
        " drawers for the " + drawerProfile.replace(/_/g, "/") + " profile";
    }
    var shelfCount = entry.shelves == null ? 0 : contractNumber(entry.shelves);
    if (!isFinite(drawerCount) || Math.floor(drawerCount) !== drawerCount ||
        drawerCount < 0 || drawerCount > 8) {
      return id + " has an unsupported drawer count";
    }
    if (!isFinite(shelfCount) || Math.floor(shelfCount) !== shelfCount ||
        shelfCount < 0 || shelfCount > 6) {
      return id + " has an unsupported shelf count";
    }
    var fixedStorageCounts = {
      fridge_freezer: [0, 0],
      pantry_pullout: [0, 0],
      built_in_dishwasher_598: [0, 0],
      pullout_waste_sorting_600: [2, 0],
      under_sink_waste_sorting_600: [1, 0]
    };
    var expectedStorageCounts = fixedStorageCounts[front];
    if (expectedStorageCounts &&
        (drawerCount !== expectedStorageCounts[0] ||
         shelfCount !== expectedStorageCounts[1])) {
      return id + " has storage counts that do not match its fixed product";
    }
    if (["drawers", "pantry"].indexOf(front) >= 0 && drawerCount < 1) {
      return id + " needs at least one drawer for its selected front";
    }
    if (["oven_housing", "oven_micro"].indexOf(front) >= 0) {
      var maximumOvenDrawers = level === "base" ? 2 : 3;
      if (drawerCount < 1 || drawerCount > maximumOvenDrawers) {
        return id + " has an unsupported oven lower-drawer count";
      }
    }
    if (["drawers", "pantry"].indexOf(front) >= 0) {
      var drawerBodyHeight = entryHeight - (level === "wall" ? 0 : plinthHeight);
      var drawerZoneHeight = front === "pantry"
        ? Math.round(drawerBodyHeight * 0.35) : drawerBodyHeight;
      var drawerAvailableHeight = drawerZoneHeight -
        ((drawerCount + 1) * frontReveal);
      var profileRatios = {
        "30_70": [0.70, 0.30],
        "25_25_50": [0.50, 0.25, 0.25],
        "20_20_30_30": [0.30, 0.30, 0.20, 0.20]
      }[drawerProfile] || null;
      var drawerFaceHeights = profileRatios
        ? profileRatios.map(function (ratio) { return drawerAvailableHeight * ratio; })
        : Array.apply(null, Array(drawerCount)).map(function () {
            return drawerAvailableHeight / drawerCount;
          });
      var drawerFaceHeight = Math.min.apply(null, drawerFaceHeights);
      if (drawerFaceHeight + 0.001 < 20) {
        return id + " has too little height for its drawer-front count";
      }
    }
    if (entry.rows != null) {
      if (["custom", "display"].indexOf(front) < 0 ||
          !Array.isArray(entry.rows) || !entry.rows.length || entry.rows.length > 32) {
        return id + " has malformed custom rows";
      }
      var rowTotal = 0;
      for (var rowIndex = 0; rowIndex < entry.rows.length; rowIndex += 1) {
        var row = entry.rows[rowIndex];
        if (!row || typeof row !== "object" || Array.isArray(row) ||
            ["door", "drawer", "open", "oven"].indexOf(String(row.type || "")) < 0) {
          return id + " row " + (rowIndex + 1) + " is malformed";
        }
        var rowHeight = row.height;
        var rowMinimum = String(row.type) === "oven" ? 180 : 50;
        if (typeof rowHeight !== "number" || !isFinite(rowHeight) ||
            rowHeight < rowMinimum || rowHeight > MAX_RUN_LENGTH_MM) {
          return id + " row " + (rowIndex + 1) + " has an unsafe height";
        }
        rowTotal += rowHeight;
        var rowShelves = row.shelves;
        var rowShelfCount = rowShelves == null ? null : contractNumber(rowShelves);
        if (rowShelves != null &&
            (!isFinite(rowShelfCount) ||
             Math.floor(rowShelfCount) !== rowShelfCount ||
             rowShelfCount < 0 || rowShelfCount > 6)) {
          return id + " row " + (rowIndex + 1) +
            " has an unsupported shelf count";
        }
        if (row.style != null && String(row.style).length > 80) {
          return id + " row " + (rowIndex + 1) + " has an overlong style";
        }
      }
      var rowBodyHeight = entryHeight - (level === "wall" ? 0 : plinthHeight);
      if (rowBodyHeight <= 0 || Math.abs(rowTotal - rowBodyHeight) > 0.001) {
        return id + " custom rows do not fill its front body";
      }
    }

    var finishing = entry.finishing_parts;
    if (finishing != null) {
      if (typeof finishing !== "object" || Array.isArray(finishing)) {
        return id + " has malformed finishing parts";
      }
      var leftSide = String(finishing.left_side || "none");
      var rightSide = String(finishing.right_side || "none");
      if (["none", "end", "cover"].indexOf(leftSide) < 0 ||
          ["none", "end", "cover"].indexOf(rightSide) < 0) {
        return id + " has an unknown side-panel mode";
      }
      var upstand = finishing.upstand == null ? false : finishing.upstand;
      if (upstand !== true && upstand !== false) {
        return id + " upstand flag must be true or false";
      }
      var fixedShell = ["under_counter_fridge", "freestanding_fridge_836",
        "freestanding_fridge_top_freezer_700", "freestanding_fridge_bottom_freezer_595", "freestanding_cooker_600",
        "freestanding_washing_machine_600", "wall_mounted_hood_598"].indexOf(front) >= 0;
      var structuralShell = ["corner", "blind_corner", "filler", "panel",
        "plinth", "hood", "worktop"].indexOf(kind) >= 0;
      if ((leftSide !== "none" || rightSide !== "none") &&
          (fixedShell || structuralShell)) {
        return id + " cannot carry side panels on its fixed or structural envelope";
      }
      if (upstand && (level !== "base" || fixedShell || structuralShell)) {
        return id + " may carry an upstand only on an eligible base cabinet";
      }
      var finishingBounds = [
        ["panel_thickness_mm", 19, 10, 40],
        ["upstand_height_mm", 100, 30, 600],
        ["upstand_thickness_mm", 20, 5, 50]
      ];
      for (var finishingIndex = 0; finishingIndex < finishingBounds.length;
           finishingIndex += 1) {
        var finishingBound = finishingBounds[finishingIndex];
        var finishingValue = finishing[finishingBound[0]] == null
          ? finishingBound[1] : contractNumber(finishing[finishingBound[0]]);
        if (!isFinite(finishingValue) || finishingValue < finishingBound[2] ||
            finishingValue > finishingBound[3]) {
          return id + " has an unsafe finishing-part dimension";
        }
      }
    }

    var nonCarcassFront = ["open", "filler", "plinth_panel", "countertop",
      "freestanding_fridge_836", "freestanding_fridge_top_freezer_700", "freestanding_fridge_bottom_freezer_595",
      "freestanding_cooker_600", "freestanding_washing_machine_600",
      "wall_mounted_hood_598"].indexOf(front) >= 0;
    var accessoryShelf = front === "open_shelf" && kind === "open_shelf";
    if (!nonCarcassFront && !accessoryShelf) {
      var minimumCarcassSpan = (2 * panelThickness) + 20;
      var carcassBodyHeight = entryHeight - (level === "wall" ? 0 : plinthHeight);
      var carcassFrameDepth = entryDepth - frontThickness;
      if (entryWidth + 0.001 < minimumCarcassSpan) {
        return id + " is too narrow for its two carcass sides";
      }
      if (carcassBodyHeight + 0.001 < minimumCarcassSpan) {
        return id + " has too little carcass body height";
      }
      if (carcassFrameDepth + 0.001 < backThickness + 20) {
        return id + " has too little carcass depth behind its front";
      }
    }

    if (front === "blind" && entryWidth + 0.001 < entryDepth + 250) {
      return id + " blind-corner envelope is too narrow for its cabinet depth";
    }
    if (front === "pantry") {
      if (entryWidth + 0.001 < 150) {
        return id + " pantry front needs a cabinet at least 150 mm wide";
      }
      if (entryHeight - plinthHeight + 0.001 < 900) {
        return id + " pantry front needs at least 900 mm of carcass body height";
      }
    }

    if (front === "pantry_pullout") {
      if (level !== "tall" || ["storage", "pantry"].indexOf(kind) < 0) {
        return id + " may use a pull-out pantry only as tall storage";
      }
      var pantryBody = entryHeight - plinthHeight;
      var pantryClearDepth = entryDepth - (2 * frontThickness) - backThickness;
      var pantryClearWidth = entryWidth - (2 * panelThickness);
      if (entryWidth < 150 || entryWidth > 600) {
        return id + " pull-out pantry needs a 150-600 mm host width";
      }
      if (pantryBody < 900 || pantryBody > 2300) {
        return id + " pull-out pantry needs 900-2300 mm of carcass body height";
      }
      if (pantryClearDepth + 0.001 < 500) {
        return id + " pull-out pantry has too little clear internal depth";
      }
      if (pantryClearWidth <= 80.001) {
        return id + " pull-out pantry has too little clear carrier width";
      }
    }
    if (front === "oven_micro") {
      var stackFrameDepth = entryDepth - frontThickness;
      var stackClearWidth = entryWidth - (2 * panelThickness);
      var stackBodyHeight = entryHeight - plinthHeight;
      if (level !== "tall" || kind !== "oven") {
        return id + " may use an oven/microwave stack only as a tall oven housing";
      }
      if (entryWidth < 596 || entryWidth > 604) {
        return id + " oven/microwave stack needs a nominal 600 mm cabinet";
      }
      if (stackFrameDepth + 0.001 < 570) {
        return id + " oven/microwave stack has too little carcass depth";
      }
      if (stackClearWidth + 0.001 < 557) {
        return id + " oven/microwave stack has too little clear opening width";
      }
      if (stackBodyHeight + 0.001 < 1747) {
        return id + " oven/microwave stack has too little carcass body height";
      }
    }
    if (front === "under_counter_fridge") {
      if (level !== "base" || kind !== "refrigeration" ||
          Math.abs(entryWidth - 600) > 0.5 || entryHeight + 0.5 < 820 ||
          entryDepth - frontThickness + 0.5 < 580) {
        return id + " is not a valid 600 mm built-in bar-fridge opening";
      }
    }

    var referenceKeys = ["appliance_model", "fixture_model", "cooktop_model",
      "hood_model", "waste_model"];
    var implicitModels = {
      fridge_freezer: ["appliance_model", "integrated_fridge_freezer_540"],
      oven_housing: ["appliance_model", "generic_oven_600"],
      built_in_dishwasher_598: ["appliance_model", "generic_dishwasher_598"],
      hood_wall_low: ["hood_model", "generic_hood_wall_low"],
      hood_wall_high: ["hood_model", "generic_hood_wall_high"],
      pullout_waste_sorting_600: ["waste_model", "generic_waste_sorting_40l"],
      under_sink_waste_sorting_600: ["waste_model", "generic_under_sink_waste_20l"]
    };
    var implicitModel = implicitModels[front];
    for (var i = 0; i < referenceKeys.length; i += 1) {
      var key = referenceKeys[i];
      var reference = entry[key];
      var modelId = referenceId(reference);
      if (!modelId && implicitModel && implicitModel[0] === key) {
        modelId = implicitModel[1];
      }
      var effectiveGlobalSink = false;
      if (key === "fixture_model" && kind === "sink") {
        var selectedSink = referenceId(builderOptions.sink_model);
        var referenceSource = reference && typeof reference === "object"
          ? String(reference.source || "") : "";
        if (selectedSink && referenceSource !== "module_override") {
          modelId = selectedSink;
          effectiveGlobalSink = true;
        }
        if (!modelId) modelId = "apron_ceramic";
      }
      if (!modelId) continue;
      if (MODEL_ALIASES[modelId]) modelId = MODEL_ALIASES[modelId];
      var model = MODEL_REQUIREMENTS[modelId];
      // Context-menu contracts are deliberately data-driven and may add a
      // model that this dialog build does not know yet. Preserve that extension
      // point; Ruby's registry remains the final authority. Known shipped
      // models still receive immediate host-envelope checks below.
      if (!model) {
        if (effectiveGlobalSink) return id + " uses an unknown recipe-wide sink model";
        continue;
      }
      var expectedRole = key === "cooktop_model" ? "hob" :
        (key === "hood_model" ? "hood" : (key === "waste_model" ? "waste" : kind));
      if (model.role !== expectedRole) {
        return id + " carries a " + model.role + " model on an incompatible cabinet";
      }
      if (key === "fixture_model" &&
          !(level === "base" && kind === "sink" &&
            ["door", "drawers", "custom", "under_sink_waste_sorting_600"]
              .indexOf(front) >= 0)) {
        return id + " is not an eligible fitted-sink host";
      }
      if (key === "cooktop_model" &&
          (level !== "base" || ["corner", "blind_corner", "filler", "panel", "plinth"]
            .indexOf(kind) >= 0)) {
        return id + " cannot host that cooktop";
      }
      if (key === "hood_model" &&
          (level !== "wall" || ["storage", "pantry", "open_shelf", "wine"]
            .indexOf(kind) < 0)) {
        return id + " cannot host that integrated hood";
      }
      if (key === "appliance_model" && model.role === "refrigeration" &&
          !(level === "tall" && kind === "refrigeration" && front === "fridge_freezer")) {
        return id + " is not a compatible tall refrigerator housing";
      }
      if (key === "appliance_model" && model.role === "oven") {
        var ovenFronts = model.oven_fronts || ["oven_housing", "oven_micro"];
        if (["base", "tall"].indexOf(level) < 0 || kind !== "oven" ||
            ovenFronts.indexOf(front) < 0) {
          return id + " is not a compatible oven housing";
        }
      }
      if (key === "appliance_model" && model.role === "dishwasher" &&
          !(level === "base" && kind === "dishwasher" &&
            front === "built_in_dishwasher_598")) {
        return id + " is not a compatible integrated-dishwasher host";
      }
      if (key === "waste_model") {
        var validWaste = modelId === "generic_under_sink_waste_20l"
          ? level === "base" && kind === "sink" &&
            front === "under_sink_waste_sorting_600"
          : level === "base" && kind === "waste" &&
            front === "pullout_waste_sorting_600";
        if (!validWaste) return id + " is not the matching waste-system host";
      }

      var tolerance = model.width_tolerance == null ? 0.001 : model.width_tolerance;
      var width = Number(entry.width_mm);
      var height = Number(entry.height_mm);
      var depth = Number(entry.depth_mm);
      if (model.required_width != null &&
          Math.abs(width - model.required_width) > tolerance) {
        return id + " must be exactly " + model.required_width + " mm wide for " + modelId;
      }
      if (model.min_width != null && width + tolerance < model.min_width) {
        return id + " is too narrow for " + modelId;
      }
      if (model.min_height != null && height + 0.001 < model.min_height) {
        return id + " is too short for " + modelId;
      }
      if (model.min_depth != null && depth + 0.001 < model.min_depth) {
        return id + " is too shallow for " + modelId;
      }
      if (model.frame_depth != null) {
        var frameTolerance = model.frame_depth_tolerance == null
          ? 0.001 : model.frame_depth_tolerance;
        if (depth - frontThickness + frameTolerance < model.frame_depth) {
          return id + " has too little carcass depth for " + modelId;
        }
      }
      if (model.min_cavity_height != null) {
        var cavityHeight = height - number(dimensions.plinth_height_mm, 80) -
          number(dimensions.carcass_thickness_mm, 18) -
          number(model.support_shelf_height, 0);
        if (cavityHeight + 0.001 < model.min_cavity_height) {
          return id + " has too little clear cavity height for " + modelId;
        }
      }
      if (model.min_side_clearance != null && model.appliance_width != null) {
        var clearWidth = width - (2 * panelThickness);
        var sideClearance = (clearWidth - model.appliance_width) / 2;
        if (sideClearance + 0.001 < model.min_side_clearance) {
          return id + " has too little appliance side clearance for " + modelId;
        }
      }
      if (model.min_ventilated_shelf_width != null) {
        var shelfWidth = width - (2 * panelThickness);
        if (shelfWidth + 0.001 < model.min_ventilated_shelf_width) {
          return id + " has too little width for the ventilated refrigerator shelf";
        }
      }
      if (model.min_vented_plinth_height != null &&
          ["legs", "metal", "island_base"].indexOf(baseStyle) < 0 &&
          plinthHeight + 0.001 < model.min_vented_plinth_height) {
        return id + " has too little plinth height for the refrigerator intake grille";
      }
      if (model.min_clear_width != null) {
        var productClearWidth = width - (2 * panelThickness);
        var clearWidthTolerance = model.clear_width_tolerance == null
          ? 0.001 : model.clear_width_tolerance;
        if (productClearWidth + clearWidthTolerance < model.min_clear_width) {
          return id + " has too little clear internal width for " + modelId;
        }
      }
      if (model.min_clear_depth != null) {
        var productClearDepth = depth - frontThickness - backThickness;
        var clearDepthTolerance = model.clear_depth_tolerance == null
          ? 0.001 : model.clear_depth_tolerance;
        if (productClearDepth + clearDepthTolerance < model.min_clear_depth) {
          return id + " has too little clear internal depth for " + modelId;
        }
      }
      if (model.body_height_before_top_panel != null &&
          height + 0.001 < model.body_height_before_top_panel + panelThickness) {
        return id + " is too short for " + modelId + " with the configured top panel";
      }
      if (model.min_body_height != null) {
        if (height - plinthHeight + 0.001 < model.min_body_height) {
          return id + " has too little cabinet body height for " + modelId;
        }
      }
      if (key === "appliance_model" && model.role === "oven") {
        var ovenFrame = Math.max(2, Math.min(8, frontReveal * 2));
        var ovenBodyHeight = height - plinthHeight;
        var attachedCooktopId = referenceId(entry.cooktop_model);
        if (MODEL_ALIASES[attachedCooktopId]) {
          attachedCooktopId = MODEL_ALIASES[attachedCooktopId];
        }
        var attachedCooktop = MODEL_REQUIREMENTS[attachedCooktopId];
        var cooktopDrop = 0;
        if (attachedCooktop && attachedCooktop.mounting_plane_height != null) {
          cooktopDrop = Math.max(0,
            attachedCooktop.mounting_plane_height - worktopThickness - 0.1) + cooktopGap;
        }
        if (level === "base") {
          if (model.tall_clear_height != null) {
            var combiMinimum = 120 + model.base_face_height + ovenFrame + cooktopDrop;
            if (ovenBodyHeight + 0.001 < combiMinimum) {
              return id + " has too little oven body height for the selected cooktop clearance";
            }
          } else {
            if (200 - cooktopDrop + 0.001 < 120) {
              return id + " has too little drawer height below the oven and cooktop";
            }
            var baseOvenMinimum = 200 + ovenFrame + model.base_face_height;
            if (ovenBodyHeight + 0.001 < baseOvenMinimum) {
              return id + " has too little oven body height for " + modelId;
            }
          }
        } else {
          var tallOvenMinimum = model.tall_clear_height != null
            ? 600 + model.tall_clear_height + ovenFrame + 150
            : 600 + model.tall_cavity_height + 150;
          if (ovenBodyHeight + 0.001 < tallOvenMinimum) {
            return id + " has too little tall oven body height for " + modelId;
          }
        }
      }
    }
    return "";
  }

  function positive(value, fallback) {
    var n = number(value, fallback);
    return n > 0 ? n : fallback;
  }

  // Keep the browser-side recipe conversion orthonormal with the Ruby
  // boundary. Without this normalization, a direct Auto recipe carrying a
  // scaled direction (for example [2, 0]) previewed at different coordinates
  // from the same scene after Ruby normalized it; malformed vectors could also
  // quietly fall back to the +X/-Y defaults in project().
  function vector2(value, fallback, label) {
    var candidate = value == null ? fallback : value;
    if (!Array.isArray(candidate) || candidate.length < 2) {
      throw new Error(label + " must contain two numbers.");
    }
    var x = contractNumber(candidate[0]);
    var y = contractNumber(candidate[1]);
    var length = Math.sqrt((x * x) + (y * y));
    if (!isFinite(x) || !isFinite(y) || !isFinite(length) || length <= 0.000001) {
      throw new Error(label + " must be a nonzero finite vector.");
    }
    return [x / length, y / length];
  }

  function point2(value, fallback, label) {
    var candidate = value == null ? fallback : value;
    if (!Array.isArray(candidate) || candidate.length < 2) {
      throw new Error(label + " must contain two numbers.");
    }
    var x = contractNumber(candidate[0]);
    var y = contractNumber(candidate[1]);
    if (!isFinite(x) || !isFinite(y) ||
        Math.abs(x) > MAX_COORDINATE_MM || Math.abs(y) > MAX_COORDINATE_MM) {
      throw new Error(label + " coordinates are outside the safe layout bounds.");
    }
    return [x, y];
  }

  function sourcePositive(value, fallback, label) {
    if (value == null) return fallback;
    if ((typeof value !== "number" && typeof value !== "string") ||
        (typeof value === "string" && !value.trim())) {
      throw new Error(label + " must be finite and positive.");
    }
    var n = contractNumber(value);
    if (!isFinite(n) || n <= 0 || n > MAX_RUN_LENGTH_MM) {
      throw new Error(label + " must be finite and positive.");
    }
    return n;
  }

  function sourceNonnegative(value, fallback, label) {
    if (value == null) return fallback;
    if ((typeof value !== "number" && typeof value !== "string") ||
        (typeof value === "string" && !value.trim())) {
      throw new Error(label + " must be finite and nonnegative.");
    }
    var n = contractNumber(value);
    if (!isFinite(n) || n < 0 || n > MAX_RUN_LENGTH_MM) {
      throw new Error(label + " must be finite and nonnegative.");
    }
    return n;
  }

  function nonnegative(value, fallback) {
    var n = number(value, fallback);
    return n >= 0 ? n : fallback;
  }

  function shapeValue(value) {
    var shape = value == null ? "straight" : String(value).trim().toLowerCase();
    if (!shape) return "straight";
    if (shape === "linear") shape = "straight";
    return SHAPES.indexOf(shape) >= 0 ? shape : "straight";
  }

  function sourceShapeValue(source) {
    var hasOwnShape = Object.prototype.hasOwnProperty.call(source, "shape");
    var value = hasOwnShape ? source.shape : source.display_label ||
      (source.provenance && (source.provenance.display_label || source.provenance.shape));
    if (value == null) return "straight";
    var shape = String(value).trim().toLowerCase();
    if (shape === "linear") shape = "straight";
    if (SHAPES.indexOf(shape) < 0) {
      throw new Error("Unsupported Free Design shape " + JSON.stringify(shape) + ".");
    }
    return shape;
  }

  function dims(scene) {
    return scene && scene.build_settings && scene.build_settings.resolved_dimensions || {};
  }

  function normalizeResolvedDimensions(raw) {
    if (raw != null && (typeof raw !== "object" || Array.isArray(raw))) {
      throw new Error("Free Design resolved_dimensions must be an object.");
    }
    var input = raw || {};
    var out = Object.assign({}, DEFAULT_DIMENSIONS, clone(input));
    Object.keys(DEFAULT_DIMENSIONS).forEach(function (key) {
      if (!Object.prototype.hasOwnProperty.call(input, key)) return;
      var value = input[key];
      if (value == null ||
          (typeof value !== "number" && typeof value !== "string") ||
          (typeof value === "string" && !value.trim())) {
        throw new Error("Free Design " + key + " must be numeric.");
      }
      var numberValue = contractNumber(value);
      var minimumOk = key === "plinth_height_mm" ? numberValue >= 0 : numberValue > 0;
      if (!isFinite(numberValue) || !minimumOk || numberValue > MAX_RUN_LENGTH_MM) {
        throw new Error("Free Design " + key + " is outside the safe dimensions.");
      }
      out[key] = numberValue;
    });
    return out;
  }

  function bandClearance(run, level, end) {
    var base = nonnegative(run[end + "_clearance_mm"], 0);
    var wall = nonnegative(run["wall_" + end + "_clearance_mm"], base);
    if (level === "wall") return wall;
    return level === "tall" ? Math.max(base, wall) : base;
  }

  function takeoff(recipe, run, end, band) {
    var value = band === "wall" ? null : 0;
    (recipe && recipe.joins || []).forEach(function (join) {
      var level = join && join.levels && join.levels[band || "base"];
      if (!level || !join.run_ends || join.run_ends[run.id] !== end) return;
      var takeoff = level.takeoff_mm && contractNumber(level.takeoff_mm[run.id]);
      if (isFinite(takeoff)) value = Math.max(value, takeoff);
    });
    return value;
  }

  function sourceRunMap(runs) {
    var map = {};
    (runs || []).forEach(function (run) { map[String(run.id)] = run; });
    return map;
  }

  // Ruby canonicalizes these room-design records before they reach the
  // builder. Apply the same narrow checks in the browser so malformed imported
  // recommendations cannot crash guide/collision code and only fail later at
  // Save or Generate.
  function normalizeSourceOpenRegions(rawRegions, runs) {
    if (rawRegions == null) return [];
    if (!Array.isArray(rawRegions)) {
      throw new Error("Free Design open_regions must be an array.");
    }
    if (rawRegions.length > MAX_OPEN_REGIONS) {
      throw new Error("Free Design supports at most 2000 dismissed recommendation regions.");
    }
    var runMap = sourceRunMap(runs);
    return rawRegions.map(function (raw, index) {
      if (!raw || typeof raw !== "object" || Array.isArray(raw)) {
        throw new Error("Free Design open region " + (index + 1) + " must be an object.");
      }
      var runId = raw.run_id == null ? "" : String(raw.run_id).trim();
      if (!runId || !runMap[runId]) {
        throw new Error("Free Design open region " + (index + 1) +
          " references an unknown run.");
      }
      var level = raw.level == null ? "base" : String(raw.level).trim();
      if (["base", "wall"].indexOf(level) < 0) {
        throw new Error("Free Design open region " + (index + 1) +
          " has an unknown level.");
      }
      if (level === "wall" && !(runMap[runId].levels && runMap[runId].levels.wall)) {
        throw new Error("Free Design open region " + (index + 1) +
          " needs a wall-capable run.");
      }
      var position = raw.position_mm == null ? 0 : contractNumber(raw.position_mm);
      var width = raw.width_mm == null ? NaN : contractNumber(raw.width_mm);
      if (!isFinite(position) || position < 0 || position > MAX_RUN_LENGTH_MM) {
        throw new Error("Free Design open region " + (index + 1) +
          " has an unsafe position.");
      }
      if (!isFinite(width) || width <= 0 || width > MAX_RUN_LENGTH_MM) {
        throw new Error("Free Design open region " + (index + 1) +
          " needs a positive width.");
      }
      var run = runMap[runId];
      var runLength = contractNumber(run.clear_length_mm);
      var endClearance = contractNumber(run.end_clearance_mm == null
        ? 0 : run.end_clearance_mm);
      if (!isFinite(runLength) || !isFinite(endClearance) ||
          position + width > runLength - endClearance + 0.1) {
        throw new Error("Free Design open region " + (index + 1) +
          " extends beyond its editable run extent.");
      }
      var normalized = clone(raw);
      normalized.run_id = runId;
      normalized.level = level;
      normalized.position_mm = position;
      normalized.width_mm = width;
      if (raw.source_guide_id != null) {
        normalized.source_guide_id = String(raw.source_guide_id);
      }
      return normalized;
    });
  }

  function normalizeSourceJoins(rawJoins, runs) {
    if (rawJoins == null) return [];
    if (!Array.isArray(rawJoins)) {
      throw new Error("Free Design joins must be an array.");
    }
    if (rawJoins.length > MAX_JOINS) {
      throw new Error("Free Design supports at most 32 joins.");
    }
    var runMap = sourceRunMap(runs);
    var seen = {};
    return rawJoins.map(function (raw, index) {
      if (!raw || typeof raw !== "object" || Array.isArray(raw)) {
        throw new Error("Free Design join " + (index + 1) + " must be an object.");
      }
      var id = raw.id == null ? "" : String(raw.id).trim();
      if (!id) throw new Error("Free Design join " + (index + 1) + " is missing an id.");
      if (seen[id]) throw new Error("Duplicate Free Design join id " + id + ".");
      seen[id] = true;
      var type = raw.type == null ? "" : String(raw.type).trim();
      if (JOIN_TYPES.indexOf(type) < 0) {
        throw new Error("Free Design join " + id + " has an unknown type.");
      }
      if (!Array.isArray(raw.run_ids) || raw.run_ids.length !== 2) {
        throw new Error("Free Design join " + id + " must reference exactly two runs.");
      }
      var runIds = raw.run_ids.map(function (value) { return String(value).trim(); });
      if (runIds[0] === runIds[1] || !runMap[runIds[0]] || !runMap[runIds[1]]) {
        throw new Error("Free Design join " + id + " references invalid runs.");
      }
      var peninsulaCount = runIds.filter(function (runId) {
        return String(runMap[runId].kind) === "peninsula";
      }).length;
      if (type.indexOf("peninsula_") === 0) {
        if (peninsulaCount !== 1 || runIds.filter(function (runId) {
          return String(runMap[runId].kind) === "wall";
        }).length !== 1) {
          throw new Error("Free Design join " + id +
            " must connect one wall run to one peninsula run.");
        }
      }
      if (!raw.run_ends || typeof raw.run_ends !== "object" ||
          Array.isArray(raw.run_ends)) {
        throw new Error("Free Design join " + id + " is missing run_ends.");
      }
      var ends = {};
      runIds.forEach(function (runId) {
        var ending = raw.run_ends[runId] == null ? "" :
          String(raw.run_ends[runId]).trim();
        var allowed = type === "peninsula_tee" &&
          String(runMap[runId].kind) === "wall" ? ["middle"] : ["start", "end"];
        if (allowed.indexOf(ending) < 0) {
          throw new Error("Free Design join " + id + " has an invalid run end.");
        }
        ends[runId] = ending;
      });
      var rawLevels = raw.levels;
      if (!rawLevels || typeof rawLevels !== "object" || Array.isArray(rawLevels) ||
          !Object.keys(rawLevels).length) {
        throw new Error("Free Design join " + id + " must declare a level.");
      }
      var levels = {};
      Object.keys(rawLevels).forEach(function (level) {
        if (["base", "wall"].indexOf(level) < 0) {
          throw new Error("Free Design join " + id + " has an unknown level.");
        }
        var body = rawLevels[level];
        if (!body || typeof body !== "object" || Array.isArray(body) ||
            !body.takeoff_mm || typeof body.takeoff_mm !== "object" ||
            Array.isArray(body.takeoff_mm)) {
          throw new Error("Free Design join " + id + " level " + level +
            " is missing takeoff_mm.");
        }
        if (runIds.some(function (runId) {
          return !(runMap[runId].levels && runMap[runId].levels[level]);
        })) {
          throw new Error("Free Design join " + id + " declares an unavailable level.");
        }
        var takeoffs = {};
        runIds.forEach(function (runId) {
          var amount = contractNumber(body.takeoff_mm[runId]);
          if (!isFinite(amount) || amount < 0 || amount > MAX_RUN_LENGTH_MM) {
            throw new Error("Free Design join " + id + " has an unsafe takeoff.");
          }
          takeoffs[runId] = amount;
        });
        levels[level] = clone(body);
        levels[level].takeoff_mm = takeoffs;
      });
      if (!levels.base) {
        throw new Error("Free Design join " + id + " must declare a base level.");
      }
      var normalized = clone(raw);
      normalized.id = id;
      normalized.type = type;
      normalized.run_ids = runIds;
      normalized.run_ends = ends;
      normalized.levels = levels;
      if (type === "peninsula_tee") {
        var parentId = runIds.filter(function (runId) {
          return String(runMap[runId].kind) === "wall";
        })[0];
        var attachment = raw.attachment_mm;
        if (attachment && typeof attachment === "object" && !Array.isArray(attachment)) {
          attachment = attachment[parentId];
        }
        attachment = contractNumber(attachment);
        var parentLength = contractNumber(runMap[parentId].clear_length_mm);
        if (!isFinite(attachment) || attachment <= 0 || attachment >= parentLength) {
          throw new Error("Free Design join " + id + " has an unsafe attachment.");
        }
        normalized.attachment_mm = {};
        normalized.attachment_mm[parentId] = attachment;
      }
      return normalized;
    });
  }

  function sceneFromRecipe(recipe) {
    var source = clone(recipe || {});
    if (!Array.isArray(source.runs) || !source.runs.length) {
      throw new Error("Free Design needs at least one room run.");
    }
    if (source.runs.length > MAX_RUNS) {
      throw new Error("Free Design supports at most 16 runs.");
    }
    if (source.open_regions != null &&
        (!Array.isArray(source.open_regions) || source.open_regions.length > MAX_OPEN_REGIONS)) {
      throw new Error("Free Design supports at most 2000 dismissed recommendation regions.");
    }
    if (source.build_settings != null &&
        (typeof source.build_settings !== "object" || Array.isArray(source.build_settings))) {
      throw new Error("Free Design build_settings must be an object.");
    }
    var rawSettings = source.build_settings || {};
    if (rawSettings.builder_options != null &&
        (typeof rawSettings.builder_options !== "object" ||
         Array.isArray(rawSettings.builder_options))) {
      throw new Error("Free Design builder_options must be an object.");
    }
    ["room_input", "provenance"].forEach(function (key) {
      if (source[key] != null &&
          (typeof source[key] !== "object" || Array.isArray(source[key]))) {
        throw new Error("Free Design " + key + " must be an object.");
      }
    });
    if (source.joins != null &&
        (!Array.isArray(source.joins) || source.joins.length > MAX_JOINS)) {
      throw new Error("Free Design supports at most " + MAX_JOINS + " joins.");
    }
    if (Array.isArray(source.joins)) {
      source.joins.forEach(function (join, index) {
        if (!join || typeof join !== "object" || Array.isArray(join)) {
          throw new Error("Free Design join " + (index + 1) + " must be an object.");
        }
      });
    }
    var resolved = normalizeResolvedDimensions(rawSettings.resolved_dimensions);
    var scene = {
      schema_id: SCHEMA_ID,
      scene_version: SCENE_VERSION,
      category: "Freeform Kitchen",
      name: "Freeform Kitchen",
      shape: sourceShapeValue(source),
      build_settings: clone(source.build_settings || {}),
      runs: [],
      placements: [],
      guides: [],
      open_regions: [],
      joins: [],
      room_input: clone(source.room_input || {}),
      // Keep ordinary planner provenance such as layout preferences and source
      // identity while restating only the free-design transition itself.
      provenance: Object.assign({}, clone(source.provenance || {}), {
        source: "configurator_scratch_reconstruction",
        source_recipe_schema: source.schema_id || "",
        scene_mode: "freeform"
      })
    };
    scene.build_settings.resolved_dimensions = resolved;
    var seenRunIds = [];
    (source.runs || []).forEach(function (raw, index) {
      if (!raw || typeof raw !== "object" || Array.isArray(raw)) {
        throw new Error("Free Design run " + (index + 1) + " must be an object.");
      }
      var run = clone(raw);
      // An Auto island is furniture composed from its own recipe, not room
      // topology. Turning it into a wall created a fictitious drop run in Free
      // Design after the island itself had been discarded.
      if (run.kind === "island") return;
      run.id = run.id == null ? "R" + (index + 1) : String(run.id).trim();
      if (!run.id) run.id = "R" + (index + 1);
      if (seenRunIds.indexOf(run.id) >= 0) {
        throw new Error("Duplicate Free Design run id " + run.id + ".");
      }
      seenRunIds.push(run.id);
      if (run.kind == null) {
        run.kind = "wall";
      } else {
        run.kind = String(run.kind).trim();
        if (["wall", "peninsula"].indexOf(run.kind) < 0) {
          throw new Error("Free Design run " + run.id +
            " has an unknown kind " + JSON.stringify(run.kind) + ".");
        }
      }
      var direction = vector2(run.direction, [1, 0],
        "Free Design run " + run.id + " direction");
      var normal = vector2(run.room_facing_normal,
        [direction[1], -direction[0]],
        "Free Design run " + run.id + " room-facing normal");
      var cross = normal[0] * direction[1] - normal[1] * direction[0];
      if (Math.abs(cross - 1) > 0.001) {
        throw new Error("Free Design run " + run.id +
          " has a room-facing normal on the wrong side of the run.");
      }
      run.direction = direction;
      run.room_facing_normal = normal;
      run.origin_mm = point2(run.origin_mm, [0, 0],
        "Free Design run " + run.id + " origin");
      var normalStatus = run.room_facing_normal_status == null
        ? "inferred" : String(run.room_facing_normal_status).trim();
      if (AUDIT_STATUSES.indexOf(normalStatus) < 0) {
        throw new Error("Free Design run " + run.id +
          " has an unknown room-facing-normal status.");
      }
      run.room_facing_normal_status = normalStatus;
      run.clear_length_mm = sourcePositive(run.clear_length_mm, 3000,
        "Free Design run length for " + run.id);
      ["start_clearance_mm", "end_clearance_mm"].forEach(function (key) {
        if (run[key] == null) return;
        if ((typeof run[key] !== "number" && typeof run[key] !== "string") ||
            (typeof run[key] === "string" && !run[key].trim())) {
          throw new Error("Free Design source run has an unsafe structural clearance.");
        }
        var clearance = contractNumber(run[key]);
        if (!isFinite(clearance) || clearance < 0 || clearance > MAX_RUN_LENGTH_MM) {
          throw new Error("Free Design source run has an unsafe structural clearance.");
        }
        run[key] = clearance;
      });
      // A source recipe can reserve a terminal for walls, fillers, or another
      // architectural constraint even when there is no join at that end.
      // Converting to Free Design must preserve that reservation, while also
      // promoting it when the join's structural takeoff is larger.
      run.start_clearance_mm = Math.max(
        nonnegative(run.start_clearance_mm, 0), takeoff(source, run, "start")
      );
      run.end_clearance_mm = Math.max(
        nonnegative(run.end_clearance_mm, 0), takeoff(source, run, "end")
      );
      ["start", "end"].forEach(function (end) {
        var wall = takeoff(source, run, end, "wall");
        if (wall != null) run["wall_" + end + "_clearance_mm"] = wall;
      });
      if (run.levels != null &&
          (typeof run.levels !== "object" || Array.isArray(run.levels))) {
        throw new Error("Free Design run " + run.id + " levels must be an object.");
      }
      run.levels = run.levels || {};
      if (run.levels.base != null &&
          (typeof run.levels.base !== "object" || Array.isArray(run.levels.base))) {
        throw new Error("Free Design run " + run.id + " base level must be an object.");
      }
      if (run.levels.wall != null &&
          (typeof run.levels.wall !== "object" || Array.isArray(run.levels.wall))) {
        throw new Error("Free Design run " + run.id + " wall level must be an object.");
      }
      run.levels.base = run.levels.base || {};
      run.levels.base.cabinet_depth_mm = sourcePositive(
        run.levels.base.cabinet_depth_mm,
        Number(resolved.cabinet_depth_mm),
        "Free Design run " + run.id + " base depth"
      );
      run.levels.base.module_ids_start_to_end = [];
      run.levels.base.spans_mm = [];
      if (run.kind === "peninsula" && run.levels.wall != null) {
        throw new Error("Free Design peninsula runs cannot declare a wall level.");
      }
      if (run.kind === "wall" || run.levels.wall) {
        run.levels.wall = run.levels.wall || {};
        run.levels.wall.mount_height_mm = sourcePositive(
          run.levels.wall.mount_height_mm,
          Number(resolved.wall_mount_height_mm),
          "Free Design run " + run.id + " wall mount height"
        );
        var wallClearance = run.levels.wall.mount_height_mm -
          positive(resolved.base_height_mm, 880) -
          positive(resolved.worktop_thickness_mm, 38);
        if (wallClearance + 0.001 <
            positive(resolved.min_wall_mount_clearance_above_worktop_mm, 500)) {
          throw new Error("Free Design run " + run.id +
            " mounts its wall band below the minimum worktop clearance.");
        }
        run.levels.wall.module_ids_start_to_end = [];
        run.levels.wall.spans_mm = [];
      }
      if (run.kind === "peninsula") {
        var rawBackTreatment = run.back_treatment;
        var backTreatment = rawBackTreatment == null ||
          !String(rawBackTreatment).trim() ? "panel" : String(rawBackTreatment).trim();
        if (PENINSULA_BACK_TREATMENTS.indexOf(backTreatment) < 0) {
          throw new Error("Free Design peninsula run " + run.id +
            " has an unknown back treatment.");
        }
        var rawExposedEnd = run.exposed_end;
        var exposedEnd = rawExposedEnd == null ||
          !String(rawExposedEnd).trim() ? "finished_panel" : String(rawExposedEnd).trim();
        if (PENINSULA_EXPOSED_ENDS.indexOf(exposedEnd) < 0) {
          throw new Error("Free Design peninsula run " + run.id +
            " has an unknown exposed end.");
        }
        run.back_treatment = backTreatment;
        run.exposed_end = exposedEnd;
        run.seating_overhang_mm = sourceNonnegative(
          run.seating_overhang_mm, 0, "Free Design peninsula run " + run.id +
          " seating overhang"
        );
      }
      scene.runs.push(run);
    });
    if (!scene.runs.length) {
      throw new Error("Free Design needs a wall or peninsula room run.");
    }
    scene.open_regions = normalizeSourceOpenRegions(source.open_regions, scene.runs);
    scene.joins = normalizeSourceJoins(source.joins, scene.runs);
    scene.guides = makeGuides(scene);
    return scene;
  }

  function makeGuides(scene) {
    var out = [];
    var d = dims(scene);
    if ((scene && scene.runs || []).length > MAX_RUNS) {
      throw new Error("Free Design supports at most 16 runs.");
    }
    (scene && scene.runs || []).forEach(function (run) {
      var start = nonnegative(run.start_clearance_mm, 0);
      var clearLength = number(run.clear_length_mm, 0);
      var endClearance = nonnegative(run.end_clearance_mm, 0);
      if (clearLength <= 0 || clearLength > MAX_RUN_LENGTH_MM ||
          start > MAX_RUN_LENGTH_MM || endClearance > MAX_RUN_LENGTH_MM ||
          start + endClearance > clearLength + 0.1) {
        throw new Error("Free Design contains an unsafe run extent.");
      }

      var levels = run.kind === "wall" ? ["base", "wall"] : ["base"];
      var wallHeight = Math.max(800, positive(d.wall_cabinet_height_mm, 800));
      levels.forEach(function (level) {
        var start = bandClearance(run, level, "start");
        var end = clearLength - bandClearance(run, level, "end");
        // Placement is snapped to a 25 mm grid. Round a structural clearance
        // UP to that same grid so accepting the first visible recommendation
        // cannot snap backwards into the protected corner and be refused.
        var cursor = Math.ceil((start - 0.000001) / 25) * 25;
        while (cursor < end - 0.1) {
          var width = Math.min(600, end - cursor);
          var wall = level === "wall";
          out.push({
            id: "Z" + (out.length + 1),
            run_id: run.id,
            level: level,
            position_mm: cursor,
            width_mm: width,
            height_mm: wall ? wallHeight : positive(d.base_height_mm, 880),
            depth_mm: wall ? positive(d.wall_cabinet_depth_mm, 389) : positive(d.cabinet_depth_mm, 619),
            guide_role: width < 599.9 ? "remainder" : "standard",
            recommended_kind: width < 599.9 ? "filler" : "cabinet"
          });
          cursor += width;
        }
      });
    });
    return out;
  }

  function guideCompatibleWithPlacement(guide, entry) {
    if (!entry || String(entry.front || "") === "open") return false;
    if (String(entry.run_id) !== String(guide.run_id)) return false;
    var levels = occupiedLevels(entry);
    return levels.indexOf(String(guide.level)) >= 0;
  }

  function subtractGuideInterval(intervals, cutStart, cutEnd) {
    if (cutEnd <= cutStart + 0.1) return intervals;
    var out = [];
    intervals.forEach(function (interval) {
      var start = interval[0], finish = interval[1];
      if (cutEnd <= start + 0.1 || cutStart >= finish - 0.1) {
        out.push([start, finish]);
        return;
      }
      var leftEnd = Math.min(cutStart, finish);
      if (leftEnd - start > 0.1) out.push([start, leftEnd]);
      var rightStart = Math.max(cutEnd, start);
      if (finish - rightStart > 0.1) out.push([rightStart, finish]);
    });
    return out;
  }

  function uniqueGuideId(preferred, used, fallback) {
    var base = /^[A-Z]+\d+$/.test(String(preferred || "")) ?
      String(preferred) : String(fallback);
    var candidate = base, suffix = 2;
    while (used[candidate]) {
      candidate = base + suffix;
      suffix += 1;
    }
    used[candidate] = true;
    return candidate;
  }

  // Mirrors the Ruby preview split. The browser needs the same fragment ids
  // so a right-click on a green residual can resolve back to its run, level,
  // position, and exact width without making the preview geometry authoritative.
  function guideFragments(scene) {
    // Guides are display-only derivations of runs, clearances and placements;
    // a persisted/imported guide array can be stale or hostile. Recompute the
    // source grid just as the Ruby boundary does instead of allowing an old
    // guide to hide or invent a drop target.
    var sourceGuides = makeGuides(scene);
    var placements = scene && scene.placements || [];
    var out = [], used = {}, remainderIndex = 0;
    sourceGuides.forEach(function (guide) {
      var start = number(guide.position_mm, 0);
      var width = positive(guide.width_mm, 0);
      var finish = start + width;
      if (width <= 0) return;
      var intervals = [[start, finish]];
      (scene && scene.open_regions || []).forEach(function (region) {
        if (!region || String(region.run_id) !== String(guide.run_id) ||
            String(region.level) !== String(guide.level)) return;
        intervals = subtractGuideInterval(
          intervals,
          number(region.position_mm, 0),
          number(region.position_mm, 0) + positive(region.width_mm, 0)
        );
      });
      placements.forEach(function (entry) {
        if (!guideCompatibleWithPlacement(guide, entry)) return;
        intervals = subtractGuideInterval(
          intervals,
          number(entry.position_mm, 0),
          number(entry.position_mm, 0) + positive(entry.width_mm, 600)
        );
      });
      intervals.forEach(function (interval) {
        var position = interval[0], end = interval[1], fragmentWidth = end - position;
        if (fragmentWidth <= 0.1) return;
        var sourceRemainder = String(guide.guide_role || "") === "remainder" || width < 599.9;
        var untouched = Math.abs(position - start) <= 0.1 &&
          Math.abs(fragmentWidth - width) <= 0.1;
        var remainder = sourceRemainder || !untouched;
        if (remainder) remainderIndex += 1;
        var preferred = remainder ? "ZR" + remainderIndex : String(guide.id || "");
        var fallback = remainder ? "ZR" + remainderIndex : "Z" + (out.length + 1);
        var fragment = clone(guide);
        fragment.id = uniqueGuideId(preferred, used, fallback);
        fragment.source_guide_id = String(guide.id || "");
        fragment.position_mm = position;
        fragment.width_mm = fragmentWidth;
        fragment.guide_role = remainder ? "remainder" : "standard";
        fragment.recommended_kind = remainder ? "filler" : "cabinet";
        out.push(fragment);
      });
    });
    return out;
  }

  // Return the base-band cuts under a wall guide when they cover that guide
  // continuously. This is what lets a 600 mm upper recommendation offer a
  // matching 400 + 200 split when the base cabinets below already have that
  // seam. Tall placements count because they occupy the base band too.
  function baseMatchSegments(scene, guide) {
    if (!guide || String(guide.level) !== "wall") return [];
    var start = number(guide.position_mm, 0);
    var finish = start + positive(guide.width_mm, 0);
    var entries = (scene && scene.placements || []).filter(function (entry) {
      if (String(entry.run_id) !== String(guide.run_id) ||
          String(entry.front || "") === "open") return false;
      var levels = occupiedLevels(entry);
      return levels.indexOf("base") >= 0;
    }).map(function (entry) {
      var first = number(entry.position_mm, 0);
      var last = first + positive(entry.width_mm, 600);
      return { start: first, finish: last };
    }).filter(function (entry) {
      return entry.finish > start + 0.1 && entry.start < finish - 0.1;
    }).sort(function (a, b) { return a.start - b.start || a.finish - b.finish; });

    var cursor = start, segments = [];
    entries.forEach(function (entry) {
      if (entry.start > cursor + 0.1) return;
      var first = Math.max(cursor, entry.start, start);
      var last = Math.min(entry.finish, finish);
      if (last <= cursor + 0.1) return;
      if (first > cursor + 0.1) return;
      segments.push({ position_mm: first, width_mm: last - first });
      cursor = Math.max(cursor, last);
    });
    return cursor >= finish - 0.1 && segments.length > 1 ? segments : [];
  }

  // Accessories that are real run members carry their own planning role and
  // geometry. Mirrors DM_ACCESSORY_MODULES in app.js â€” keep the two in step.
  var ACCESSORY_MODULES = {
    filler: { kind: "filler", level: "base" },
    plinth_panel: { kind: "plinth", level: "base" },
    open_shelf: { kind: "open_shelf", level: "wall" },
    freestanding_fridge_836: { kind: "refrigeration", level: "tall" },
    freestanding_fridge_top_freezer_700: { kind: "refrigeration", level: "tall" },
    freestanding_fridge_bottom_freezer_595: { kind: "refrigeration", level: "tall" },
    freestanding_cooker_600: { kind: "oven", level: "base" },
    freestanding_washing_machine_600: { kind: "laundry", level: "base" },
    wall_mounted_hood_598: { kind: "hood", level: "wall" }
  };

  function accessoryModule(card) {
    var accessory = ACCESSORY_MODULES[String(card && card.front || "")] || null;
    // `open_shelf` on a Wall card is a doorless cabinet; only the catalog's
    // Accessories card is the thin standalone shelf product.
    return accessory && String(card && card.category || "") === "Accessories"
      ? accessory : null;
  }

  function ovenModelReference(reference) {
    var modelId = typeof reference === "string" ? reference
      : (reference && reference.id ? reference.id : "generic_oven_600");
    if (modelId === "generic_combi_microwave_595") {
      modelId = "built_in_combi_microwave_595";
    }
    if (modelId !== "generic_oven_600" && modelId !== "built_in_combi_microwave_595") {
      modelId = "generic_oven_600";
    }
    var out = { id: modelId, version: 1 };
    if (reference && typeof reference === "object" && reference.source) {
      out.source = String(reference.source);
    }
    return out;
  }

  function cardLevel(card) {
    var accessory = accessoryModule(card);
    if (accessory) return accessory.level;
    var wall = !!card && (card.category === "Wall" ||
      legacyBooleanValue(card.wall, false));
    if (wall) return "wall";
    return card && (card.category === "Tall" || card.front === "fridge_freezer") ? "tall" : "base";
  }

  function finishingPartsFromCard(scene, entry, card) {
    var opts = card && card.opts && typeof card.opts === "object" ? card.opts : {};
    var fixed = ["under_counter_fridge", "freestanding_fridge_836", "freestanding_fridge_top_freezer_700", "freestanding_fridge_bottom_freezer_595", "freestanding_cooker_600",
      "freestanding_washing_machine_600", "wall_mounted_hood_598"]
      .indexOf(String(entry.front || "")) >= 0;
    var structural = ["corner", "blind_corner", "filler", "panel", "plinth", "hood", "worktop"]
      .indexOf(String(entry.kind || "")) >= 0;
    var sideCapable = !fixed && !structural && ["base", "wall", "tall"]
      .indexOf(String(entry.level || "")) >= 0;
    function side(value) {
      value = String(value || "none");
      return sideCapable && ["none", "end", "cover"].indexOf(value) >= 0
        ? value : "none";
    }
    function bounded(value, fallback, minimum, maximum) {
      value = number(value, fallback);
      return Math.min(Math.max(value, minimum), maximum);
    }
    var d = dims(scene);
    var parts = {
      left_side: side(opts.left_side_panel),
      right_side: side(opts.right_side_panel),
      panel_thickness_mm: bounded(opts.finish_panel_thickness,
        positive(d.front_thickness_mm, 19), 10, 40),
      upstand: sideCapable && entry.level === "base" &&
        legacyBooleanValue(opts.upstand, false),
      upstand_height_mm: bounded(opts.upstand_height, 100, 30, 600),
      upstand_thickness_mm: bounded(opts.upstand_thickness, 20, 5, 50)
    };
    return parts.left_side !== "none" || parts.right_side !== "none" || parts.upstand
      ? parts : null;
  }

  function placementFromCard(scene, card, id) {
    var d = dims(scene);
    var cardOpts = card && card.opts && typeof card.opts === "object" ? card.opts : {};
    function cardOption(key, fallback) {
      if (Object.prototype.hasOwnProperty.call(cardOpts, key) && cardOpts[key] != null) {
        return cardOpts[key];
      }
      return card && card[key] != null ? card[key] : fallback;
    }
    function cardDimension(mmKey, displayKey, fallback) {
      var rawMm = cardOption(mmKey, null);
      if (rawMm != null) {
        var mm = contractNumber(rawMm);
        if (isFinite(mm) && mm > 0) return mm;
      }
      var rawDisplay = cardOption(displayKey, null);
      if (rawDisplay != null && typeof global.KCSUnitToMm === "function") {
        var converted = contractNumber(global.KCSUnitToMm(rawDisplay));
        if (isFinite(converted) && converted > 0) return converted;
      }
      return fallback;
    }
    var level = cardLevel(card || {});
    var front = String(card && card.front || "door");
    var rowPreset = front === "custom" || front === "display";
    var wall = level === "wall";
    var tall = level === "tall";
    var isSink = !!(card && card.opts &&
      legacyBooleanValue(card.opts.sink, false)) ||
      /sink/i.test(String(card && card.key || ""));
    var accessory = accessoryModule(card);
    var kind = accessory ? accessory.kind :
      front === "fridge_freezer" ? "refrigeration" :
      front === "built_in_dishwasher_598" ? "dishwasher" :
      front === "under_counter_fridge" ? "refrigeration" :
      front === "pullout_waste_sorting_600" ? "waste" :
      front === "under_sink_waste_sorting_600" ? "sink" :
      front === "wall_mounted_hood_598" ? "hood" :
      front === "blind" ? "blind_corner" :
      (front === "oven_housing" || front === "oven_micro") ? "oven" :
      (isSink && !wall && !tall) ? "sink" : "storage";
    var widthMm = front === "freestanding_fridge_836"
      ? FREESTANDING_FRIDGE_836_SLOT_WIDTH_MM
      : front === "freestanding_fridge_top_freezer_700"
        ? FREESTANDING_FRIDGE_TOP_FREEZER_700_SLOT_WIDTH_MM
      : front === "freestanding_fridge_bottom_freezer_595"
        ? FREESTANDING_FRIDGE_BOTTOM_FREEZER_595_SLOT_WIDTH_MM
        : cardDimension("wmm", "dw", 600);
    var heightMm = accessory ? cardDimension("hmm", "dh", 880) :
      wall ? cardDimension("hmm", "dh", positive(d.wall_cabinet_height_mm, 800)) :
      tall ? (rowPreset || front === "fridge_freezer" || front === "pantry_pullout"
        ? cardDimension("hmm", "dh", positive(d.tall_height_mm, 2100))
        : positive(d.tall_height_mm, 2100)) :
      (rowPreset
        ? cardDimension("hmm", "dh", positive(d.base_height_mm, 880))
        : positive(d.base_height_mm, 880));
    var depthMm = accessory ? cardDimension("dmm", "dd", wall ? 389 : 619) :
      wall ? cardDimension("dmm", "dd", positive(d.wall_cabinet_depth_mm, 389)) :
      positive(d.cabinet_depth_mm, 619);
    var entry = {
      id: String(id || "F1"),
      run_id: null,
      level: level,
      kind: kind,
      front: front,
      width_mm: widthMm,
      // An accessory keeps its catalog height and depth; the band defaults
      // below would inflate a plinth panel or a shelf into a base cabinet.
      height_mm: heightMm,
      depth_mm: depthMm,
      drawers: front === "pantry_pullout" ? 0 :
        number(card && card.drawers,
          ["drawers", "pantry"].indexOf(front) >= 0 ? 3 :
            (["oven_housing", "oven_micro"].indexOf(front) >= 0 ? 2 : 0)),
      drawer_profile: front === "drawers"
        ? String(cardOption("drawer_profile", "") || "") || "equal" : null,
      shelves: (accessory || front === "drawers" || front === "pantry_pullout" || front === "built_in_dishwasher_598" ||
        front === "under_counter_fridge" ||
        front === "pullout_waste_sorting_600" ||
        front === "under_sink_waste_sorting_600") ? 0 :
        number(cardOption("shelves", 1), 1),
      position_mm: 0
    };
    if (front === "blind") {
      var blindDoorValue = cardOption("blind_door_width", null);
      if (blindDoorValue == null) {
        blindDoorValue = cardOption("blind_door_width_mm", null);
      }
      var blindDoorNumber = contractNumber(blindDoorValue);
      if (blindDoorValue != null && isFinite(blindDoorNumber) &&
          blindDoorNumber > 0) {
        entry.blind_door_width_mm = blindDoorNumber;
      }
      var productModel = cardOption("product_model", null);
      var blindProfile = cardOption("blind_profile", null);
      if (productModel) entry.product_model = String(productModel);
      if (blindProfile) entry.blind_profile = String(blindProfile);
      [
        ["system_depth_mm", ["system_depth_mm", "system_depth"]],
        ["body_depth_mm", ["body_depth_mm", "body_depth"]],
        ["rail_depth_mm", ["rail_depth_mm", "rail_depth"]],
        ["clearance_width_mm", ["clearance_width_mm", "clearance_width"]],
        ["shelf_width_mm", ["shelf_width_mm", "shelf_width"]],
        ["shelf_depth_mm", ["shelf_depth_mm", "shelf_depth"]],
        ["corner_projection_mm", ["corner_projection_mm", "corner_projection"]],
        ["frame_width_mm", ["corner_frame_width_mm", "frame_width_mm", "corner_frame_width"]],
        ["corner_setback_mm", ["corner_setback_mm", "corner_setback"]],
        ["cover_panel_stock_width_mm", ["cover_panel_stock_width_mm", "cover_panel_stock_width"]],
        ["cover_panel_fixed_width_mm", ["cover_panel_fixed_cut_width_mm", "cover_panel_fixed_width_mm", "cover_panel_fixed_cut_width"]],
        ["filler_depth_mm", ["corner_filler_depth_mm", "filler_depth_mm", "corner_filler_depth"]],
        ["fitting_clearance_mm", ["corner_fitting_clearance_mm", "fitting_clearance_mm", "corner_fitting_clearance"]]
      ].forEach(function (mapping) {
        var value = null;
        mapping[1].some(function (key) {
          value = cardOption(key, null);
          return value != null;
        });
        var numericValue = contractNumber(value);
        if (value != null && isFinite(numericValue)) {
          entry[mapping[0]] = numericValue;
        }
      });
    }
    if (["door", "glass_door", "custom", "display", "pantry", "oven_housing",
         "oven_micro", "fridge_freezer", "blind", "hood_wall_low",
         "hood_wall_high", "under_counter_fridge"].indexOf(front) >= 0) {
      entry.hinge = String(cardOption("hinge", "left")) === "right" ? "right" : "left";
    }
    if (["door", "glass_door", "custom", "display", "pantry", "oven_housing",
         "oven_micro", "hood_wall_low", "hood_wall_high"].indexOf(front) >= 0) {
      var cardDoors = String(cardOption("doors", "auto"));
      entry.doors = ["auto", "single", "double"].indexOf(cardDoors) >= 0
        ? cardDoors : "auto";
    }
    var cardOpen = cardOption("open", null);
    var openAmount = contractNumber(cardOpen);
    if (cardOpen != null && isFinite(openAmount) && front !== "open" &&
        ["filler", "open_shelf", "wall_mounted_hood_598"].indexOf(front) < 0 &&
        ["filler", "panel", "plinth", "worktop", "hood", "open_shelf"].indexOf(kind) < 0) {
      entry.open = Math.max(0, Math.min(100, openAmount));
    }
    if (tall) entry.occupies_levels = ["base", "wall"];
    if ((front === "custom" || front === "display") && Array.isArray(card && card.rows)) {
      entry.rows = card.rows.map(function (row) {
        var normalized = {
          type: String(row.type || "door"),
          height: number(row.height != null ? row.height : row.height_mm, 400)
        };
        if (row.shelves != null) normalized.shelves = number(row.shelves, 0);
        if (row.style) normalized.style = String(row.style);
        return normalized;
      });
    }
    if (front === "hood_wall_low") entry.hood_model = { id: "generic_hood_wall_low", version: 1 };
    if (front === "hood_wall_high") entry.hood_model = { id: "generic_hood_wall_high", version: 1 };
    if (front === "wall_mounted_hood_598") {
      entry.level = "wall";
      entry.kind = "hood";
      entry.width_mm = 600;
      entry.height_mm = 630;
      entry.depth_mm = 471;
      entry.drawers = 0;
      entry.shelves = 0;
      delete entry.hood_model;
    }
    if (front === "freestanding_washing_machine_600") {
      entry.level = "base";
      entry.kind = "laundry";
      entry.width_mm = 600;
      entry.height_mm = 850;
      entry.depth_mm = 659;
      entry.drawers = 0;
      entry.shelves = 0;
      ["rows", "occupies_levels", "mirrors_base_module_id", "appliance_model",
       "fixture_model", "cooktop_model", "hood_model", "waste_model",
       "finishing_parts", "__kcs_hood_restore", "__kcs_sink_stove_restore"]
        .forEach(function (key) { delete entry[key]; });
    }
    if (front === "under_counter_fridge") {
      entry.level = "base";
      entry.kind = "refrigeration";
      entry.width_mm = BAR_FRIDGE_HOST_WIDTH_MM;
      entry.height_mm = Math.max(BAR_FRIDGE_MIN_HEIGHT_MM,
        positive(entry.height_mm, 880));
      entry.depth_mm = Math.max(BAR_FRIDGE_OPENING_DEPTH_MM +
        positive(d.front_thickness_mm, 19), positive(entry.depth_mm, 619));
      entry.drawers = 0;
      entry.shelves = 0;
      entry.hinge = String(cardOption("hinge", "right")) === "left"
        ? "left" : "right";
      entry.open = Math.max(0, Math.min(100, number(cardOption("open", 0), 0)));
      ["doors", "rows", "occupies_levels", "mirrors_base_module_id",
       "appliance_model", "fixture_model", "cooktop_model", "hood_model",
       "waste_model", "finishing_parts"]
        .forEach(function (key) { delete entry[key]; });
    }
    if (kind === "sink") {
      var requestedSink = referenceId(card && card.fixture_model) ||
        referenceId(card && card.sink_model) || referenceId(cardOpts.sink_model);
      entry.fixture_model = { id: normalizeSinkModel(requestedSink), version: 1 };
      if (requestedSink) entry.fixture_model.source = "module_override";
    }
    if (kind === "dishwasher") entry.appliance_model = { id: "generic_dishwasher_598", version: 1 };
    if (front === "fridge_freezer") {
      entry.appliance_model = { id: "integrated_fridge_freezer_540", version: 1 };
    }
    if (front === "oven_housing") entry.appliance_model = ovenModelReference(card && card.appliance_model);
    if (front === "pullout_waste_sorting_600") {
      entry.width_mm = 600;
      entry.drawers = 2;
      entry.waste_model = { id: "generic_waste_sorting_40l", version: 1 };
    }
    if (front === "under_sink_waste_sorting_600") {
      entry.width_mm = 600;
      entry.drawers = 1;
      entry.waste_model = { id: "generic_under_sink_waste_20l", version: 1 };
    }
    // Saved Custom cards may include a fitted cooktop in opts. Keep that
    // attachment when the card's resulting envelope is a valid host; without
    // this, the Catalog preview and the placed Free Design cabinet disagreed.
    var cardCooktop = cardOption("cooktop_model", null);
    var cardCooktopId = referenceId(cardCooktop);
    var cardCooktopModel = MODEL_REQUIREMENTS[cardCooktopId];
    var cardCooktopTolerance = cardCooktopModel &&
      cardCooktopModel.width_tolerance != null
        ? cardCooktopModel.width_tolerance : 0.5;
    var cardCooktopFits = !!cardCooktopModel && cardCooktopModel.role === "hob" &&
      entry.level === "base" && entry.front !== "freestanding_cooker_600" &&
      ["corner", "blind_corner", "filler", "panel", "plinth", "sink",
       "dishwasher", "waste", "laundry", "refrigeration"].indexOf(entry.kind) < 0 &&
      (cardCooktopModel.required_width == null ||
       Math.abs(Number(entry.width_mm) - cardCooktopModel.required_width) <=
         cardCooktopTolerance) &&
      (cardCooktopModel.min_width == null ||
       Number(entry.width_mm) + cardCooktopTolerance >= cardCooktopModel.min_width) &&
      (cardCooktopModel.min_depth == null ||
       Number(entry.depth_mm) + 0.001 >= cardCooktopModel.min_depth);
    if (cardCooktopFits) {
      entry.cooktop_model = { id: cardCooktopId, version: 1 };
      if (cardCooktop && typeof cardCooktop === "object" && cardCooktop.source) {
        entry.cooktop_model.source = String(cardCooktop.source);
      }
    }
    var finishing = finishingPartsFromCard(scene, entry, card);
    if (finishing) entry.finishing_parts = finishing;
    return entry;
  }

  function project(run, point) {
    var origin = run.origin_mm || [0, 0];
    var direction = run.direction || [1, 0];
    var normal = run.room_facing_normal || [0, -1];
    var x = number(point && point[0], 0) - number(origin[0], 0);
    var y = number(point && point[1], 0) - number(origin[1], 0);
    return {
      along: x * number(direction[0], 1) + y * number(direction[1], 0),
      across: x * -number(normal[0], 0) + y * -number(normal[1], -1)
    };
  }

  function nearestRun(scene, point, level) {
    var best = null;
    (scene && scene.runs || []).forEach(function (run) {
      if (level === "wall" && !(run.levels && run.levels.wall)) return;
      if (level !== "wall" && !(run.levels && run.levels.base)) return;
      var p = project(run, point);
      var depth = level === "wall"
        ? number(dims(scene).wall_cabinet_depth_mm, 389)
        : number(dims(scene).cabinet_depth_mm, 619);
      var alongMargin = 350;
      if (p.along < -alongMargin || p.along > number(run.clear_length_mm, 0) + alongMargin) return;
      if (p.across < -250 || p.across > depth + 500) return;
      var score = Math.abs(p.across - depth * 0.5) +
        (p.along < 0 ? -p.along : (p.along > run.clear_length_mm ? p.along - run.clear_length_mm : 0));
      if (!best || score < best.score) best = { run: run, projection: p, score: score };
    });
    return best;
  }

  function snap(value) {
    return Math.round(number(value, 0) / 25) * 25;
  }

  // A cabinet should land on a real cabinet edge when the cursor is close to
  // one. The old target only rounded the cursor to a 25 mm grid, which made a
  // perfectly valid drop leave arbitrary 50--200 mm gaps between neighbours.
  // Keep a modest threshold so a person can still leave intentional space.
  function snapToCabinetEdge(scene, run, entry, desired) {
    var start = bandClearance(run, entry.level, "start");
    var width = positive(entry.width_mm, 600);
    var raw = Math.max(start, snap(desired));
    var anchors = [start, number(run.clear_length_mm, 0) -
      bandClearance(run, entry.level, "end") - width];
    var levels = occupiedLevels(entry);
    (scene && scene.placements || []).forEach(function (other) {
      if (other.id === entry.id || String(other.run_id) !== String(run.id)) return;
      if (!levels.some(function (level) {
        return occupiedLevels(other).indexOf(level) >= 0;
      })) return;
      var left = number(other.position_mm, 0);
      var right = left + positive(other.width_mm, 600);
      anchors.push(left - width, right);
    });

    var threshold = Math.max(75, Math.min(175, width * 0.3));
    var best = raw;
    var bestDistance = threshold + 0.001;
    anchors.forEach(function (anchor) {
      if (!isFinite(anchor) || anchor < start - 0.1) return;
      var candidate = Math.max(start, snap(anchor));
      var distance = Math.abs(candidate - raw);
      if (distance <= threshold && distance < bestDistance) {
        best = candidate;
        bestDistance = distance;
      }
    });
    return best;
  }

  function target(scene, point, entry) {
    if (!safePlacementEnvelope(entry, scene)) return null;
    var hit = nearestRun(scene, point, entry.level);
    if (!hit) return null;
    var run = hit.run;
    var width = positive(entry.width_mm, 600);
    var start = bandClearance(run, entry.level, "start");
    var position = snapToCabinetEdge(
      scene, run, entry, hit.projection.along - width * 0.5
    );
    position = Math.max(start, position);
    var finish = position + width + bandClearance(run, entry.level, "end");
    var terminalBlocked = !isFinite(finish) || finish > MAX_RUN_LENGTH_MM ||
      (finish > number(run.clear_length_mm, 0) + 0.1 && runEndAttached(scene, run.id));
    return {
      run: run,
      run_id: run.id,
      level: entry.level,
      position_mm: position,
      width_mm: width,
      collision: terminalBlocked || collision(scene, Object.assign({}, entry, {
        run_id: run.id, position_mm: position
      }), null)
    };
  }

  function occupiedLevels(entry) {
    var declaredLevel = String(entry && entry.level || "base");
    var levels = declaredLevel === "tall" ? ["base", "wall"] : [declaredLevel];
    var extra = entry && Array.isArray(entry.occupies_levels)
      ? entry.occupies_levels : [];
    extra.forEach(function (level) {
      if (levels.indexOf(String(level)) < 0) levels.push(String(level));
    });
    return levels;
  }

  function footprintRectangle(origin, direction, away, along, width, depthOffset, depth) {
    var start = [number(origin[0], 0) + number(direction[0], 1) * along + away[0] * depthOffset,
      number(origin[1], 0) + number(direction[1], 0) * along + away[1] * depthOffset];
    var alongVector = [number(direction[0], 1) * width, number(direction[1], 0) * width];
    var depthVector = [away[0] * depth, away[1] * depth];
    return [
      start,
      [start[0] + alongVector[0], start[1] + alongVector[1]],
      [start[0] + alongVector[0] + depthVector[0], start[1] + alongVector[1] + depthVector[1]],
      [start[0] + depthVector[0], start[1] + depthVector[1]]
    ];
  }

  function placementFootprints(scene, entry) {
    var run = null;
    (scene && scene.runs || []).some(function (candidate) {
      if (String(candidate.id) !== String(entry && entry.run_id)) return false;
      run = candidate;
      return true;
    });
    if (!run || !entry || String(entry.front || "") === "open") return [];
    var origin = run.origin_mm || [0, 0];
    var direction = run.direction || [1, 0];
    var normal = run.room_facing_normal || [number(direction[1], 0), -number(direction[0], 1)];
    var away = [-number(normal[0], 0), -number(normal[1], -1)];
    var along = number(entry.position_mm, 0);
    var width = positive(entry.width_mm, 600);
    var depth = positive(entry.depth_mm, 619);
    var offset = 0;
    if (String(entry.level || "base") === "wall") {
      var baseDepth = positive(run.levels && run.levels.base &&
        run.levels.base.cabinet_depth_mm, positive(dims(scene).cabinet_depth_mm, 619));
      offset = baseDepth - depth;
    }
    var footprints = [footprintRectangle(
      origin, direction, away, along, width, offset, depth
    )];
    // End/cover panels are real manufactured solids outside the nominal
    // cabinet width. Include their exact plan envelopes so a panel at an
    // inside corner cannot pass through a cabinet on the perpendicular run.
    var finishing = entry.finishing_parts;
    if (finishing && typeof finishing === "object") {
      var thickness = positive(finishing.panel_thickness_mm, 19);
      var frontDepth = positive(dims(scene).front_thickness_mm, 19);
      ["left", "right"].forEach(function (side) {
        var mode = String(finishing[side + "_side"] || "none");
        if (["end", "cover"].indexOf(mode) < 0) return;
        var panelStart = mode === "cover" ? 0 : Math.min(frontDepth, depth);
        var panelDepth = depth - panelStart;
        if (panelDepth <= 0) return;
        footprints.push(footprintRectangle(
          origin, direction, away,
          side === "left" ? along - thickness : along + width,
          thickness, offset + panelStart, panelDepth
        ));
      });
    }
    return footprints;
  }

  function placementVerticalInterval(scene, entry) {
    if (!entry || String(entry.front || "") === "open") return null;
    var run = null;
    (scene && scene.runs || []).some(function (candidate) {
      if (String(candidate.id) !== String(entry.run_id)) return false;
      run = candidate;
      return true;
    });
    if (!run) return null;
    var bottom = 0;
    if (String(entry.level || "base") === "wall") {
      bottom = positive(run.levels && run.levels.wall &&
        run.levels.wall.mount_height_mm,
      positive(dims(scene).wall_mount_height_mm, 1500));
      if (String(entry.front || "") === "wall_mounted_hood_598") {
        var worktopTop = positive(dims(scene).base_height_mm, 880) +
          positive(dims(scene).worktop_thickness_mm, 38);
        bottom = Math.max(bottom, worktopTop + 650);
      }
    }
    return [bottom, bottom + positive(entry.height_mm, 880)];
  }

  function verticalIntervalsOverlap(left, right) {
    return !!left && !!right && left[1] > right[0] + 0.1 &&
      right[1] > left[0] + 0.1;
  }

  function placementCollisionSolids(scene, entry) {
    var vertical = placementVerticalInterval(scene, entry);
    var solids = placementFootprints(scene, entry).map(function (footprint) {
      return { footprint: footprint, vertical: vertical };
    });
    var finishing = entry && entry.finishing_parts;
    if (!finishing || finishing.upstand !== true || !vertical) return solids;

    var run = null;
    (scene && scene.runs || []).some(function (candidate) {
      if (String(candidate.id) !== String(entry.run_id)) return false;
      run = candidate;
      return true;
    });
    if (!run) return solids;
    var depth = positive(entry.depth_mm, 619);
    var thickness = Math.min(positive(finishing.upstand_thickness_mm, 20), depth);
    var origin = run.origin_mm || [0, 0];
    var direction = run.direction || [1, 0];
    var normal = run.room_facing_normal ||
      [number(direction[1], 0), -number(direction[0], 1)];
    var away = [-number(normal[0], 0), -number(normal[1], -1)];
    var bottom = positive(entry.height_mm, 880) +
      positive(dims(scene).worktop_thickness_mm, 38);
    solids.push({
      footprint: footprintRectangle(
        origin, direction, away, number(entry.position_mm, 0),
        positive(entry.width_mm, 600), Math.max(depth - thickness, 0), thickness
      ),
      vertical: [bottom, bottom + positive(finishing.upstand_height_mm, 100)]
    });
    return solids;
  }

  function footprintsOverlap(left, right) {
    if (!left || !right) return false;
    var axes = [];
    [left, right].forEach(function (points) {
      for (var index = 0; index < 2; index++) {
        var edge = [points[index + 1][0] - points[index][0],
          points[index + 1][1] - points[index][1]];
        var length = Math.sqrt(edge[0] * edge[0] + edge[1] * edge[1]);
        if (length > 0.000001) axes.push([-edge[1] / length, edge[0] / length]);
      }
    });
    return axes.every(function (axis) {
      function projection(points) {
        var values = points.map(function (point) {
          return point[0] * axis[0] + point[1] * axis[1];
        });
        return [Math.min.apply(Math, values), Math.max.apply(Math, values)];
      }
      var a = projection(left), b = projection(right);
      return a[1] > b[0] + 0.1 && b[1] > a[0] + 0.1;
    });
  }

  function moduleTouchesJoinBoundary(record, run, ending, reservation) {
    if (!record || !run) return false;
    var position = number(record.position_mm, NaN);
    var width = number(record.width_mm, NaN);
    var length = number(run.clear_length_mm, NaN);
    reservation = number(reservation, NaN);
    if (![position, width, length, reservation].every(isFinite)) return false;
    if (String(ending) === "start") return Math.abs(position - reservation) <= 0.1;
    if (String(ending) === "end") {
      return Math.abs(position + width - (length - reservation)) <= 0.1;
    }
    return false;
  }

  function plannerWallBlindNeighbor(scene, corner, neighbor) {
    if (!corner || String(corner.level || "") !== "wall" ||
        String(corner.kind || "") !== "blind_corner" ||
        String(corner.front || "") !== "blind" ||
        !neighbor || String(neighbor.level || "") !== "wall") return false;
    var cornerRunId = String(corner.run_id || "");
    var neighborRunId = String(neighbor.run_id || "");
    if (!cornerRunId || !neighborRunId || cornerRunId === neighborRunId) return false;
    var runMap = {};
    (scene && scene.runs || []).forEach(function (run) {
      runMap[String(run.id)] = run;
    });
    return (scene && scene.joins || []).some(function (join) {
      var wall = join && join.levels && join.levels.wall;
      var runIds = join && Array.isArray(join.run_ids)
        ? join.run_ids.map(String) : [];
      if (!wall || String(join.type || "") !== "inside_corner" ||
          String(wall.solution || "") !== "blind_corner" ||
          runIds.length !== 2 || runIds.indexOf(cornerRunId) < 0 ||
          runIds.indexOf(neighborRunId) < 0 ||
          String(wall.owner_run_id || "") !== cornerRunId ||
          String(wall.module_id || "") !== String(corner.id || "")) return false;
      var side = number(wall.corner_side_mm, NaN);
      var projection = number(wall.takeoff_mm && wall.takeoff_mm[neighborRunId], NaN);
      // Current wall blind corners carry two independent depth-like datums:
      // the 389 mm body depth used to align ordinary wall cabinetry and the
      // 475 mm installed projection reserved on the perpendicular run. Old
      // recipes have no projection field, so retain their historical behavior
      // by falling back to `depth_mm` instead of inferring the v2 profile.
      var cornerProjection = number(corner.corner_projection_mm, NaN);
      if (!isFinite(cornerProjection) || cornerProjection <= 0) {
        cornerProjection = number(corner.depth_mm, NaN);
      }
      if (!isFinite(side) || side <= 0 || !isFinite(projection) || projection <= 0 ||
          Math.abs(number(corner.width_mm, NaN) - side) > 0.1 ||
          Math.abs(cornerProjection - projection) > 0.1 ||
          number(neighbor.depth_mm, Infinity) > projection + 0.1) return false;
      var ends = join.run_ends || {};
      return moduleTouchesJoinBoundary(
        corner, runMap[cornerRunId], ends[cornerRunId], 0
      ) && moduleTouchesJoinBoundary(
        neighbor, runMap[neighborRunId], ends[neighborRunId], projection
      );
    });
  }

  function structuralWallBlindPair(scene, left, right) {
    return plannerWallBlindNeighbor(scene, left, right) ||
      plannerWallBlindNeighbor(scene, right, left);
  }

  function collision(scene, candidate, ignoreId) {
    var candidateFootprints = placementFootprints(scene, candidate);
    if (!candidateFootprints.length) return false;
    var aLevels = occupiedLevels(candidate);
    return (scene && scene.placements || []).some(function (entry) {
      if (ignoreId && entry.id === ignoreId) return false;
      if (entry.id === candidate.id) return false;
      if (String(entry.front || "") === "open") return false;
      var sharedBand = aLevels.some(function (level) {
        return occupiedLevels(entry).indexOf(level) >= 0;
      });
      var otherFootprints = placementFootprints(scene, entry);
      if (!sharedBand) {
        var candidateSolids = placementCollisionSolids(scene, candidate);
        var otherSolids = placementCollisionSolids(scene, entry);
        return candidateSolids.some(function (leftSolid) {
          return otherSolids.some(function (rightSolid) {
            return verticalIntervalsOverlap(leftSolid.vertical, rightSolid.vertical) &&
              footprintsOverlap(leftSolid.footprint, rightSolid.footprint);
          });
        });
      }
      var structuralWallBlind = structuralWallBlindPair(scene, candidate, entry);
      return candidateFootprints.some(function (left, leftIndex) {
        return otherFootprints.some(function (right, rightIndex) {
          // The planner-owned blind return and its exact adjoining wall body
          // intentionally share one gross envelope. Added side panels and any
          // edited/undeclared geometry still use the normal collision path.
          if (structuralWallBlind && leftIndex === 0 && rightIndex === 0) return false;
          return footprintsOverlap(left, right);
        });
      });
    });
  }

  function runEndAttached(scene, runId) {
    return (scene && scene.joins || []).some(function (join) {
      var end = join && join.run_ends && join.run_ends[String(runId)];
      return end === "end" || end === "both";
    });
  }

  function growRunToFit(scene, entry) {
    var found = false;
    var valid = true;
    (scene && scene.runs || []).forEach(function (run) {
      if (String(run.id) !== String(entry.run_id)) return;
      found = true;
      var finish = number(entry.position_mm, 0) + positive(entry.width_mm, 600) +
        nonnegative(run.end_clearance_mm, 0);
      if (!isFinite(finish) || finish > MAX_RUN_LENGTH_MM) {
        valid = false;
        return;
      }
      var currentLength = number(run.clear_length_mm, 0);
      // Extending the declared end of a joined run disconnects the room graph:
      // its neighbour/peninsula remains at the old endpoint while the cabinet
      // crosses through it. A free terminal can still grow normally; an
      // attached terminal must be resized through Apply shape, which rebuilds
      // every dependent run together.
      if (finish > currentLength + 0.1 && runEndAttached(scene, run.id)) {
        valid = false;
        return;
      }
      if (finish > currentLength) run.clear_length_mm = finish;
    });
    return found && valid;
  }

  function compatibleRun(scene, runId, entry) {
    var target = null;
    (scene && scene.runs || []).forEach(function (run) {
      if (String(run.id) === String(runId)) target = run;
    });
    if (!target || !target.levels) return null;
    if (entry && entry.level === "wall" && !target.levels.wall) return null;
    if (entry && entry.level !== "wall" && !target.levels.base) return null;
    return target;
  }

  function positionClearsRunStart(run, position, level) {
    return isFinite(position) &&
      position >= bandClearance(run, level, "start") - 0.1;
  }

  function pruneOpenRegionsForPlacement(scene, candidate) {
    if (!scene || !candidate || String(candidate.front || "") === "open") return true;
    var levels = occupiedLevels(candidate);
    var cutStart = number(candidate.position_mm, 0);
    var cutFinish = cutStart + positive(candidate.width_mm, 600);
    var next = [];
    (scene.open_regions || []).forEach(function (region) {
      if (!region || String(region.run_id) !== String(candidate.run_id) ||
          levels.indexOf(String(region.level || "base")) < 0) {
        next.push(region);
        return;
      }
      var start = number(region.position_mm, 0);
      var finish = start + positive(region.width_mm, 0);
      if (cutFinish <= start + 0.1 || cutStart >= finish - 0.1) {
        next.push(region);
        return;
      }
      if (cutStart > start + 0.1) {
        var left = clone(region);
        left.width_mm = cutStart - start;
        next.push(left);
      }
      if (cutFinish < finish - 0.1) {
        var right = clone(region);
        right.position_mm = cutFinish;
        right.width_mm = finish - cutFinish;
        next.push(right);
      }
    });
    if (next.length > MAX_OPEN_REGIONS) return false;
    scene.open_regions = next;
    return true;
  }

  function safePlacementEnvelope(entry, scene) {
    return !!entry && !placementContractError(entry, scene) &&
      ["width_mm", "height_mm", "depth_mm"].every(function (key) {
      var value = entry[key];
      return typeof value === "number" && isFinite(value) && value > 0 &&
        value <= MAX_RUN_LENGTH_MM;
    });
  }

  function insert(scene, entry, runId, position) {
    var out = clone(scene);
    var candidate = clone(entry);
    if (!safePlacementEnvelope(candidate, out)) return null;
    var run = compatibleRun(out, runId, candidate);
    if (!run) return null;
    var requestedPosition = contractNumber(position);
    if (!isFinite(requestedPosition)) return null;
    candidate.run_id = runId;
    candidate.position_mm = Math.max(0, snap(requestedPosition));
    if (!positionClearsRunStart(run, candidate.position_mm, candidate.level)) return null;
    if (collision(out, candidate, null)) return null;
    out.placements = (out.placements || []).filter(function (item) { return item.id !== candidate.id; });
    out.placements.push(candidate);
    if (out.placements.length > MAX_PLACEMENTS) return null;
    out.placements.sort(function (a, b) {
      return String(a.run_id).localeCompare(String(b.run_id)) ||
        String(a.level).localeCompare(String(b.level)) ||
        number(a.position_mm, 0) - number(b.position_mm, 0);
    });
    if (!growRunToFit(out, candidate)) return null;
    if (!pruneOpenRegionsForPlacement(out, candidate)) return null;
    out.guides = makeGuides(out);
    return out;
  }

  function move(scene, id, runId, position, precise) {
    var out = clone(scene);
    var candidate = null;
    out.placements.forEach(function (entry) {
      if (entry.id === id) candidate = entry;
    });
    if (!candidate || !safePlacementEnvelope(candidate, out)) return null;
    var run = compatibleRun(out, runId, candidate);
    if (!run) return null;
    var requestedPosition = contractNumber(position);
    if (!isFinite(requestedPosition)) return null;
    candidate.run_id = runId;
    candidate.position_mm = Math.max(0, precise ? requestedPosition : snap(requestedPosition));
    if (!positionClearsRunStart(run, candidate.position_mm, candidate.level)) return null;
    if (collision(out, candidate, id)) return null;
    if (!growRunToFit(out, candidate)) return null;
    if (!pruneOpenRegionsForPlacement(out, candidate)) return null;
    out.guides = makeGuides(out);
    return out;
  }

  // Replace a placement without changing its run or position. The caller is
  // responsible for deciding whether the replacement belongs to the same
  // occupied level bands; this primitive only owns the transactional scene
  // update and collision check.
  function replace(scene, id, entry) {
    var out = clone(scene);
    var current = null;
    (out.placements || []).forEach(function (item) {
      if (item.id === id) current = item;
    });
    if (!current || !entry) return null;

    var candidate = clone(entry);
    if (!safePlacementEnvelope(candidate, out)) return null;
    candidate.id = id;
    candidate.run_id = current.run_id;
    candidate.position_mm = current.position_mm;
    var run = compatibleRun(out, candidate.run_id, candidate);
    if (!run || !positionClearsRunStart(run, candidate.position_mm, candidate.level)) return null;
    out.placements = (out.placements || []).filter(function (item) {
      return item.id !== id;
    });
    if (collision(out, candidate, null)) return null;
    out.placements.push(candidate);
    out.placements.sort(function (a, b) {
      return String(a.run_id).localeCompare(String(b.run_id)) ||
        String(a.level).localeCompare(String(b.level)) ||
        number(a.position_mm, 0) - number(b.position_mm, 0);
    });
    if (!growRunToFit(out, candidate)) return null;
    if (!pruneOpenRegionsForPlacement(out, candidate)) return null;
    out.guides = makeGuides(out);
    return out;
  }

  function remove(scene, ids) {
    var set = {};
    (Array.isArray(ids) ? ids : [ids]).forEach(function (id) { set[id] = true; });
    var out = clone(scene);
    out.placements = (out.placements || []).filter(function (entry) { return !set[entry.id]; });
    // Guides are derived from the current placements. Leaving the old array
    // behind made a removed cabinet's recommendations stay hidden until some
    // unrelated move/insert happened to rebuild them, so the Free Design
    // canvas could show stale occupancy after Remove/Clear.
    out.guides = makeGuides(out);
    return out;
  }

  function reshape(scene, shape, lengths) {
    var out = clone(scene);
    var d = dims(scene);
    function requestedLength(key, fallback) {
      var raw = lengths && lengths[key];
      return raw == null ? fallback : contractNumber(raw);
    }
    var back = requestedLength("back", 3000);
    var leg = requestedLength("leg", 2600);
    var right = requestedLength("right", leg);
    var peninsula = requestedLength("peninsula", 1000);
    if ([back, leg, right, peninsula].some(function (length) {
      return !isFinite(length) || length <= 0 || length > MAX_RUN_LENGTH_MM;
    })) return null;
    function run(id, kind, length, origin, direction, normal) {
      var value = {
        id: id, kind: kind, clear_length_mm: length,
        origin_mm: origin, direction: direction,
        room_facing_normal: normal,
        start_clearance_mm: 0, end_clearance_mm: 0,
        levels: {
          base: { cabinet_depth_mm: positive(d.cabinet_depth_mm, 619),
            module_ids_start_to_end: [], spans_mm: [] }
        }
      };
      if (kind === "wall") {
        value.levels.wall = {
          mount_height_mm: positive(d.wall_mount_height_mm, 1500),
          module_ids_start_to_end: [], spans_mm: []
        };
      }
      return value;
    }
    function insideCorner(id, ownerId, ownerEnd, neighbourId, neighbourEnd) {
      var ends = {}, takeoffs = {};
      ends[ownerId] = ownerEnd;
      ends[neighbourId] = neighbourEnd;
      takeoffs[ownerId] = 0;
      takeoffs[neighbourId] = positive(d.cabinet_depth_mm, 619);
      return {
        id: id,
        type: "inside_corner",
        run_ids: [ownerId, neighbourId],
        run_ends: ends,
        levels: { base: {
          solution: "open_corner",
          owner_run_id: ownerId,
          takeoff_mm: takeoffs
        } }
      };
    }
    var joins = [];
    shape = String(shape || "straight").toLowerCase();
    if (shape === "linear") shape = "straight";
    if (SHAPES.indexOf(shape) < 0) return null;
    if (shape === "l") {
      out.runs = [
        run("A", "wall", back, [0, 0], [1, 0], [0, -1]),
        run("B", "wall", leg, [back, 0], [0, 1], [1, 0])
      ];
      // A reaches the corner; B begins one cabinet depth past it. Without this
      // reservation the first accepted guide on each run occupies the same
      // physical corner square even though same-run collision checks pass.
      out.runs[1].start_clearance_mm = positive(d.cabinet_depth_mm, 619);
      joins = [insideCorner("C1", "A", "end", "B", "start")];
    } else if (shape === "u") {
      out.runs = [
        run("A", "wall", leg, [0, 0], [0, 1], [1, 0]),
        run("B", "wall", back, [back, 0], [-1, 0], [0, 1]),
        run("C", "wall", right, [back, right], [0, -1], [-1, 0])
      ];
      out.runs[1].start_clearance_mm = positive(d.cabinet_depth_mm, 619);
      out.runs[1].end_clearance_mm = positive(d.cabinet_depth_mm, 619);
      joins = [
        insideCorner("C1", "A", "start", "B", "end"),
        insideCorner("C2", "C", "end", "B", "start")
      ];
    } else if (shape === "galley") {
      out.runs = [
        run("A", "wall", back, [0, 0], [1, 0], [0, -1]),
        run("B", "wall", leg, [leg, -1800], [-1, 0], [0, 1])
      ];
    } else if (shape === "g") {
      out.runs = [
        run("A", "wall", leg, [0, 0], [0, 1], [1, 0]),
        run("B", "wall", back, [back, 0], [-1, 0], [0, 1]),
        run("C", "wall", right, [back, right], [0, -1], [-1, 0]),
        run("D", "peninsula", peninsula, [back - peninsula, right], [1, 0], [0, -1])
      ];
      out.runs[1].start_clearance_mm = positive(d.cabinet_depth_mm, 619);
      out.runs[1].end_clearance_mm = positive(d.cabinet_depth_mm, 619);
      joins = [
        insideCorner("C1", "A", "start", "B", "end"),
        insideCorner("C2", "C", "end", "B", "start"),
        {
          id: "P1",
          type: "peninsula_terminal",
          run_ids: ["C", "D"],
          // D runs toward C, so its END is attached and its start is the free
          // end that receives the finished panel.
          run_ends: { C: "start", D: "end" },
          levels: { base: { takeoff_mm: { C: 0, D: 0 }, worktop_strategy: "terminal_panel_plus_slab" } }
        }
      ];
    } else {
      out.runs = [run("A", "wall", back, [0, 0], [1, 0], [0, -1])];
      out.shape = "straight";
    }
    // Corner takeoffs are protected, non-editable run intervals. Refuse the
    // proposed topology before replacing the current document when those two
    // intervals consume more than the run itself. Without this guard a short
    // L/U back was accepted with no usable guides, then failed only when Ruby
    // parsed Save/Generate.
    if (out.runs.some(function (candidateRun) {
      return nonnegative(candidateRun.start_clearance_mm, 0) +
        nonnegative(candidateRun.end_clearance_mm, 0) >
        number(candidateRun.clear_length_mm, 0) + 0.1;
    })) return null;
    out.shape = shape;
    out.placements = [];
    out.open_regions = [];
    // Joins are room topology, not manufactured fillers. Inside-corner joins
    // preserve the reservations above; the G terminal tells Ruby which end of
    // the peninsula is attached and therefore which opposite end gets its
    // finished panel.
    out.joins = joins;
    out.guides = makeGuides(out);
    return out;
  }

  function count(scene) {
    return (scene && scene.placements || []).filter(function (entry) {
      return entry && String(entry.front || "") !== "open";
    }).length;
  }

  global.KCSFreeform = {
    SCHEMA_ID: SCHEMA_ID,
    SCENE_VERSION: SCENE_VERSION,
    MAX_RUN_LENGTH_MM: MAX_RUN_LENGTH_MM,
    MAX_RUNS: MAX_RUNS,
    MAX_PLACEMENTS: MAX_PLACEMENTS,
    MAX_OPEN_REGIONS: MAX_OPEN_REGIONS,
    clone: clone,
    sceneFromRecipe: sceneFromRecipe,
    makeGuides: makeGuides,
    guideFragments: guideFragments,
    baseMatchSegments: baseMatchSegments,
    placementFromCard: placementFromCard,
    project: project,
    nearestRun: nearestRun,
    target: target,
    collision: collision,
    placementContractError: placementContractError,
    insert: insert,
    move: move,
    replace: replace,
    remove: remove,
    reshape: reshape,
    count: count
  };
}(window));
