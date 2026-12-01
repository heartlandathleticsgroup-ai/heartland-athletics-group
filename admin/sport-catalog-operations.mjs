// Independent catalog controls. No subscriber preference mutation or messaging capability.
const code=x=>typeof x==="string"&&/^[a-z][a-z0-9-]{0,39}$/.test(x)&&x!=="all-sports";
const label=x=>typeof x==="string"&&x.trim().length>=1&&x.trim().length<=80&&!/[\x00-\x1f\x7f-\x9f]/.test(x);
const nonnegative=x=>Number.isSafeInteger(x)&&x>=0;
export function parseCatalog(rows){
 if(!Array.isArray(rows)||rows.length>40||rows.some(r=>!r||!code(r.code)||!label(r.label)||typeof r.active!=="boolean")||new Set(rows.map(r=>r.code)).size!==rows.length)throw Error("Invalid catalog");
 return rows.map(r=>({code:r.code,label:r.label,active:r.active}));
}
export function catalogArgs({sportCode,sportLabel,active,prior,confirmed}){
 if(!code(sportCode)||!label(sportLabel)||typeof active!=="boolean"||confirmed!==true||prior!==null&&(!code(prior?.code)||prior.code!==sportCode||!label(prior.label)||typeof prior.active!=="boolean"))throw Error("Invalid confirmed change");
 return {p_code:sportCode,p_label:sportLabel.trim(),p_active:active,p_expected_label:prior?.label??null,p_expected_active:prior?.active??null,p_confirm:true};
}
const smsNumbers=["pending_joins","active_sms","review_pending","unmatched_receipts","daily_limit","monthly_limit","daily_reserved","monthly_reserved"];
export function parseSmsSummary(v){
 if(!v||typeof v.enrollment_enabled!=="boolean"||typeof v.dispatch_enabled!=="boolean"||smsNumbers.some(k=>!nonnegative(v[k])))throw Error("Invalid SMS report");
 return {enrollment_enabled:v.enrollment_enabled,dispatch_enabled:v.dispatch_enabled,...Object.fromEntries(smsNumbers.map(k=>[k,v[k]]))};
}
export function attachSportCatalog(root,{allowed,rpc}){
 const panel=root.querySelector("[data-sport-catalog-admin]"),sms=root.querySelector("[data-sms-operations-summary]");
 const $=name=>panel.querySelector("[data-catalog-"+name+"]");
 const live=s=>allowed()&&!root.hidden&&!s.closest("[data-module-panel]").hidden;
 const call=(name,args)=>{if(!allowed())throw Error("Access unavailable");return rpc(name,args);};
 let epoch=0,busy=false,rows=null,prior=null;
 const node=(tag,text)=>{const n=document.createElement(tag);n.textContent=text;return n;};
 const controls=()=>{
  $("load").disabled=busy;$("new").disabled=busy||!rows;$("code").disabled=busy||!rows||prior!==null;$("label").disabled=busy||!rows;$("active").disabled=busy||!rows;$("confirm").disabled=busy||!rows;$("save").disabled=busy||!rows||!$("confirm").checked;
  for(const b of $("list").querySelectorAll("button"))b.disabled=busy||!rows;
 };
 const edit=r=>{prior=r;$("code").value=r?.code||"";$("label").value=r?.label||"";$("active").checked=r?.active??true;$("confirm").checked=false;controls();};
 function clear(){epoch++;busy=false;rows=null;prior=null;$("list").replaceChildren();edit(null);$("status").textContent="Load catalog after fresh administrator sign-in.";sms.querySelector("[data-sms-summary-results]").replaceChildren();sms.querySelector("[data-sms-summary-status]").textContent="Refresh the stored SMS operational summary.";}
 function render(){
  $("list").replaceChildren();
  for(const r of rows||[]){const item=document.createElement("div");item.className="record-card";item.append(node("strong",r.label+" ("+r.code+")"),node("p",r.active?"Active choice":"Inactive choice"));const b=node("button","Edit catalog entry");b.type="button";b.className="secondary";b.addEventListener("click",()=>{if(live(panel)&&rows&&!busy)edit(r);});item.append(b);$("list").append(item);}
  controls();
 }
 $("load").addEventListener("click",async()=>{
  if(!live(panel)||busy)return;const serial=++epoch;busy=true;rows=null;prior=null;$("list").replaceChildren();edit(null);$("status").textContent="Loading catalog…";
  try{const v=parseCatalog(await call("hag_sport_admin",{p_action:"catalog"}));if(serial!==epoch||!live(panel))return;rows=v;$("status").textContent=rows.length+" catalog entries. Stored subscriber preferences are unchanged.";render();}
  catch{if(serial===epoch&&live(panel))$("status").textContent="Catalog unavailable. Fresh administrator verification required.";}
  finally{if(serial===epoch){busy=false;controls();}}
 });
 $("new").addEventListener("click",()=>{if(live(panel)&&rows&&!busy)edit(null);});
 for(const key of ["code","label","active"])$(key).addEventListener(key==="active"?"change":"input",()=>{$("confirm").checked=false;controls();});
 $("confirm").addEventListener("change",controls);
 $("save").addEventListener("click",async()=>{
  if(!live(panel)||busy||!rows||!$("confirm").checked)return;
  let args;try{args=catalogArgs({sportCode:$("code").value,sportLabel:$("label").value,active:$("active").checked,prior,confirmed:true});}catch{$("status").textContent="Use a valid sport code, label and confirmation.";return;}
  const serial=++epoch;busy=true;$("confirm").checked=false;controls();$("status").textContent="Checking exact catalog change…";
  try{
   const v=await call("hag_admin_sport_catalog_save",args);if(serial!==epoch||!live(panel))return;
   if(v?.ok!==true){const reasons={"subscribers-retain-sport":"Deactivation refused: active or pending subscribers explicitly selected this sport.","catalog-changed":"The catalog changed since it was loaded.","campaign-in-progress":"A campaign is authorized or awaiting delivery.","campaign-busy":"Campaign operations are currently busy.","no-change":"No change to save."};$("status").textContent=(reasons[v?.reason]||"Catalog change refused.")+" Reload the catalog before retrying.";}
   else if(v.version===1&&v.code===args.p_code&&v.label===args.p_label&&v.active===args.p_active)$("status").textContent="Catalog change recorded. Reload catalog and administrative report.";
   else throw Error("Invalid result");
  }catch{if(serial===epoch&&live(panel))$("status").textContent="Outcome unverified. Reload the catalog before retrying.";}
  finally{if(serial===epoch){busy=false;rows=null;prior=null;$("list").replaceChildren();edit(null);}}
 });
 sms.querySelector("[data-sms-summary-load]").addEventListener("click",async()=>{
  if(!live(sms))return;const serial=++epoch,out=sms.querySelector("[data-sms-summary-results]"),status=sms.querySelector("[data-sms-summary-status]");out.replaceChildren();status.textContent="Loading stored aggregate counts…";
  try{
   const v=parseSmsSummary(await call("hag_sport_admin",{p_action:"sms-delivery-summary"}));if(serial!==epoch||!live(sms))return;
   const dl=document.createElement("dl");dl.className="record-card";
   for(const [k,n] of [["Enrollment",v.enrollment_enabled?"Enabled":"Disabled"],["Dispatch",v.dispatch_enabled?"Enabled":"Disabled"],["Pending joins",v.pending_joins],["Active verified unsuppressed SMS preference records",v.active_sms],["Replies requiring review",v.review_pending],["Unmatched receipts",v.unmatched_receipts],["Daily segment reservations / limit",v.daily_reserved+" / "+v.daily_limit],["Monthly segment reservations / limit",v.monthly_reserved+" / "+v.monthly_limit]])dl.append(node("dt",k),node("dd",String(n)));
   out.append(dl);status.textContent="Database snapshot only. No Twilio request or delivery action was performed.";
  }catch{if(serial===epoch&&live(sms))status.textContent="Summary unavailable. Fresh administrator verification required.";}
 });
 for(const b of root.querySelectorAll("[data-module]"))b.addEventListener("click",clear);
 clear();return {clear};
}
