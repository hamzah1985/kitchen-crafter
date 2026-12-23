(function () {
  "use strict";
  var ready=false,currentSheetState=null,hasPreview=false,previewDirty=true,annotationsDirty=false,previewInProgress=false,previewFrameLoading=false,
    editVersion=0,previewVersion=0,issueStatusExplicit=false,$=function(id){return document.getElementById(id);};
  var PROFILE_KEY="kcs_export_profiles_v2";
  var templates={
    client:{style:"presentation",cover:1,images:1,plan:1,elevations:1,sections:0,details:0,countertops:1,services:0,installation:0,exploded:0,fronts:0,finishes:1,cutlist:0,hardware:0,notes:1,history:0,context:1,hatches:1,install:0},
    installer:{style:"technical",cover:1,images:1,plan:1,elevations:1,sections:1,details:1,countertops:1,services:1,installation:1,exploded:0,fronts:0,finishes:1,cutlist:0,hardware:0,notes:1,history:0,context:1,hatches:1,install:1},
    manufacturing:{style:"technical",cover:1,images:1,plan:1,elevations:1,sections:1,details:1,countertops:1,services:1,installation:1,exploded:1,fronts:1,finishes:1,cutlist:1,hardware:1,notes:1,history:1,context:0,hatches:1,install:1}
  };
  var pageMap=[["includeCover","cover"],["includeImages","images"],["includePlan","plan"],["includeElevations","elevations"],["includeSections","sections"],["includeDetails","details"],["includeCountertops","countertops"],["includeServices","services"],["includeInstallation","installation"],["includeExploded","exploded"],["includeFronts","fronts"],["includeFinishes","finishes"],["includeCutlist","cutlist"],["includeHardware","hardware"],["includeNotes","notes"],["includeHistory","history"],["showContext","context"],["showHatches","hatches"],["showInstallDims","install"]];
  function legacyBooleanValue(value,fallback){
    if(value===true||value===false)return value;
    if(value===1||value==="1"||value==="true"||value==="yes")return true;
    if(value===0||value==="0"||value==="false"||value==="no")return false;
    if(typeof value==="string"){
      var candidate=value.trim().toLowerCase();
      if(["true","1","yes"].indexOf(candidate)>=0)return true;
      if(["false","0","no"].indexOf(candidate)>=0)return false;
    }
    return fallback;
  }
  // Ids the template actually drives. Toggles outside this list (door swings,
  // note markers, hidden shelves) must NOT relabel the set as "Custom".
  var TEMPLATE_IDS=pageMap.map(function(p){return p[0];});
  var PAGE_IDS=pageMap.filter(function(p){return p[0].indexOf("include")===0;}).map(function(p){return p[0];});
  // Title-block / annotation text. The exporter re-reads these from the options
  // JSON at export time. Print uses the preview, so it must wait for a refresh.
  var ANNOTATION_ONLY={project:1,client:1,address:1,designer:1,checkedBy:1,approvedBy:1,
    revision:1,revisionDescription:1,revisionRefs:1,revisionHistory:1,drawingNumber:1,
    wallNames:1,brandName:1,brandMark:1,brandContact:1,brandColor:1,brandLogo:1,
    generalNote:1,tolerance:1,worktopEdge:1,slabDirection:1,splashback:1,projectUrl:1,
    drawingOverrides:1,issueStatus:1};
  // A profile is a REUSABLE FORMAT preset. It must never carry one job's client
  // details into the next job's title block (and never park them in localStorage).
  var JOB_KEYS=["project","client","address","designer","checked_by","approved_by","revision",
    "revision_description","revision_refs","revision_history","drawing_number","wall_names",
    "drawing_overrides","brand_logo","project_url","general_note"];
  function formatOnly(o){var c={};Object.keys(o).forEach(function(k){if(JOB_KEYS.indexOf(k)<0)c[k]=o[k];});return c;}
  function updatePagesCount(){var n=PAGE_IDS.filter(function(id){var e=$(id);return e&&e.checked;}).length;var el=$("pagesCount");if(el)el.textContent=n+" of "+PAGE_IDS.length;}
  function checkedRadio(name){var el=document.querySelector('input[name="'+name+'"]:checked');return el?el.value:"";}
  function sheetState(){if(currentSheetState)return currentSheetState;try{var w=$("previewFrame").contentWindow;return w&&w.KCSSheets?w.KCSSheets.state():null;}catch(e){return null;}}
  window.addEventListener("message",function(e){if(e.source===$("previewFrame").contentWindow&&e.data&&e.data.type==="kcs-sheet-state")currentSheetState=e.data.state;});
  function options(withSheets){
    var o={scope:checkedRadio("scope")||"all",template:$("template").value,drawing_style:checkedRadio("drawingStyle")||"technical",
      include_cover:$("includeCover").checked,include_images:$("includeImages").checked,include_plan:$("includePlan").checked,include_elevations:$("includeElevations").checked,include_sections:$("includeSections").checked,
      include_details:$("includeDetails").checked,include_countertops:$("includeCountertops").checked,include_services:$("includeServices").checked,include_installation:$("includeInstallation").checked,
      include_exploded:$("includeExploded").checked,include_fronts:$("includeFronts").checked,include_finishes:$("includeFinishes").checked,include_cutlist:$("includeCutlist").checked,
      include_hardware:$("includeHardware").checked,include_notes:$("includeNotes").checked,include_history:$("includeHistory").checked,show_context:$("showContext").checked,
      show_hatches:$("showHatches").checked,show_install_dims:$("showInstallDims").checked,show_swings:$("showSwings").checked,show_note_markers:$("showNoteMarkers").checked,show_shelves:$("showShelves").checked,
      paper:$("paper").value,orientation:$("orientation").value,scale:$("scale").value,units:$("units").value,dimension_standard:$("dimensionStandard").value,
      image_source:$("imageSource").value,camera_behavior:$("cameraBehavior").value,image_style:$("imageStyle").value,image_background:$("imageBackground").value,image_resolution:$("imageResolution").value,image_format:$("imageFormat").value,image_quality:$("imageQuality").value,print_dpi:$("printDpi").value,image_scenes:$("imageScenes").value.trim(),image_refs:$("imageRefs").checked,image_clean:$("imageClean").checked,image_shadows:$("imageShadows").checked,
      issue_status:$("issueStatus").value,datum:$("datum").value,tolerance:$("tolerance").value.trim(),worktop_edge:$("worktopEdge").value.trim(),slab_direction:$("slabDirection").value.trim(),splashback:$("splashback").value.trim(),project_url:$("projectUrl").value.trim(),general_note:$("generalNote").value.trim(),drawing_overrides:$("drawingOverrides").value.trim(),
      border_style:$("borderStyle").value,base_font_size:$("baseFontSize").value.trim(),font_family:$("fontFamily").value,project:$("project").value.trim(),client:$("client").value.trim(),address:$("address").value.trim(),designer:$("designer").value.trim(),
      checked_by:$("checkedBy").value.trim(),approved_by:$("approvedBy").value.trim(),revision:$("revision").value.trim(),revision_description:$("revisionDescription").value.trim(),
      revision_refs:$("revisionRefs").value.trim(),revision_history:$("revisionHistory").value.trim(),drawing_number:$("drawingNumber").value.trim(),wall_names:$("wallNames").value.trim(),
      brand_name:$("brandName").value.trim(),brand_mark:$("brandMark").value.trim(),brand_logo:$("brandLogo").value.trim(),brand_contact:$("brandContact").value.trim(),brand_color:$("brandColor").value};
    if(withSheets)o.sheet_state=sheetState();return o;
  }
  function setValue(id,value){var el=$(id);if(!el||value===undefined||value===null)return;if(el.type==="checkbox")el.checked=legacyBooleanValue(value,false);else el.value=String(value);}
  function applyDefaultIssueStatus(template){if(!issueStatusExplicit)$("issueStatus").value=template==="client"?"Client Review":"Draft";}
  function applySettings(o){
    if(!o)return;if(o.sheet_state)currentSheetState=o.sheet_state;var ids={template:"template",paper:"paper",orientation:"orientation",scale:"scale",units:"units",dimension_standard:"dimensionStandard",image_source:"imageSource",camera_behavior:"cameraBehavior",image_style:"imageStyle",image_background:"imageBackground",image_resolution:"imageResolution",image_format:"imageFormat",image_quality:"imageQuality",print_dpi:"printDpi",image_scenes:"imageScenes",issue_status:"issueStatus",datum:"datum",tolerance:"tolerance",worktop_edge:"worktopEdge",slab_direction:"slabDirection",splashback:"splashback",project_url:"projectUrl",general_note:"generalNote",drawing_overrides:"drawingOverrides",border_style:"borderStyle",base_font_size:"baseFontSize",font_family:"fontFamily",project:"project",client:"client",address:"address",designer:"designer",checked_by:"checkedBy",approved_by:"approvedBy",revision:"revision",revision_description:"revisionDescription",revision_refs:"revisionRefs",revision_history:"revisionHistory",drawing_number:"drawingNumber",wall_names:"wallNames",brand_name:"brandName",brand_mark:"brandMark",brand_logo:"brandLogo",brand_contact:"brandContact",brand_color:"brandColor"};
    if(Object.prototype.hasOwnProperty.call(o,"scope")){var scopeRadio=o.scope==="selected"&&!$("scopeSelected").disabled?$("scopeSelected"):(o.scope==="all"||o.scope==="selected"?$("scopeAll"):null);if(scopeRadio)scopeRadio.checked=true;}
    if(Object.prototype.hasOwnProperty.call(o,"issue_status")&&o.issue_status!==undefined&&o.issue_status!==null)issueStatusExplicit=true;
    Object.keys(ids).forEach(function(k){if(Object.prototype.hasOwnProperty.call(o,k))setValue(ids[k],o[k]);});
    applyDefaultIssueStatus($("template").value);
    var checks={include_cover:"includeCover",include_images:"includeImages",include_plan:"includePlan",include_elevations:"includeElevations",include_sections:"includeSections",include_details:"includeDetails",include_countertops:"includeCountertops",include_services:"includeServices",include_installation:"includeInstallation",include_exploded:"includeExploded",include_fronts:"includeFronts",include_finishes:"includeFinishes",include_cutlist:"includeCutlist",include_hardware:"includeHardware",include_notes:"includeNotes",include_history:"includeHistory",image_refs:"imageRefs",image_clean:"imageClean",image_shadows:"imageShadows",show_context:"showContext",show_hatches:"showHatches",show_install_dims:"showInstallDims",show_swings:"showSwings",show_note_markers:"showNoteMarkers",show_shelves:"showShelves"};
    Object.keys(checks).forEach(function(k){if(Object.prototype.hasOwnProperty.call(o,k))setValue(checks[k],o[k]);});
    if(o.drawing_style){var requestedStyle=String(o.drawing_style);Array.prototype.some.call(document.querySelectorAll('input[name="drawingStyle"]'),function(r){if(r.value!==requestedStyle)return false;r.checked=true;return true;});}updateImageSourceUI();$("imageQuality").disabled=$("imageFormat").value==="png";updatePagesCount();
  }
  function applyTemplate(name){var t=templates[name];if(!t)return;document.querySelector('input[name="drawingStyle"][value="'+t.style+'"]').checked=true;pageMap.forEach(function(p){$(p[0]).checked=!!t[p[1]];});applyDefaultIssueStatus(name);updatePagesCount();}
  function updateImageSourceUI(){$("imageScenesLabel").hidden=$("imageSource").value!=="scenes";}
  function profiles(){
    var valid=Object.create(null);
    try{
      var saved=JSON.parse(localStorage.getItem(PROFILE_KEY)||"{}");
      if(saved&&typeof saved==="object"&&!Array.isArray(saved))Object.keys(saved).forEach(function(name){
        var profile=saved[name];
        if(profile&&typeof profile==="object"&&!Array.isArray(profile))valid[name]=profile;
      });
    }catch(e){if(window.console&&window.console.warn)window.console.warn("Kitchen Crafter: saved export profiles could not be read.",e);}
    return valid;
  }
  function storeProfiles(all,action){
    try{localStorage.setItem(PROFILE_KEY,JSON.stringify(all));return true;}
    catch(e){$("status").textContent="Profile could not be "+action+": "+(e&&e.message?e.message:String(e));return false;}
  }
  function refreshProfiles(selectName){var all=profiles(),s=$("profileSelect");s.innerHTML='<option value="">Saved profiles…</option>';Object.keys(all).sort().forEach(function(n){var op=document.createElement("option");op.value=n;op.textContent=n;s.appendChild(op);});if(selectName)s.value=selectName;}
  function busy(msg){previewInProgress=true;$("status").textContent=msg;$("previewBtn").disabled=true;updatePreviewActions();}
  function enableExports(on){["pdfBtn","printBtn","svgBtn","dxfBtn","bundleBtn","batchBtn"].forEach(function(id){$(id).disabled=!on||(id==="printBtn"&&(previewDirty||annotationsDirty||previewInProgress||previewFrameLoading));});}
  function updatePreviewActions(){
    var current=hasPreview&&!previewDirty&&!annotationsDirty;
    var visible=current&&!previewInProgress&&!previewFrameLoading;
    $("previewBtn").classList.toggle("primary",!current||previewInProgress);
    $("pdfBtn").classList.toggle("primary",current&&!previewInProgress);
    // The generated iframe has its own Print button. Hide stale drawings so
    // neither mouse nor keyboard can reach it; retain its sheet state and src.
    $("previewFrame").hidden=!visible;
    $("previewEmpty").style.display=visible?"none":"flex";
    $("previewEmpty").textContent=previewInProgress||previewFrameLoading?"Preparing the current drawing preview…":
      annotationsDirty&&!previewDirty?"Text has changed. Update preview to view, edit or print the current drawing. File exports use your latest text.":
      "Update preview to view, edit or print the current drawing.";
  }
  function invalidatePreview(msg){editVersion++;previewDirty=true;$("status").textContent=msg;enableExports(false);updatePreviewActions();}
  $("template").addEventListener("change",function(){applyTemplate(this.value);});
  $("issueStatus").addEventListener("change",function(){issueStatusExplicit=true;});
  $("imageSource").addEventListener("change",updateImageSourceUI);
  $("imageFormat").addEventListener("change",function(){$("imageQuality").disabled=this.value==="png";});
  document.querySelectorAll('input[name="drawingStyle"],.check-grid input,.minor-options input').forEach(function(el){el.addEventListener("change",function(){var drives=el.name==="drawingStyle"||TEMPLATE_IDS.indexOf(el.id)>=0;if(drives&&$("template").value!=="custom")$("template").value="custom";updatePagesCount();});});
  $("previewBtn").addEventListener("click",function(){
    if(previewInProgress)return;
    previewVersion=editVersion;
    busy($("includeImages").checked?"Capturing kitchen views and generating drawing set…":"Generating and checking drawing set…");
    enableExports(false);
    try{
      if(!window.sketchup||typeof sketchup.kcs_export_preview!=="function")throw new Error("SketchUp preview is unavailable. Try again when the dialog is connected.");
      sketchup.kcs_export_preview(JSON.stringify(options(true)));
    }catch(e){window.KCSExport.error("Preview failed: "+(e&&e.message?e.message:String(e)));}
  });
  $("previewFrame").addEventListener("load",function(){previewFrameLoading=false;$("printBtn").disabled=!hasPreview||previewDirty||annotationsDirty||previewInProgress;updatePreviewActions();});
  $("printBtn").addEventListener("click",function(){if(this.disabled)return;var f=$("previewFrame");if(f.contentWindow)f.contentWindow.print();});
  [["pdfBtn","kcs_export_pdf"],["svgBtn","kcs_export_svg"],["dxfBtn","kcs_export_dxf"],["bundleBtn","kcs_export_bundle"],["batchBtn","kcs_export_batch"]].forEach(function(p){$(p[0]).addEventListener("click",function(){if(window.sketchup&&sketchup[p[1]])sketchup[p[1]](JSON.stringify(options(true)));});});
  $("saveProfileBtn").addEventListener("click",function(){var n=window.prompt("Profile name",$("profileSelect").value||"");if(!n)return;var all=profiles();all[n]=formatOnly(options(false));if(!storeProfiles(all,"saved"))return;refreshProfiles(n);$("status").textContent="Profile saved (format only - client details stay with the job).";});
  $("deleteProfileBtn").addEventListener("click",function(){var n=$("profileSelect").value;if(!n)return;var all=profiles();delete all[n];if(!storeProfiles(all,"deleted"))return;refreshProfiles();});
  $("profileSelect").addEventListener("change",function(){var p=profiles()[this.value];if(p){applySettings(formatOnly(p));if(p.template)$("template").value=p.template;updatePagesCount();}});
  $("saveProjectBtn").addEventListener("click",function(){if(window.sketchup&&sketchup.kcs_export_save_settings)sketchup.kcs_export_save_settings(JSON.stringify(options(true)));});
  $("loadProjectBtn").addEventListener("click",function(){if(window.sketchup&&sketchup.kcs_export_load_settings)sketchup.kcs_export_load_settings();});
  $("revisionBaselineBtn").addEventListener("click",function(){if(window.sketchup&&sketchup.kcs_export_revision_baseline)sketchup.kcs_export_revision_baseline(JSON.stringify(options(false)));});
  $("chooseLogoBtn").addEventListener("click",function(){if(window.sketchup&&sketchup.kcs_export_brand_logo)sketchup.kcs_export_brand_logo();});
  $("clearLogoBtn").addEventListener("click",function(){window.KCSExport.setBrandLogo("");});
  function markStale(e){if(!ready||e.target.tagName==="BUTTON")return;
    // File exports re-read annotation text. Print must use a refreshed preview.
    if(ANNOTATION_ONLY[e.target.id]){editVersion++;annotationsDirty=true;$("printBtn").disabled=true;$("status").textContent=previewDirty?"Options changed - update preview before exporting.":"Text changes will update on export. Update preview before printing.";updatePreviewActions();return;}
    invalidatePreview("Options changed - update preview before exporting.");}
  document.querySelector(".export-sidebar").addEventListener("change",markStale);document.querySelector(".export-sidebar").addEventListener("input",markStale);
  window.KCSExport={
    init:function(d){$("selectedLabel").textContent="Selected cabinets ("+d.selected+")";$("allLabel").textContent="Entire model ("+d.all+")";$("scopeSelected").disabled=d.selected<1;if(d.selected>0)$("scopeSelected").checked=true;else $("scopeAll").checked=true;$("project").value=d.project||"";applyTemplate($("template").value);if(d.settings)applySettings(d.settings);updateImageSourceUI();$("imageQuality").disabled=$("imageFormat").value==="png";refreshProfiles();ready=true;$("previewBtn").disabled=false;$("status").textContent="Ready to preview.";$("previewBtn").click();},
    showPreview:function(url,summary,warnings){currentSheetState=null;hasPreview=true;previewInProgress=false;previewFrameLoading=true;var current=previewVersion===editVersion;if(current)$("previewFrame").src=url;previewDirty=!current;if(current)annotationsDirty=false;$("status").textContent=current?summary:"Options changed while generating - update preview again.";var box=$("warningBox");box.hidden=!warnings.length;box.textContent="";warnings.forEach(function(x){var r=document.createElement("div");r.textContent="• "+x;box.appendChild(r);});$("previewBtn").disabled=false;enableExports(current);updatePreviewActions();},
    applySettings:function(o){applySettings(o);updateImageSourceUI();invalidatePreview("Project settings loaded - update preview.");},
    setBrandLogo:function(path){$("brandLogo").value=path||"";invalidatePreview(path?"Logo selected - update preview.":"Logo cleared - update preview.");},
    notice:function(msg){$("status").textContent=msg;},error:function(msg){previewDirty=true;previewInProgress=false;previewFrameLoading=false;$("status").textContent=msg;$("previewBtn").disabled=false;enableExports(false);updatePreviewActions();}
  };
  updateImageSourceUI();function connect(){if(window.sketchup&&sketchup.kcs_export_ready)sketchup.kcs_export_ready();else setTimeout(connect,80);}connect();
})();
