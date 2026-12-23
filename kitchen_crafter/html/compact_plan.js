/* Compact Plan presentation. Original planner fields and actions retain their
 * identities and listeners; SketchUp remains the only layout canvas. */
(function () {
  "use strict";

  var initialized = false;
  var api;
  var panel;
  var footer;
  var page;
  var pages = {};
  var queued = false;

  function byId(id) { return document.getElementById(id); }
  function make(tag, className, html) {
    var element = document.createElement(tag);
    if (className) element.className = className;
    if (html) element.innerHTML = html;
    return element;
  }
  function icon(name) { return api.icon(name); }
  function setText(element, value) {
    value = String(value == null ? "" : value);
    if (element && element.textContent !== value) element.textContent = value;
  }
  function setHidden(element, hidden) {
    if (element && element.hidden !== hidden) element.hidden = hidden;
  }
  function decorateButton(element, name) {
    if (!element || element.querySelector("svg")) return;
    var caption = element.textContent;
    element.innerHTML = icon(name) + "<span></span>";
    setText(element.querySelector("span"), caption);
  }
  function click(id) {
    var element = byId(id);
    if (element && !element.disabled) element.click();
  }
  function fireChange(element) {
    var event = document.createEvent("HTMLEvents");
    event.initEvent("change", true, false);
    element.dispatchEvent(event);
  }
  function append(parent, id) {
    var element = byId(id);
    if (element) parent.appendChild(element);
    return element;
  }
  function queueSync() {
    if (queued) return;
    queued = true;
    window.setTimeout(function () { queued = false; sync(); }, 0);
  }
  function field(parent, id, caption) {
    var input = byId(id);
    if (!input) return;
    var label = input.parentNode;
    while (label && label.tagName !== "LABEL") label = label.parentNode;
    if (!label) return;
    label.className += " kc-plan-field";
    var heading = label.querySelector("span");
    var hint = label.querySelector(".settings-hint");
    if (hint && !(input.title || input.getAttribute("data-bogdan-tooltip"))) input.title = hint.textContent;
    if (caption && heading) {
      if (heading.firstChild && heading.firstChild.nodeType === 3) {
        heading.firstChild.nodeValue = caption;
      } else {
        heading.insertBefore(document.createTextNode(caption), heading.firstChild);
      }
    }
    parent.appendChild(label);
  }
  function drill(name, title, description, action) {
    var button = make("button", "kc-plan-drill",
      "<span></span><small></small>" + icon("chevron"));
    button.type = "button";
    button.setAttribute("data-plan-page", name);
    setText(button.querySelector("span"), title);
    setText(button.querySelector("small"), description);
    button.addEventListener("click", action || function () {
      api.openPage("plan-" + name, title, pages[name]);
    });
    page.appendChild(button);
    return button;
  }
  function detailPage(name) {
    var element = make("div", "kc-plan-detail");
    element.id = "kcPlan" + name.charAt(0).toUpperCase() + name.slice(1) + "Page";
    element.hidden = true;
    panel.appendChild(element);
    pages[name] = element;
    return element;
  }
  function lineLengths() {
    var shape = String((byId("autoShape") || {}).value || "straight");
    var ids = ["autoRunLength"];
    if (shape !== "straight") ids.push("autoLegB");
    if (shape === "u" || shape === "g") ids.push("autoLegC");
    if (shape === "g") ids.push("autoPeninsulaLength");
    var values = [];
    ids.forEach(function (id) {
      var input = byId(id);
      if (input && Number(input.value) > 0) values.push(input.value);
    });
    var unit = panel.querySelector(".native-settings-compat .u");
    return { count: values.length, text: values.join(" + ") + " " + (unit ? unit.textContent : "mm") };
  }
  function state() {
    var load = byId("loadSelectedLines");
    var create = byId("autoCreate");
    var summary = byId("autoSummary");
    var status = byId("autoPlanStatus");
    var summaryText = summary ? summary.textContent : "";
    var nativeState = window.CM && typeof window.CM.compactPlanState === "function"
      ? window.CM.compactPlanState() : null;
    // A confirmed line selection is not a completed recipe: the planner can
    // still be pending or have failed. Prefer the native state contract over
    // the compatibility button's changing caption.
    var pending = nativeState ? nativeState.pending : !!(load && /Loading/.test(load.textContent)) ||
      /Preparing native recommendation/.test(summaryText);
    var loaded = nativeState ? nativeState.hasRecipe :
      /Recommended set|Manual set|placed.*free/.test(summaryText) || !!(create && !create.disabled);
    var available = nativeState ? nativeState.hasSelectedLines : !!(load &&
      (!load.disabled || /highlighted SketchUp lines/i.test(load.title || load.getAttribute("data-bogdan-tooltip") || "")));
    var error = nativeState ? nativeState.error : status && /\berror\b/.test(status.className) ? status.textContent : "";
    return {
      available: !!available,
      loaded: !!loaded,
      pending: !!pending,
      building: !!(nativeState && nativeState.building),
      buildMessage: nativeState ? String(nativeState.buildMessage || "") : "",
      previewActive: !!(nativeState && nativeState.viewportPreview),
      manual: nativeState ? !!nativeState.manual : /Manual set|placed.*free/.test(summaryText),
      canGenerate: !!(create && !create.disabled),
      update: nativeState ? !!nativeState.editing : !!(create && /Update/.test(create.textContent)),
      status: status ? status.textContent : "",
      error: String(error || "")
    };
  }
  function sync() {
    if (!initialized) return;
    var current = state();
    var shapes = { straight: "Straight run", l: "L-shaped run", u: "U-shaped run", g: "Peninsula run", galley: "Galley runs" };
    var shape = String((byId("autoShape") || {}).value || "straight");
    var heading = byId("kcPlanLineTitle");
    var description = byId("kcPlanLineDescription");
    setText(heading, current.building ? "Building your kitchen" : current.pending ? "Preparing your kitchen layout" :
      current.error && !current.loaded ? "Couldn’t prepare this layout" :
      current.loaded ? (current.available ? (shapes[shape] || "Kitchen run") + " loaded" :
        current.update ? "Selected kitchen loaded" : "Kitchen draft loaded") :
      current.available ? "Selected lines are ready" : "Start with your room outline");
    if (current.available || current.loaded) {
      var lengths = lineLengths();
      setText(description, lengths.count + (lengths.count === 1 ? " line · " : " lines · ") + lengths.text);
      setText(byId("kcPlanLineNote"), current.error || (current.available ?
        "Shape and lengths come from the selection." : "Dimensions come from the loaded kitchen."));
    } else {
      setText(description, "Select connected edges in SketchUp.");
      setText(byId("kcPlanLineNote"), "We’ll use them to fit the kitchen.");
    }
    page.setAttribute("data-lines-ready", String(current.available));
    var selectLines = byId("kitchenSelectLines");
    var load = byId("loadSelectedLines");
    setHidden(selectLines, current.available || current.pending);
    setHidden(load, current.previewActive || (!current.available && !current.pending));
    decorateButton(selectLines, "pointer");
    decorateButton(load, current.loaded ? "check" : "pointer");
    var step = current.loaded ? 5 : 1;
    Array.prototype.forEach.call(page.querySelectorAll(".kc-plan-steps b"), function (item, index) {
      item.className = index + 1 === step ? "active" : "";
      if (index + 1 === step) item.setAttribute("aria-current", "step");
      else item.removeAttribute("aria-current");
    });
    var variant = byId("kcPlanVariant");
    variant.hidden = !current.loaded || current.manual;
    setText(byId("kcPlanVariation"), "Layout " + ((byId("autoSeed") || {}).value || "1"));
    var previous = byId("kcPlanPrevious");
    var next = byId("kcPlanNext");
    var originalNext = byId("autoRegenerate");
    previous.disabled = next.disabled = current.pending || current.manual || !!(originalNext && originalNext.disabled);
    var flip = byId("viewFlipRoomSide");
    if (flip && flip.parentNode) {
      flip.parentNode.hidden = !current.available || flip.hidden;
    }
    setText(byId("kcPlanHelper"), current.manual ?
      "Edit the loaded kitchen in the viewport, or reset to a recommendation." : current.loaded ?
      "Use the viewport to inspect each variation before generating." :
      "Straight, L, U, galley and peninsula shapes are read from selected lines.");
    setText(byId("kcPlanFooterLabel"), current.building ? (current.buildMessage || "Building kitchen…") :
      current.pending ? "Preparing layout…" :
      current.error && !current.loaded ? "Preview needs attention" :
      current.canGenerate || (current.available && current.previewActive) ? (current.update ? "Ready to update" : "Ready to create") : current.loaded ? "Review the layout" :
      current.available ? "Selected lines ready" : "No lines loaded");
    setText(byId("kcPlanFooterMeta"), current.building ? "SketchUp is creating the model" : current.manual ? (current.update ? "Selected kitchen" : "Loaded draft") : current.loaded ?
      "Variation " + ((byId("autoSeed") || {}).value || "1") : "Selected SketchUp edges");
    var action = byId("kcPlanPrimary");
    action.disabled = current.building || current.pending || (current.loaded ? !current.canGenerate : !current.available);
    action.classList.toggle("building", current.building);
    action.setAttribute("aria-busy", String(current.building));
    var label = current.building ? "Building kitchen…" : current.loaded ? (current.update ? "Update kitchen" : "Create kitchen") :
      current.error && current.available ? "Retry line preview" : "Start line preview";
    if (!current.building && !current.loaded && !current.error && current.available && current.previewActive) {
      label = "Create kitchen";
    }
    var html = current.building
      ? '<span class="kc-plan-spinner" aria-hidden="true"></span><span>' + label + "</span>"
      : icon(current.loaded ? "check" : "pointer") + "<span>" + label + "</span>";
    if (action.innerHTML !== html) action.innerHTML = html;
    action.setAttribute("data-plan-action", current.loaded || (current.available && current.previewActive && !current.error) ? "generate" : "preview");
    var column = byId("app-column");
    footer.hidden = !column || column.getAttribute("data-workflow") !== "auto";
    var finish = byId("finishName");
    if (finish) setText(page.querySelector('[data-plan-page="finish"] small'), finish.textContent);
    var applianceModels = byId("showApplianceModels");
    var applianceProxy = byId("kcPlanApplianceModels");
    if (applianceModels && applianceProxy) applianceProxy.checked = applianceModels.checked;
    var resetProxy = byId("kcPlanResetRecommendation");
    var nativeReset = byId("autoUseRecommendation");
    if (resetProxy) resetProxy.disabled = current.pending || !nativeReset || nativeReset.hidden || nativeReset.disabled;
  }
  function init() {
    if (initialized || !window.KCCompact) return;
    api = window.KCCompact;
    panel = byId("autoBuilder");
    if (!panel) return;
    var original = panel.querySelector(".auto-workspace");
    if (!original) return;
    initialized = true;
    original.className += " kc-plan-compat";
    original.hidden = true;
    var oldHeading = original.querySelector(".auto-page-title");
    if (oldHeading) oldHeading.className = "kc-plan-original-title";
    panel.className += " kc-plan-host";
    page = make("div", "kc-plan-page");
    page.innerHTML = '<div class="kc-plan-head"><h2 class="auto-page-title">Kitchen from lines</h2><span>In the model</span></div>' +
      '<div class="kc-plan-steps" aria-label="Kitchen planning steps"><b class="active"><em>1</em>Room lines</b><i></i><b><em>2</em>Appliances</b><i></i><b><em>3</em>Layout</b><i></i><b><em>4</em>Finish</b><i></i><b><em>5</em>Generate</b></div>' +
      '<div class="kc-plan-line-pick"><svg viewBox="0 0 100 56" role="img" aria-label="L-shaped selected SketchUp lines"><path class="kc-plan-line" d="M18 7v38h66" fill="none" stroke-width="2"/><path d="M27 7v29h57" stroke="#c2c9bb" stroke-width="1" fill="none"/><g class="kc-plan-points"><rect x="15" y="4" width="6" height="6"/><rect x="15" y="42" width="6" height="6"/><rect x="81" y="42" width="6" height="6"/></g></svg><b id="kcPlanLineTitle">Start with your room outline</b><p><span id="kcPlanLineDescription">Select connected edges in SketchUp.</span><br><span id="kcPlanLineNote">We’ll use them to fit the kitchen.</span></p><div class="kc-plan-line-buttons"></div></div>' +
      '<div id="kcPlanBasics" class="kc-plan-grid"></div>' +
      '<div id="kcPlanVariant" class="kc-plan-variant" hidden><button id="kcPlanPrevious" type="button" aria-label="Previous layout">' + icon("back") + '</button><span id="kcPlanVariation">Layout 1</span><button id="kcPlanNext" type="button" aria-label="Next layout">' + icon("chevron") + '</button></div>' +
      '<div class="kc-plan-flip" hidden></div><div class="kc-plan-preferences-space"></div>';
    panel.appendChild(page);
    var lineButtons = page.querySelector(".kc-plan-line-buttons");
    append(lineButtons, "kitchenSelectLines");
    append(lineButtons, "loadSelectedLines");
    setText(byId("kitchenSelectLines"), "Select room lines");
    field(byId("kcPlanBasics"), "autoKitchenStyle", "Kitchen style");
    field(byId("kcPlanBasics"), "autoBaseStorageFront", "Base storage fronts");
    append(page.querySelector(".kc-plan-flip"), "viewFlipRoomSide");

    var appliances = detailPage("appliances");
    appliances.innerHTML = '<label class="kc-plan-toggle"><span>Show appliance models<small>Turn off to leave appliance openings visible.</small></span><input id="kcPlanApplianceModels" type="checkbox" checked></label>';
    var applianceGrid = make("div", "kc-plan-grid");
    appliances.appendChild(applianceGrid);
    [
      ["autoFridgeModel", "Refrigerator"], ["autoFridgeSide", "Refrigerator position"],
      ["autoSinkSelection", "Main sink"], ["autoDishwasherPolicy", "Dishwasher"],
      ["autoHoodType", "Extractor"], ["autoTallCabinetPolicy", "Add tall cabinet"],
      ["autoTallCabinetType", "Tall unit type"]
    ].forEach(function (entry) { field(applianceGrid, entry[0], entry[1]); });
    appliances.appendChild(make("p", "kc-plan-helper", "Appliance choices use their existing cabinet families and fit requirements. Cabinet openings and cutouts remain when appliance models are hidden."));

    var layout = detailPage("layout");
    var layoutGrid = make("div", "kc-plan-grid");
    layout.appendChild(layoutGrid);
    [
      ["autoWorkZoneArrangement", "L work-zone arrangement"], ["autoSinkGap", "Fridge / sink spacing"],
      ["autoLayoutPriority", "L-layout priority"], ["autoAisleProfile", "Aisle guideline"],
      ["autoCornerAccess", "Blind wall-corner access"], ["autoOvenGap", "Sink / cooking spacing"]
    ].forEach(function (entry) { field(layoutGrid, entry[0], entry[1]); });
    layout.appendChild(make("div", "kc-plan-notice", icon("check") + "<span>A real storage cabinet always separates the sink and cooking centre on the same run.</span>"));
    layout.appendChild(make("p", "kc-plan-helper", "Preferences choose among valid layouts. Appliance fit and construction rules are retained."));
    var reset = make("button", "kc-plan-secondary kc-plan-reset", "Reset recommendation");
    reset.id = "kcPlanResetRecommendation";
    reset.type = "button";
    reset.addEventListener("click", function () { click("autoUseRecommendation"); });
    layout.appendChild(reset);

    drill("appliances", "Appliances", "Fridge, sink, oven & hood");
    drill("layout", "Layout preferences", "Work zones & spacing");
    drill("finish", "Appearance", "Natural oak", function () { api.openFinish(); });
    drill("interiors", "Interiors", "Off", function () { api.openInteriors(); }).id="kcPlanInteriorsRow";
    drill("construction", "Advanced dimensions", "Panel thicknesses & clearances", function () {
      if (api.openConstruction) api.openConstruction();
    });
    Array.prototype.forEach.call(page.querySelectorAll(".kc-plan-steps b"),function(item,index){
      item.setAttribute("role","button");item.tabIndex=0;
      function activate(){
        if(index===0){var target=page.querySelector(".kc-plan-line-pick");if(target.scrollIntoView)target.scrollIntoView();}
        else if(index===1)api.openPage("plan-appliances","Appliances",pages.appliances);
        else if(index===2)api.openPage("plan-layout","Layout",pages.layout);
        else if(index===3)api.openFinish();
        else byId("kcPlanPrimary").focus();
      }
      item.addEventListener("click",activate);
      item.addEventListener("keydown",function(event){if(event.keyCode===13||event.keyCode===32){event.preventDefault();activate();}});
    });
    var helper = make("p", "kc-plan-helper");
    helper.id = "kcPlanHelper";
    page.appendChild(helper);
    append(page, "autoManualBanner");
    append(page, "autoValidation");

    footer = make("footer", "kc-compact-footer kc-plan-footer");
    footer.id = "kcPlanFooter";
    footer.hidden = true;
    footer.innerHTML = '<div class="kc-plan-footer-meta"><strong id="kcPlanFooterLabel">No lines loaded</strong><span id="kcPlanFooterMeta">Selected SketchUp edges</span></div><button id="kcPlanPrimary" class="kc-plan-primary" type="button" disabled>' + icon("pointer") + '<span>Start line preview</span></button>';
    panel.parentNode.insertBefore(footer, panel.nextSibling);
    byId("kcPlanPrimary").addEventListener("click", function () {
      var current = state();
      if (current.building) return;
      if (current.loaded) click("autoCreate");
      else if (current.error && current.available) click("loadSelectedLines");
      else if (current.available && current.previewActive && window.CM && window.CM.linePreviewToolbarAction) {
        window.CM.linePreviewToolbarAction("generate_selection");
      }
      else click("kitchenSelectLines");
      queueSync();
    });
    byId("kcPlanPrevious").addEventListener("click", function () {
      if (window.CM && window.CM.linePreviewToolbarAction) window.CM.linePreviewToolbarAction("previous");
      queueSync();
    });
    byId("kcPlanNext").addEventListener("click", function () { click("autoRegenerate"); queueSync(); });
    byId("kcPlanApplianceModels").addEventListener("change", function () {
      var input = byId("showApplianceModels");
      if (input) { input.checked = this.checked; fireChange(input); }
    });
    panel.addEventListener("change", queueSync);
    panel.addEventListener("click", queueSync);
    if (window.MutationObserver) {
      var observer = new MutationObserver(queueSync);
      ["loadSelectedLines", "autoCreate", "autoSummary", "autoPlanStatus", "kitchenLineStep", "autoRegenerate", "viewFlipRoomSide", "finishName"].forEach(function (id) {
        var element = byId(id);
        if (element) observer.observe(element, { attributes: true, childList: true, subtree: true, characterData: true });
      });
    }
    if (api.registerWorkflowHook) api.registerWorkflowHook(sync);
    sync();
  }
  window.KCCompactPlan = { init: init, sync: sync };
}());
