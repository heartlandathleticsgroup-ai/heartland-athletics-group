import assert from "node:assert/strict";
import {readFileSync} from "node:fs";
import {MODULES,selectModule,attachDashboard} from "../admin/dashboard.mjs";
import {selectAnalyticsModule} from "../admin/analytics.mjs";
import {selectAssistantModule} from "../admin/assistant-admin.mjs";
const allModules=[...MODULES,"assistant","analytics"];
const html=readFileSync(new URL("../admin/index.html",import.meta.url),"utf8");
const js=readFileSync(new URL("../admin/dashboard.mjs",import.meta.url),"utf8");
assert.equal(MODULES.length,18);
assert.equal(new Set(MODULES).size,18);
assert.match(html,/<div id="authorized-panel" hidden>/);
assert.match(html,/auth\.js\?v=gmail-connected2/);
const dashboard=html.slice(html.indexOf('<div id="authorized-panel" hidden>'),html.indexOf('<button id="signout"'));
// Compare actual markup with the allowlist; a new menu item cannot be silently omitted.
assert.deepEqual([...dashboard.matchAll(/data-module="([^"]+)"/g)].map(m=>m[1]).sort(),[...allModules].sort());
assert.deepEqual([...dashboard.matchAll(/data-module-panel="([^"]+)"/g)].map(m=>m[1]).sort(),[...allModules].sort());
assert.match(html,/admin-workspace-release1-ai4/);
const buttons=allModules.map(id=>({dataset:{module:id},attrs:{},setAttribute(k,v){this.attrs[k]=v;},addEventListener(k,fn){this.click=fn;}}));
const panels=allModules.map(id=>({dataset:{modulePanel:id},hidden:id!=="overview"}));
const root={hidden:true,querySelectorAll(s){return s==="[data-module]"?buttons:panels;}};
assert.equal(selectModule(root,"events"),false);
assert.equal(panels.filter(x=>!x.hidden).length,1);
root.hidden=false;
attachDashboard(root);
for(const id of MODULES){
 assert.match(dashboard,new RegExp('data-module="'+id+'"'));
 assert.match(dashboard,new RegExp('id="module-'+id+'"'));
 buttons.find(b=>b.dataset.module===id).click();
 assert.equal(panels.filter(p=>!p.hidden).length,1);
 assert.equal(panels.find(p=>!p.hidden).dataset.modulePanel,id);
 assert.equal(buttons.filter(b=>b.attrs["aria-pressed"]==="true").length,1);
}
assert.equal(selectAnalyticsModule(root,()=>false),false);
assert.equal(selectAnalyticsModule(root,()=>true),true);
assert.equal(selectAssistantModule(root,()=>false),false);
assert.equal(selectAssistantModule(root,()=>true),true);
assert.equal(panels.find(p=>!p.hidden).dataset.modulePanel,"assistant");
assert.equal(panels.filter(p=>!p.hidden).length,1);
assert.equal(buttons.find(b=>b.dataset.module==="assistant").attrs["aria-pressed"],"true");
buttons.find(b=>b.dataset.module==="sms").click();
assert.equal(panels.find(p=>!p.hidden).dataset.modulePanel,"sms");
assert.equal(selectModule(root,"unknown"),false);
buttons.find(b=>b.dataset.module==="staff-management").hidden=true;assert.equal(selectModule(root,"staff-management"),false);
root.hidden=true;
assert.equal(selectModule(root,"overview"),false);
assert.equal(root.hidden,true);
assert.equal(selectAssistantModule(root,()=>true),false);
assert.doesNotMatch(js,/\b(fetch|localStorage|sessionStorage|innerHTML|eval)\b|\.rpc\(|\.auth\./);
for(const id of ["login-form","passkey-login","challenge-form","register-passkey","signout"])assert.equal((html.match(new RegExp('id="'+id+'"','g'))||[]).length,1);
console.log("Dashboard navigation, markup gate, invalid selection, and no-data assertions passed.");

const mobile=dashboard.match(/<section id="module-mobile"[\s\S]*?<\/section>/)?.[0]||"";
assert.match(mobile,/Inactive — Future Integration/);
assert.match(mobile,/No app connection or publishing enabled/);
assert.doesNotMatch(mobile,/<(?:form|button|input|a)\b/i);
assert.match(dashboard,/data-module="mobile"[^>]*>Mobile app <span class="module-state">Inactive<\/span>/);
assert.match(dashboard,/Published news/);
assert.match(dashboard,/Published events/);
assert.match(dashboard,/Published sponsor entries/);
console.log("Inactive mobile status and no integration controls verified.");

for(const v of ["contacts","inquiries","subscribers","preferences","consent","suppressions"])assert.match(dashboard,new RegExp('data-reader="'+v+'"'));
for(const v of ["sms"]){
 const section=dashboard.match(new RegExp('<section id="module-'+v+'"[\\s\\S]*?<\\/section>'))?.[0]||"";
 assert.match(section,/data-sms-planning/);
 assert.match(section,/Approving a draft does not send it/);
 assert.doesNotMatch(section,/<(?:form|a)\b/i);
 for(const field of ["sendNow","schedule","cancelDelivery","checkDelivery","approve","review"]) {
   const actions=section.match(new RegExp('<button[^>]*data-field="'+field+'"[^>]*>',"g"))||[];
   assert.equal(actions.length,1);
   assert.match(actions[0],/type="button"/);
   assert.match(actions[0],/\bdisabled\b/);
 }
}

const email=dashboard.match(/<section id="module-email"[\s\S]*?<\/section>/)?.[0]||"";
assert.match(email,/Email Campaign Center/);assert.match(email,/data-plan-save/);assert.match(email,/Refresh campaign readiness before sending or scheduling/);assert.match(dashboard,/Review &amp; send/);assert.match(email,/data-plan-review/);assert.match(email,/data-plan-schedule-save/);assert.match(email,/data-plan-send-now disabled/);assert.match(email,/data-plan-schedule-delivery disabled/);assert.match(email,/data-plan-stop disabled/);
