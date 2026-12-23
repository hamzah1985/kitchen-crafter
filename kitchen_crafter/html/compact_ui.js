/* Compact production workspace. Native controls are moved, never cloned.
 * Keep adapters ES5-compatible with SketchUp's embedded Chromium. */
(function () {
  "use strict";
  var column = document.getElementById("app-column");
  if (!column) return;
  function byId(id) { return document.getElementById(id); }
  function node(tag, cls, html) { var el = document.createElement(tag); if (cls) el.className = cls; if (html) el.innerHTML = html; return el; }
  function esc(s) { return String(s == null ? "" : s).replace(/&/g,"&amp;").replace(/</g,"&lt;").replace(/"/g,"&quot;"); }
  function setClass(el, name, on) { if (el && el.classList.contains(name) !== !!on) el.classList[on ? "add" : "remove"](name); }
  function trigger(id) { var el = byId(id); if (el && !el.disabled) el.click(); }
  function notify(el, type) { var ev = document.createEvent("HTMLEvents"); ev.initEvent(type || "change", true, false); el.dispatchEvent(ev); }
  function resizeViewer() { window.setTimeout(function () { var ev = document.createEvent("UIEvents"); ev.initUIEvent("resize", true, false, window, 0); window.dispatchEvent(ev); }, 0); }
  var icons = {"grid": "<rect x=\"3\" y=\"3\" width=\"7\" height=\"7\" rx=\"1\"/><rect x=\"14\" y=\"3\" width=\"7\" height=\"7\" rx=\"1\"/><rect x=\"3\" y=\"14\" width=\"7\" height=\"7\" rx=\"1\"/><rect x=\"14\" y=\"14\" width=\"7\" height=\"7\" rx=\"1\"/>", "sliders": "<path d=\"M4 6h6m4 0h6M4 12h12m4 0h0M4 18h3m4 0h9\"/><circle cx=\"12\" cy=\"6\" r=\"2\"/><circle cx=\"18\" cy=\"12\" r=\"2\"/><circle cx=\"9\" cy=\"18\" r=\"2\"/>", "island": "<path d=\"M2 7l3-3h14l3 3v3H2zM4 10v10h16V10M12 10v10M7 13h2m6 0h2\"/>", "plan": "<path d=\"M4 3v17h17M8 3v13h13M3 3h6m12 12v6M3 20l5-4\"/>", "search": "<circle cx=\"10\" cy=\"10\" r=\"6.5\"/><path d=\"m15 15 5 5\"/>", "bookmark": "<path d=\"M6 3h12v18l-6-4-6 4z\"/>", "chevron": "<path d=\"m9 5 7 7-7 7\"/>", "back": "<path d=\"m14 5-7 7 7 7\"/>", "plus": "<path d=\"M12 4v16M4 12h16\"/>", "pointer": "<path d=\"m5 3 14 10-7 1-3 7z\"/>", "settings": "<path d=\"m9 3-1 3-3 1-2 3 2 2-1 3 3 2 1 3h4l1-3 3-1 2-3-2-2 1-3-3-2-1-3z\" transform=\"translate(2 0)\"/><circle cx=\"12\" cy=\"12\" r=\"3\"/>", "more": "<circle cx=\"5\" cy=\"12\" r=\"1\"/><circle cx=\"12\" cy=\"12\" r=\"1\"/><circle cx=\"19\" cy=\"12\" r=\"1\"/>", "minus": "<path d=\"M5 12h14\"/>", "up": "<path d=\"m5 14 7-7 7 7\"/>", "down": "<path d=\"m5 10 7 7 7-7\"/>", "trash": "<path d=\"M4 6h16M9 6V3h6v3M6 6l1 15h10l1-15M10 10v7m4-7v7\"/>", "check": "<path d=\"m5 12 5 5L20 7\"/>", "upload": "<path d=\"M12 16V3m-5 5 5-5 5 5M4 15v6h16v-6\"/>", "base": "<path d=\"M4 4h16v14H4zM3 18h18M7 18v3m10-3v3\"/>", "cube": "<path d=\"m12 2 10 5v10l-10 5L2 17V7zm0 10L2 7m10 5 10-5M12 12v10M7 4.5l10 5v5l-5 2.5\"/>"};
  icons.settings = "<path d=\"M9.671 4.136a2.34 2.34 0 0 1 4.659 0 2.34 2.34 0 0 0 3.319 1.915 2.34 2.34 0 0 1 2.33 4.033 2.34 2.34 0 0 0 0 3.831 2.34 2.34 0 0 1-2.33 4.033 2.34 2.34 0 0 0-3.319 1.915 2.34 2.34 0 0 1-4.659 0 2.34 2.34 0 0 0-3.32-1.915 2.34 2.34 0 0 1-2.33-4.033 2.34 2.34 0 0 0 0-3.831A2.34 2.34 0 0 1 6.35 6.051a2.34 2.34 0 0 0 3.319-1.915\"/><circle cx=\"12\" cy=\"12\" r=\"3\"/>";
  function icon(name) { return '<svg class="kc-ic" viewBox="0 0 24 24" aria-hidden="true">' + (icons[name] || icons.chevron || '') + '</svg>'; }
function cabinetSVG(front,color,large,drawerCount,drawerProfile){var lines='',isTall=front==='tall',y=isTall?6:25,h=isTall?85:66,x=25,w=58,dy=-14,dx=22;function line(a,b,c,d){return '<path d="M'+a+' '+b+'L'+c+' '+d+'"/>';}
 if(front==='drawers' && drawerCount){var ratios=drawerProfile==='30_70'&&drawerCount===2?[.30,.70]:drawerProfile==='25_25_50'&&drawerCount===3?[.25,.25,.50]:drawerProfile==='20_20_30_30'&&drawerCount===4?[.20,.20,.30,.30]:null;var cursor=0;for(var row=0;row<drawerCount;row++){if(row){cursor+=ratios?ratios[row-1]*h:h/drawerCount;lines+=line(x,y+cursor,x+w,y+cursor);}lines+=line(x+22,y+cursor+6,x+38,y+cursor+6);}}
 else if(front==='oven'){lines+='<rect x="30" y="'+(y+15)+'" width="48" height="35" fill="#52564e"/><path d="M34 '+(y+21)+'h40M37 '+(y+28)+'h34" stroke="#cccfc5"/>';}
 else if(front==='glass'){lines+='<rect x="31" y="'+(y+6)+'" width="46" height="51" fill="#cfdbd4"/>'+line(31,y+31,77,y+31);}
 else if(front==='mixed'){lines+=line(x,y+20,x+w,y+20)+line(x+22,y+7,x+38,y+7)+line(x+50,y+30,x+50,y+42);}
 else if(front==='double'||front==='sink'){lines+=line(x+w/2,y,x+w/2,y+h)+line(49,y+12,49,y+24)+line(59,y+12,59,y+24);}
 else{lines+=line(x+49,y+16,x+49,y+29);if(isTall)lines+=line(x,y+42,x+w,y+42);}
 var top=front==='sink'?'<ellipse cx="65" cy="18" rx="16" ry="5" fill="#dddcd0"/><path d="M68 15V4q0-6 6-4v9" stroke="#6e7568" fill="none"/>':'';
 return '<svg viewBox="0 -12 132 123" role="img" aria-label="'+front+' cabinet preview"><ellipse cx="69" cy="106" rx="45" ry="5" fill="#5563440c"/><g stroke="#777b6e" stroke-width=".8" stroke-linejoin="round"><path d="M'+x+' '+y+'l'+dx+' '+dy+'h'+w+'l-'+dx+' '+(-dy)+'z" fill="#e5d8be"/><path d="M'+(x+w)+' '+y+'l'+dx+' '+dy+'v'+h+'l-'+dx+' '+(-dy)+'z" fill="#b4ab94"/><path d="M'+x+' '+y+'h'+w+'v'+h+'h-'+w+'z" fill="'+color+'"/><path d="M28 '+(y+h)+'v8h52v-8" fill="#8e8979"/>'+lines+'</g>'+top+'</svg>';}

  var hooks = [], frames = [], currentWorkflow = column.getAttribute("data-workflow") || "catalog";
  var topbar = column.querySelector(".topbar"), viewer = byId("viewpane");
  column.insertBefore(viewer, topbar.nextSibling);
  var catalog = node("section", "kc-content kc-catalog-page"); catalog.id = "kcCatalogPage";
  column.insertBefore(catalog, byId("advanced"));
  ["kcCatalogHeading", "catalogTools", "categories", "grid", "kitchenStart", "thumbnailPrompt"].forEach(function (id) { var el = byId(id); if (el) catalog.appendChild(el); });
  var vault = node("div", "kc-control-vault"); vault.hidden = true; column.appendChild(vault);
  var subpage = node("section", "kc-content kc-subpage"); subpage.id = "kcSubpage"; subpage.hidden = true; column.appendChild(subpage);
  var subFooter = node("footer", "kc-compact-footer kc-subpage-footer", '<div class="kc-footer-meta"><strong id="kcSubpageContext">Current draft</strong><span id="kcSubpageScope">Not placed yet</span></div><div class="kc-footer-actions"><button id="kcSubpageDone" class="kc-footer-primary" type="button">Done '+icon('check')+'</button></div>');
  subFooter.id = "kcSubpageFooter"; subFooter.hidden = true; column.appendChild(subFooter);
  function updateSubpage() {
    var active = frames.length > 0, frame = frames[frames.length - 1];
    setClass(column, "kc-subpage-open", active); subpage.hidden = !active; subFooter.hidden = !active;
    var preferences = frame && frame.name === "preferences";
    var editing = currentWorkflow === "island" ? !byId("islandEditModeBanner").hidden : currentWorkflow === "custom" && !byId("editModeBanner").hidden;
    byId("kcSubpageContext").textContent = preferences ? "Preferences" : editing ? "Editing selected " + (currentWorkflow === "island" ? "island" : "cabinet") : currentWorkflow === "island" ? "New island" : currentWorkflow === "auto" || currentWorkflow === "sets" ? "Kitchen draft" : "New cabinet";
    byId("kcSubpageScope").textContent = preferences ? "Save defaults explicitly" : editing ? "Use Update to apply changes" : currentWorkflow === "island" ? "Shared by all island modules" : currentWorkflow === "auto" || currentWorkflow === "sets" ? "Whole kitchen" : "Applied when you create or place";
    resizeViewer();
  }
  function back() {
    var frame = frames.pop(); if (!frame) return;
    frame.moves.forEach(function (move) {
      if (frame.el.contains(move.el) && move.marker.parentNode) move.marker.parentNode.insertBefore(move.el, move.marker);
      if (move.marker.parentNode) move.marker.parentNode.removeChild(move.marker);
      move.el.hidden = move.hidden;
      if (move.details) move.el.open = move.open;
    });
    frame.el.parentNode.removeChild(frame.el);
    if (frames.length) frames[frames.length - 1].el.hidden = false;
    updateSubpage(); sync();
    if (frame.focus && document.documentElement.contains(frame.focus)) frame.focus.focus();
  }
  function closePages() { while (frames.length) back(); }
  function beforeWorkflowChange() { closePages(); closeMenu(); }
  function afterWorkflowChange() {
    currentWorkflow = column.getAttribute("data-workflow") || "catalog";
    if(expanded&&(currentWorkflow==="auto"||currentWorkflow==="sets"||currentWorkflow==="settings"))setViewerExpanded(false);
    sync(); resizeViewer();
  }
  function openDetails(name, title, elements) {
    if (expanded) setViewerExpanded(false);
    if (frames.length && frames[frames.length - 1].name === name) return;
    if (frames.length) frames[frames.length - 1].el.hidden = true;
    var el = node("div", "kc-page kc-detail-page"); el.setAttribute("data-kc-page", name);
    var heading = node("div", "kc-subhead", '<button type="button" class="kc-backbtn" aria-label="Back">'+icon('back')+'</button><h2>'+esc(title)+'</h2>');
    heading.querySelector("button").addEventListener("click", back); el.appendChild(heading);
    var frame = {name:name, el:el, moves:[], focus:document.activeElement};
    (elements || []).forEach(function (source) {
      var target = typeof source === "string" ? byId(source) : source;
      if (!target || !target.parentNode) return;
      var marker = document.createComment("compact control home"); target.parentNode.insertBefore(marker, target);
      frame.moves.push({el:target, marker:marker, hidden:target.hidden, details:target.tagName === "DETAILS", open:target.open});
      target.hidden = false; if (target.tagName === "DETAILS") target.open = true;
      el.appendChild(target);
    });
    subpage.appendChild(el); frames.push(frame); subpage.scrollTop = 0; updateSubpage(); heading.querySelector("button").focus();
  }
  function openPage(name,title,element) { openDetails(name,title,[element]); }
  byId("kcSubpageDone").addEventListener("click", back);
  function field(id,label) {
    var el=byId(id), wrap=node("label","kc-field"); wrap.appendChild(node("span","",esc(label)));
    if (el) { var unit=el.parentNode; if (unit.classList && unit.classList.contains("number-unit")) wrap.appendChild(unit); else wrap.appendChild(el); }
    return wrap;
  }
  function grid(items) { var el=node("div","kc-form-grid"); items.forEach(function(i){if(i)el.appendChild(i);});return el; }
  function helper(text) { return node("p","kc-helper",esc(text)); }
  function divider() {return node("div","kc-divider");}
  function disclosure(title,summary,contents) {var el=node("details","kc-disclosure",'<summary><span>'+esc(title)+'</span><small>'+esc(summary)+'</small></summary>');var wrap=node("div","kc-disclosure-body");contents.forEach(function(i){if(i)wrap.appendChild(i);});el.appendChild(wrap);return el;}
  function toggle(id,title,hint) {var label=node("label","kc-toggle-row",'<span>'+esc(title)+(hint?'<small>'+esc(hint)+'</small>':'')+'</span>');var el=byId(id);if(el)label.appendChild(el);return label;}
  function park(el) { vault.appendChild(el); return el; }
  var preferencesPage=park(node("div","kc-preferences-page"));
  preferencesPage.appendChild(field("themePreference","Theme")); preferencesPage.appendChild(divider());
  preferencesPage.appendChild(node("h3","kc-subheading","Defaults for new cabinets"));
  function defaultToggle(id, title) {
    var input=node("input"); input.type="checkbox"; input.id=id; preferencesPage.appendChild(input);
    preferencesPage.appendChild(toggle(id,title));
  }
  defaultToggle("kcDefaultInteriors","Generate interiors");
  defaultToggle("kcDefaultAppliances","Include appliance models");
  preferencesPage.appendChild(helper("Used for new catalog choices and when the dialog opens. Your current draft and placed cabinets keep their settings."));
  var saveDefaults=node("button","kc-secondary","Save defaults");saveDefaults.type="button";saveDefaults.id="kcSaveDefaults";
  var defaultsStatus=helper("");defaultsStatus.id="kcDefaultsStatus";defaultsStatus.setAttribute("role","status");
  saveDefaults.addEventListener("click",function(){CM.settingsDefaults({interiors:byId("kcDefaultInteriors").checked,appliances:byId("kcDefaultAppliances").checked});defaultsStatus.textContent="Defaults saved. Current draft unchanged.";});
  preferencesPage.appendChild(saveDefaults);preferencesPage.appendChild(defaultsStatus);
  ["kcDefaultInteriors","kcDefaultAppliances"].forEach(function(id){byId(id).addEventListener("change",function(){defaultsStatus.textContent="Unsaved defaults";});});
  preferencesPage.appendChild(divider());
  preferencesPage.appendChild(node("div","kc-fieldrow",'<span>Project units</span><b id="kcProjectUnits">Millimetres</b>'));
  preferencesPage.appendChild(helper("Follows the current SketchUp model."));
  function openPreferences() { var defaults=CM.settingsDefaults();byId("kcDefaultInteriors").checked=defaults.interiors;byId("kcDefaultAppliances").checked=defaults.appliances;defaultsStatus.textContent="";openPage("preferences","Preferences",preferencesPage); sync(); }
  byId("kcPreferencesBtn").addEventListener("click",openPreferences);

  /* Rebuild Finish around the same live controls. Its original container is
     retained so delegated events and native finish callbacks keep working. */
  var finishbar=byId("finishbar"), finishContent=node("div","kc-finish-page"), finishOld=node("div","kc-control-vault");finishOld.hidden=true;
  var grain = byId("panelDirection").parentNode.parentNode;
  var handles = byId("handleSection").querySelector("details");
  var hardware = handles.querySelector("details");
  var customStyleField=field("stylePick","Custom front style");
  byId("islandStylePick").hidden=false;
  var islandStyleField=field("islandStylePick","Island front style");
  finishContent.appendChild(grid([customStyleField,islandStyleField,field("matMode","Apply finish to")]));
  var finishLabel=node("div","kc-subheading",'Finish <span class="kc-muted">/ </span>');finishLabel.appendChild(byId("finishName"));finishContent.appendChild(finishLabel);
  finishContent.appendChild(byId("fsQuick"));
  var moreFinishes=node("button","kc-smallbtn kc-more-finishes","More finishes");moreFinishes.type="button";
  moreFinishes.addEventListener("click",function(){var all=!byId("fsQuick").classList.contains("kc-all-finishes");setClass(byId("fsQuick"),"kc-all-finishes",all);moreFinishes.textContent=all?"Fewer finishes":"More finishes";});finishContent.appendChild(moreFinishes);
  var colour=node("label","kc-fieldrow",'<span>Custom colour</span>');colour.appendChild(byId("finishPick"));finishContent.appendChild(colour);
  var upload=byId("finishUpload");upload.innerHTML=icon('upload')+' Upload a texture';upload.classList.add("kc-file-label");finishContent.appendChild(upload);
  grain.classList.add("kc-disclosure");grain.open=false;finishContent.appendChild(grain);
  if(hardware){hardware.id="kcHardwareDetails";park(hardware);var hardwareLink=node("button","kc-smallbtn kc-hardware-link",'Dimensions &amp; product reference '+icon('chevron'));hardwareLink.type="button";hardwareLink.addEventListener("click",function(){openPage("hardware","Handle details",hardware);});handles.appendChild(hardwareLink);}
  handles.classList.add("kc-disclosure");handles.open=false;
  finishContent.appendChild(handles);
  var surface=disclosure("Front details","Gaps, rounding & surface detail",[grid([field("frontReveal","Front gap"),field("edgeRadius","Visible edge radius")]),field("detailQuality","Surface detail"),helper("Controls curved surfaces and small modeled details. Standard suits most renders; it does not turn interiors on.")]);finishContent.appendChild(surface);
  var baseDetails=disclosure("Base", "Plinth & feet",[field("optBase","Base style"),toggle("plinthFeet","Adjustable plastic feet")]);
  finishContent.appendChild(baseDetails);
  finishContent.appendChild(toggle("showApplianceModels","Include appliance models","Turn off to leave appliance openings visible in this draft."));
  var interiorsPage=park(node("div","kc-interiors-page"));
  var generate=node("input");generate.type="checkbox";generate.id="kcGenerateInteriors";interiorsPage.appendChild(generate);
  interiorsPage.appendChild(toggle("kcGenerateInteriors","Generate interiors","Adds hidden shelves, drawer boxes, hinges and runners."));
  park(byId("modelDetail"));
  generate.addEventListener("change",function(){byId("modelDetail").value=generate.checked?"detailed":"lightweight";notify(byId("modelDetail"));sync();});
  interiorsPage.appendChild(helper("Visible shelves in open cabinets and behind glass are retained with interiors off."));
  var shelvesField=field("optShelves","Shelves");interiorsPage.appendChild(shelvesField);
  var interiorOptions=node("div");interiorOptions.id="kcInteriorOptions";
  interiorOptions.appendChild(grid([field("hingeModel","Hinge system"),field("drawerBoxType","Drawer box")]));
  var opening=field("openAmt","Open doors / drawers");var range=node("div","kc-range");range.appendChild(opening.querySelector("input"));range.appendChild(byId("openAmtVal"));opening.appendChild(range);opening.classList.add("kc-opening-field");interiorOptions.appendChild(opening);interiorsPage.appendChild(interiorOptions);
  var openingHint=helper("Turn on Generate interiors to open doors and drawers.");openingHint.id="kcOpeningHint";interiorsPage.appendChild(openingHint);
  function openInteriors(){openPage("interiors","Interiors",interiorsPage);sync();}
  var interiorsLink=node("button","kc-smallbtn","Interiors");interiorsLink.type="button";interiorsLink.addEventListener("click",openInteriors);finishContent.appendChild(interiorsLink);
  var selectionActions=node("div","kc-finish-selection");selectionActions.appendChild(byId("finishApplySummary"));
  var actionrow=node("div","kc-footer-actions");["recolorBtn","finishLoad","finishRemoveMat","finishReset"].forEach(function(id){actionrow.appendChild(byId(id));});selectionActions.appendChild(actionrow);finishContent.appendChild(selectionActions);
  while(finishbar.firstChild)finishOld.appendChild(finishbar.firstChild);finishbar.appendChild(finishOld);finishbar.appendChild(finishContent);
  function openFinish(){openPage("finish","Appearance",finishbar);sync();}
  function openBase(){openPage("base","Base & plinth",baseDetails);sync();}
  byId("constructionRealismDetails").querySelector("summary").textContent="Advanced dimensions";
  Array.prototype.forEach.call(byId("constructionRealismDetails").querySelectorAll("label"),function(label){if(!label.querySelector("input,select"))label.parentNode.removeChild(label);});
  function openConstruction(){openPage("construction","Advanced dimensions",byId("constructionRealismDetails"));}
  var notes=byId("notesbar"), notesContent=node("div","kc-notes-page");
  notesContent.appendChild(field("noteUrl","Product URL"));notesContent.appendChild(field("noteCategory","Note category"));notesContent.appendChild(field("noteText","Note"));notesContent.appendChild(divider());notesContent.appendChild(field("noteSwing","Elevation swing marker"));
  var noteActions=node("div","kc-footer-actions");noteActions.appendChild(byId("noteSave"));noteActions.appendChild(byId("noteLoad"));notesContent.appendChild(noteActions);
  while(notes.firstChild)notes.removeChild(notes.firstChild);notes.appendChild(notesContent);
  function openNotes(){openPage("notes","Notes & reference",notes);}
  var filterPage=park(node("div","kc-filter-page"));
  var widthField=node("label","kc-field",'<span>Exact width</span><span class="number-unit"><input id="kcExactWidth" type="number" min="0" step="any" aria-label="Exact width"><span class="project-unit">mm</span></span>');filterPage.appendChild(widthField);
  var widthError=node("p","kc-field-error");widthError.id="kcExactWidthError";widthError.hidden=true;widthError.setAttribute("role","alert");filterPage.appendChild(widthError);
  widthField.querySelector("input").setAttribute("aria-describedby",widthError.id);
  widthField.querySelector("input").addEventListener("input",function(){widthError.hidden=true;this.removeAttribute("aria-invalid");});
  widthField.querySelector("input").addEventListener("change",function(){
    if (!window.CM || !CM.compactCatalogWidth) return;
    var valid=this.validity&&this.validity.badInput?false:CM.compactCatalogWidth(this.value);
    this.setAttribute("aria-invalid",valid===false?"true":"false");
    widthError.hidden=valid!==false;
    if(valid===false){
      widthError.textContent="Enter a width greater than zero, or leave it blank.";
      this.value=CM.compactCatalogWidthState();
    }
  });
  filterPage.appendChild(helper("Leave blank to show all widths."));
  filterPage.appendChild(disclosure("More dimensions","Width, height & depth",[byId("dimfilters")]));
  filterPage.appendChild(helper("Choose exact dimensions in the current project units."));
  var clear=node("button","kc-secondary kc-view-all","Clear filters");clear.type="button";clear.addEventListener("click",function(){trigger("reset");byId("kcExactWidth").value="";byId("kcExactWidth").removeAttribute("aria-invalid");widthError.hidden=true;sync();});filterPage.appendChild(clear);
  function openFilters(){openPage("filters","Catalog filters",filterPage);byId("dimfilters").hidden=false;if(window.CM&&CM.compactCatalogWidthState)byId("kcExactWidth").value=CM.compactCatalogWidthState();}
  var filters=node("button","kc-filter-button",icon('sliders'));filters.id="kcCatalogFilters";filters.type="button";filters.title="Dimension filters";filters.setAttribute("aria-label","Dimension filters");filters.addEventListener("click",openFilters);byId("catalogTools").appendChild(filters);
  var saved=byId("catalogSavedOnly"), savedLabel=saved.parentNode;saved.setAttribute("aria-label","Saved presets only");savedLabel.title="Saved presets only";
  function syncSaved(){setClass(savedLabel,"is-active",saved.checked);}saved.addEventListener("change",syncSaved);
  /* Draw run starts the viewport tool at once with the selected card, so the
     ghost preview follows the cursor without a second click on Place. */
  icons.draw = "<path d=\"m3.25 20.75 1.22-4.43L16.2 4.6a2.4 2.4 0 0 1 3.4 0l.05.05a2.4 2.4 0 0 1 0 3.4L7.9 19.8l-4.65.95Z\"/><path d=\"m4.47 16.32 3.43 3.43m7.68-14.53 3.2 3.2M6.05 14.74l3.43 3.43m-6.23 4.03 1.22-4.43 3.43 3.43-4.65 1Z\"/>";
  var draw=byId("catalogDrawMode");if(draw){var drawLabel=draw.parentNode;draw.setAttribute("aria-label","Draw a run of cabinets");drawLabel.title="Draw a run of cabinets: click the wall line, type a length, press Enter. Up/Down flips the side, Left/Right flips the hinge";var syncDraw=function(){setClass(drawLabel,"is-active",draw.checked);var place=byId("kcFooterPlace");if(place)place.innerHTML=draw.checked?icon('draw')+' Draw cabinets':icon('pointer')+' Place cabinet';};draw.addEventListener("change",function(){syncDraw();if(!draw.checked)return;syncCatalog();if(selectedCard){var b=selectedCard.querySelector(".cardbtn-place");if(b)b.click();}});}
  var baseButton=node("button","kc-filter-button",icon('base'));baseButton.id="kcCatalogBase";baseButton.type="button";baseButton.title="Plinth & feet";baseButton.setAttribute("aria-label","Plinth & feet");baseButton.addEventListener("click",openBase);byId("catalogTools").insertBefore(baseButton,filters);
  var line=byId("kitchenStart"), lineBtn=byId("kitchenStartBtn");line.querySelector("p").textContent="Start with lines in your SketchUp model";lineBtn.innerHTML=icon('chevron');lineBtn.setAttribute("aria-label","Build kitchen from lines");
  line.setAttribute("role","button");line.tabIndex=0;
  line.addEventListener("click",function(e){if(!lineBtn.contains(e.target))trigger("kitchenStartBtn");});line.addEventListener("keydown",function(e){if(e.target===line&&(e.keyCode===13||e.keyCode===32)){e.preventDefault();trigger("kitchenStartBtn");}});
  var thumbnailPrompt=byId("thumbnailPrompt"), thumbnailPromptBtn=byId("thumbnailPromptBtn");
  if(thumbnailPrompt&&thumbnailPromptBtn){
    thumbnailPrompt.querySelector("p").textContent="Create previews for cabinet cards without images";
    thumbnailPromptBtn.innerHTML=icon('chevron');
    thumbnailPromptBtn.setAttribute("aria-label","Generate missing thumbnails");
    thumbnailPrompt.setAttribute("role","button");thumbnailPrompt.tabIndex=0;
    function generateMissingThumbnails(){invokeNative("Generate missing thumbnails","cm_generate_missing_thumbnails");}
    thumbnailPromptBtn.addEventListener("click",function(e){e.stopPropagation();generateMissingThumbnails();});
    thumbnailPrompt.addEventListener("click",function(e){if(!thumbnailPromptBtn.contains(e.target))generateMissingThumbnails();});
    thumbnailPrompt.addEventListener("keydown",function(e){if(e.target===thumbnailPrompt&&(e.keyCode===13||e.keyCode===32)){e.preventDefault();generateMissingThumbnails();}});
  }
  byId("kcFooterPlace").innerHTML=icon('pointer')+' Place cabinet';
  var selectedCard=null;
  var previewTools=node("div","kc-preview-tools");
  var previewFinish=node("button","kc-secondary","Appearance");previewFinish.type="button";
  previewFinish.addEventListener("click",openFinish);previewTools.appendChild(previewFinish);
  var previewStyle=node("label","kc-preview-style");
  previewStyle.appendChild(node("span","","Style"));
  var catalogStyle=byId("catalogStylePick");catalogStyle.hidden=false;
  previewStyle.appendChild(catalogStyle);previewTools.appendChild(previewStyle);
  /* Keep preview actions in the catalog toolbar, below the viewer, so they
     remain part of the catalog controls instead of floating over the canvas.
     The existing Appearance page and Interiors slider remain the door-opening
     path; there is no duplicate Open doors shortcut here. */
  byId("catalogTools").insertBefore(previewTools, byId("catalogTools").firstChild);
  var selectionBar=node("div","kc-selection-tools",'<span>Selected cabinet</span><button type="button" class="kc-secondary">Edit selected cabinet</button>');
  selectionBar.hidden=true;catalog.insertBefore(selectionBar,catalog.firstChild);
  selectionBar.querySelector("button").addEventListener("click",function(){trigger("cLoad");});
  function syncCatalog() {
    var cards=byId("grid").querySelectorAll(".card");selectedCard=byId("grid").querySelector(".card.selected");
    Array.prototype.forEach.call(cards,function(card){if(!card.querySelector(".kc-selected-dot")){var dot=node("span","kc-selected-dot","✓");dot.setAttribute("aria-hidden","true");card.appendChild(dot);}});
    var footer=byId("kcCompactFooter");footer.hidden=false;
    byId("kcFooterCardName").textContent=selectedCard ? selectedCard.querySelector(".name").textContent : "Select a cabinet";
    var cardData = selectedCard && selectedCard.__kcCatalogCard;
    var savedFinish = cardData && cardData.user && cardData.fvalue;
    byId("kcFooterFinish").textContent=savedFinish || byId("finishName").textContent;
    byId("kcFooterEdit").disabled=!selectedCard;byId("kcFooterPlace").disabled=!selectedCard;
    previewStyle.hidden=currentWorkflow!=="catalog";
    customStyleField.hidden=currentWorkflow!=="custom";
    islandStyleField.hidden=currentWorkflow!=="island";
    selectionBar.hidden=byId("cLoad").disabled;
    var swatch=window.getComputedStyle(byId("finishMini"));byId("kcFooterSwatch").style.background=/^#[0-9a-f]{6}$/i.test(savedFinish || "") ? savedFinish : swatch.backgroundColor;
  }
  byId("grid").addEventListener("click",syncCatalog);
  byId("kcFooterEdit").addEventListener("click",function(){syncCatalog();if(selectedCard){var b=selectedCard.querySelector(".editbtn");if(b)b.click();}});
  byId("kcFooterPlace").addEventListener("click",function(){syncCatalog();if(selectedCard){var b=selectedCard.querySelector(".cardbtn-place");if(b)b.click();}});
  var syncPending=false;
  function syncSoon(){if(syncPending)return;syncPending=true;window.setTimeout(function(){syncPending=false;sync();},0);}
  function sync(){
    syncSaved();syncCatalog();
    var unit=document.querySelector(".project-unit");var u=unit?unit.textContent:"mm";byId("kcProjectUnits").textContent=({mm:"Millimetres",cm:"Centimetres",m:"Metres",in:"Inches",ft:"Feet"})[u]||u;
    byId("kcOpeningHint").hidden=byId("modelDetail").value!=="lightweight";
    generate.checked=byId("modelDetail").value!=="lightweight";
    interiorOptions.hidden=!generate.checked;
    var front=byId("cFront").value;
    shelvesField.hidden=currentWorkflow!=="custom" || byId("optShelves").disabled || (!generate.checked && byId("stylePick").value!=="glass" && front!=="open_shelf" && front!=="glass_door" && front!=="display");
    ["hingeModel","drawerBoxType"].forEach(function(id){var input=byId(id);input.closest("label").hidden=currentWorkflow==="custom" && (input.disabled || (id==="drawerBoxType" && ["drawers","custom","pantry","oven_housing","oven_micro"].indexOf(front)<0) || (id==="hingeModel" && front==="drawers"));});
  ["kcCustomInteriorsRow","kcIslandInteriorsRow","kcPlanInteriorsRow"].forEach(function(id){var row=byId(id);if(row){var summary=row.querySelector("small");var caption=generate.checked?"On":"Off";if(summary.textContent!==caption)summary.textContent=caption;}});
    if(hardwareLink){hardwareLink.disabled=byId("handleLength").disabled;hardwareLink.title=hardwareLink.disabled?"Choose a front style with handles to edit handle dimensions.":"";}
    var exactWidth=byId("kcExactWidth");if(exactWidth&&document.activeElement!==exactWidth&&window.CM&&CM.compactCatalogWidthState)exactWidth.value=CM.compactCatalogWidthState();
    hooks.forEach(function(h){h(currentWorkflow);});
  }
  var toggleHint=node("small","","Open viewer");toggleHint.id="kcViewerToggleHint";byId("pane-toggle-btn").appendChild(toggleHint);
  var expanded=false,settingsWidth=0,VIEWER_SIDE_MIN=280;
  try { settingsWidth=parseInt(window.localStorage.getItem("kitchencrafter.settingsWidth"),10)||0; } catch (e) {}
  function syncViewerSide(){
    var width=window.innerWidth||document.documentElement.clientWidth||0;
    var palette=settingsWidth||380;
    document.documentElement.style.setProperty("--kc-settings-w",palette+"px");
    document.body.classList.toggle("kc-viewer-side",expanded&&width>=palette+VIEWER_SIDE_MIN);
  }
  function requestViewerSide(open){
    var width=window.innerWidth||380;
    if(open&&(!settingsWidth||width<settingsWidth+VIEWER_SIDE_MIN))settingsWidth=Math.max(300,Math.min(width,900));
    if(!settingsWidth)settingsWidth=Math.max(300,Math.min(width,900));
    if(settingsWidth>width)settingsWidth=Math.max(300,Math.min(width,900));
    try { window.localStorage.setItem("kitchencrafter.settingsWidth",String(settingsWidth)); } catch (e) {}
    if(window.sketchup&&sketchup.cm_viewer_side)sketchup.cm_viewer_side(open?"true":"false",settingsWidth);
  }
  window.addEventListener("resize",function(){
    if(!expanded){
      var width=window.innerWidth||document.documentElement.clientWidth||0;
      if(width>=300&&width<=900){settingsWidth=width;try{window.localStorage.setItem("kitchencrafter.settingsWidth",String(settingsWidth));}catch(e){}}
    }
    syncViewerSide();
  });
  function syncViewer(){
    var on=viewer.classList.contains("on"),wasExpanded=expanded;if(!on)expanded=false;if(wasExpanded&&!expanded)requestViewerSide(false);syncViewerSide();setClass(column,"kc-viewer-open",on);
    setClass(viewer,"kc-viewer-expanded",expanded);setClass(column,"kc-viewer-expanded",expanded);
    var b=byId("kcViewerExpand");b.setAttribute("aria-pressed",String(expanded));b.setAttribute("aria-label",expanded?"Reduce 3D viewer":"Expand 3D viewer");b.querySelector("span").textContent=expanded?"Reduce":"Expand";
    byId("pane-toggle-btn").setAttribute("aria-expanded",String(on));
    byId("pane-toggle-btn").querySelector(".preview-strip-label").textContent="3D preview";toggleHint.textContent=on?"Hide":"Open viewer";
  }
  function setViewerExpanded(value){
    if(expanded===!!value)return;
    expanded=!!value;requestViewerSide(expanded);syncViewer();resizeViewer();
  }
  byId("kcViewerExpand").addEventListener("click",function(){setViewerExpanded(!expanded);});
  var viewControls=viewer.querySelector(".viewctl");var view3d=byId("view3d"),front=byId("viewFront"),fit=byId("glreset");
  viewControls.insertBefore(view3d,viewControls.firstChild);viewControls.insertBefore(front,view3d.nextSibling);viewControls.insertBefore(fit,front.nextSibling);fit.textContent="Fit";
  ["out","in"].forEach(function(direction){var b=node("button","kc-view-zoom",icon(direction==="in"?"plus":"minus"));b.type="button";b.setAttribute("aria-label",direction==="in"?"Zoom in":"Zoom out");b.addEventListener("click",function(){if(window.CM&&CM.compactZoom)CM.compactZoom(direction==="in"?0.85:1.18);});viewControls.appendChild(b);});
  var viewHint=node("span","kc-view-controls-hint","Drag to orbit");viewControls.appendChild(viewHint);
  var more=byId("kcMoreBtn"),menu=node("div","kc-compact-menu",'<button type="button" data-action="preset">Save as preset…</button><button type="button" data-action="notes">Notes &amp; product reference</button><button type="button" data-action="export">Documentation &amp; export…</button><button type="button" data-action="finish">Finish &amp; handles</button><button type="button" data-action="about">About Kitchen Crafter</button>');menu.hidden=true;menu.setAttribute("role","menu");column.appendChild(menu);
  Array.prototype.forEach.call(menu.children, function (item) { item.setAttribute("role", "menuitem"); });
  more.addEventListener("keydown", function (e) {
    if (e.key !== "ArrowDown" && e.key !== "ArrowUp") return;
    e.preventDefault();
    if (menu.hidden) more.click();
    var items = menu.querySelectorAll("button:enabled");
    items[e.key === "ArrowUp" ? items.length - 1 : 0].focus();
  });
  menu.addEventListener("keydown", function (e) {
    var items = Array.prototype.slice.call(menu.querySelectorAll("button:enabled"));
    var index = items.indexOf(document.activeElement);
    if (e.key === "Escape") { closeMenu(); more.focus(); }
    else if (e.key === "Home") items[0].focus();
    else if (e.key === "End") items[items.length - 1].focus();
    else if (e.key === "ArrowDown" || e.key === "ArrowUp") {
      items[(index + (e.key === "ArrowDown" ? 1 : -1) + items.length) % items.length].focus();
    } else return;
    e.preventDefault();
    e.stopPropagation();
  });
  function closeMenu(){menu.hidden=true;more.setAttribute("aria-expanded","false");}
  function nativeBridgeError(label, detail) {
    var message = label + " is unavailable" + (detail ? ": " + detail : ".");
    if (window.CM && typeof window.CM.flashError === "function") window.CM.flashError(message);
    else if (window.console && console.error) console.error(message);
  }
  function invokeNative(label, method, args) {
    var bridge = window.sketchup;
    var callback = null;
    try { callback = bridge && bridge[method]; } catch (err) {
      nativeBridgeError(label, err && err.message ? err.message : String(err));
      return false;
    }
    if (typeof callback !== "function") {
      nativeBridgeError(label);
      return false;
    }
    try {
      callback.apply(bridge, args || []);
      return true;
    } catch (err) {
      nativeBridgeError(label, err && err.message ? err.message : String(err));
      return false;
    }
  }
  more.addEventListener("click",function(e){e.stopPropagation();
    var presetAction=menu.querySelector('[data-action="preset"]');
    presetAction.disabled=currentWorkflow==="island"||currentWorkflow==="auto"||currentWorkflow==="sets"||(currentWorkflow==="catalog"&&!selectedCard);
    presetAction.title=presetAction.disabled?"Cabinet presets are saved from Catalog or Custom.":"Save the current cabinet as a preset";
    menu.hidden=!menu.hidden;more.setAttribute("aria-expanded",String(!menu.hidden));if (!menu.hidden && e.detail === 0) menu.querySelector("button:enabled").focus();});
  menu.addEventListener("click",function(e){var a=e.target.getAttribute("data-action");if(!a)return;if(a==="export"){if(invokeNative("Documentation & export","cm_open_export"))closeMenu();return;}closeMenu();if(a==="notes")openNotes();if(a==="finish")openFinish();if(a==="about")trigger("aboutBtn");if(a==="preset"){if(currentWorkflow==="catalog"&&selectedCard)trigger("kcFooterEdit");openPage("preset","Save a preset",byId("savePresetDetails"));}});
  document.addEventListener("click",function(e){if(!menu.contains(e.target)&&!more.contains(e.target))closeMenu();});
  document.addEventListener("keydown",function(e){if(e.keyCode===27){if(!menu.hidden)closeMenu();else if(frames.length)back();}});
  column.querySelector(".workflow-tabs").addEventListener("click",function(){closePages();closeMenu();},true);
  document.addEventListener("change",syncSoon);
  if(window.MutationObserver){
    new MutationObserver(syncSoon).observe(byId("grid"),{childList:true,subtree:true,attributes:true,attributeFilter:["class"]});
    new MutationObserver(syncSoon).observe(byId("categories"),{childList:true,subtree:true,attributes:true,attributeFilter:["class"]});
    new MutationObserver(syncSoon).observe(byId("finishName"),{childList:true,subtree:true,characterData:true});
    var unitLabel=document.querySelector(".project-unit");if(unitLabel)new MutationObserver(syncSoon).observe(unitLabel,{childList:true,subtree:true,characterData:true});
    new MutationObserver(function(){var next=column.getAttribute("data-workflow")||"catalog";if(next!==currentWorkflow){closePages();currentWorkflow=next;sync();resizeViewer();}}).observe(column,{attributes:true,attributeFilter:["data-workflow"]});
    new MutationObserver(syncViewer).observe(viewer,{attributes:true,attributeFilter:["class"]});
    new MutationObserver(syncSoon).observe(byId("cLoad"),{attributes:true,attributeFilter:["disabled"]});
  }
  window.KCCompact={icon:icon,cabinetSVG:cabinetSVG,openPage:openPage,openDetails:openDetails,openFinish:openFinish,openInteriors:openInteriors,openConstruction:openConstruction,openNotes:openNotes,openFilters:openFilters,openPreferences:openPreferences,back:back,closePages:closePages,beforeWorkflowChange:beforeWorkflowChange,afterWorkflowChange:afterWorkflowChange,registerWorkflowHook:function(fn){hooks.push(fn);},sync:sync};
  [["workflowCatalog","grid"],["workflowCustom","sliders"],["workflowIsland","island"],["workflowSettings","plan"]].forEach(function(pair){var tab=byId(pair[0]),svg=tab&&tab.querySelector("svg");if(svg)svg.innerHTML=icons[pair[1]];});
  if(window.KCCompactBuilders)window.KCCompactBuilders.init();
  if(window.KCCompactPlan)window.KCCompactPlan.init();
  syncViewer();sync();requestViewerSide(false);
}());
/* Readable in-document tooltips for SketchUp's Windows and macOS dialogs.
 * ES5; no recipe, native bridge, or camera state is changed.
 */
(function () {
  "use strict";
  if (!document.body || document.getElementById("bogdan-ui-tooltip")) return;
  var tip = document.createElement("div"), css = document.createElement("style");
  tip.id = "bogdan-ui-tooltip"; tip.setAttribute("role", "tooltip"); tip.hidden = true;
  css.textContent = "#bogdan-ui-tooltip{position:fixed;z-index:2147483647;pointer-events:none;box-sizing:border-box;max-width:calc(100vw - 24px);padding:8px 11px;border:1px solid #526a7c;border-radius:6px;background:#172b3b;color:#fff;box-shadow:0 3px 12px rgba(0,0,0,.25);font:12px/1.4 Arial,sans-serif;white-space:normal;overflow-wrap:break-word;}#bogdan-ui-tooltip[hidden]{display:none!important;}";
  document.head.appendChild(css); document.body.appendChild(tip);
  var target = null, timer = null, description = null;
  function hide() {
    clearTimeout(timer); tip.hidden = true;
    if (target) {
      if (description === null) target.removeAttribute("aria-describedby");
      else target.setAttribute("aria-describedby", description);
    }
    target = null;
  }
  function capture(node) {
    if (!node || !node.getAttribute || !node.hasAttribute("title")) return;
    node.setAttribute("data-bogdan-tooltip", node.getAttribute("title"));
    // Preserve title-only accessible names on icon buttons and embedded views.
    if (node.getAttribute("data-bogdan-tooltip-label") === "true" ||
        (/^(BUTTON|A|IFRAME)$/.test(node.tagName) && !node.getAttribute("aria-label") &&
         !node.getAttribute("aria-labelledby") && !String(node.textContent || "").trim())) {
      node.setAttribute("aria-label", node.getAttribute("title"));
      node.setAttribute("data-bogdan-tooltip-label", "true");
    }
    node.removeAttribute("title");
  }
  function scan(root) {
    capture(root);
    if (root.querySelectorAll) Array.prototype.forEach.call(root.querySelectorAll("[title]"), capture);
  }
  function show(event) {
    var node = event.target;
    while (node && node !== document && !(node.getAttribute && node.getAttribute("data-bogdan-tooltip"))) node = node.parentNode;
    if (!node || node === document || node === target) return;
    hide(); target = node; description = node.getAttribute("aria-describedby");
    timer = setTimeout(function () {
      if (!document.documentElement.contains(node)) return hide();
      tip.textContent = node.getAttribute("data-bogdan-tooltip");
      if (!tip.textContent) return hide();
      node.setAttribute("aria-describedby", (description ? description + " " : "") + tip.id);
      tip.hidden = false;
      var anchor = node.getBoundingClientRect(), box = tip.getBoundingClientRect();
      tip.style.left = Math.max(8, Math.min(anchor.left, window.innerWidth - box.width - 8)) + "px";
      tip.style.top = Math.max(8, anchor.top >= box.height + 12 ? anchor.top - box.height - 8 : Math.min(anchor.bottom + 8, window.innerHeight - box.height - 8)) + "px";
    }, event.type === "focusin" ? 0 : 350);
  }
  document.addEventListener("mouseover", show);
  document.addEventListener("focusin", show);
  document.addEventListener("mouseout", function (event) {
    if (target && (!event.relatedTarget || !target.contains(event.relatedTarget))) hide();
  });
  document.addEventListener("focusout", hide);
  document.addEventListener("mousedown", hide, true);
  document.addEventListener("scroll", hide, true);
  document.addEventListener("keydown", function (event) { if (event.key === "Escape" || event.keyCode === 27) hide(); });
  window.addEventListener("blur", hide); window.addEventListener("resize", hide);
  scan(document);
  if (window.MutationObserver) new MutationObserver(function (records) {
    records.forEach(function (record) {
      if (record.type === "attributes") {
        capture(record.target);
        if (record.target === target) hide();
      } else Array.prototype.forEach.call(record.addedNodes, scan);
    });
    if (target && !document.documentElement.contains(target)) hide();
  }).observe(document.body, {subtree:true, childList:true, attributes:true, attributeFilter:["title"]});
}());
