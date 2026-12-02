// Aggregate-only reporting. No browsing history, API credentials, persistent storage or new privileges.
export const GROUPS=Object.freeze([
 {id:"traffic",label:"Website traffic",source:"Cloudflare Web Analytics · covered pages only",url:"https://dash.cloudflare.com/",timezone:"Match dashboard reporting dates",metrics:[["visits","Visits"],["views","Page views"]]},
 {id:"search",label:"Google search",source:"Search Console · Web search, property totals",url:"https://search.google.com/search-console/performance/search-analytics",timezone:"Pacific Time",metrics:[["clicks","Search clicks"],["impressions","Search impressions"],["position","Average position","decimal"]]},
 {id:"inquiries",label:"Accepted inquiries",source:"Formspree · reviewed aggregate totals; no names",url:"https://formspree.io/forms",timezone:"Central Time",metrics:[["program","Program / club inquiries"],["sponsor","Sponsorship inquiries"],["facility","Facility inquiries"],["other","Other inquiries"]]},
 {id:"subscriptions",label:"Subscription activity",source:"H.A.G. consent records · events, not unique people",timezone:"Central Time",metrics:[["emailRequests","Email request events"],["mackerInterest","Gus Macker notification interest events"]]},
 {id:"registrations",label:"Official registrations",source:"Authorized registration provider · accepted teams only",timezone:"Central Time",metrics:[["teams","Registered teams"]]}
]);
const day=86400000;
function dateValue(s){if(typeof s!=="string"||!/^\d{4}-\d{2}-\d{2}$/.test(s))return null;const n=Date.parse(s+"T00:00:00Z");return Number.isFinite(n)&&new Date(n).toISOString().slice(0,10)===s?n:null;}
export function period28(end,today=new Date().toISOString().slice(0,10)){
 const e=dateValue(end),t=dateValue(today);if(e===null||t===null||e>=t||e<Date.UTC(2020,0,1))return null;
 const fmt=n=>new Date(n).toISOString().slice(0,10);
 return {start:fmt(e-27*day),end,priorStart:fmt(e-55*day),priorEnd:fmt(e-28*day)};
}
export function metricValue(raw,kind="count"){
 if(raw==="")return null;
 if(typeof raw!=="string"||!/^\d+(?:\.\d{1,3})?$/.test(raw))throw Error("Enter a nonnegative number.");
 const n=Number(raw);if(!Number.isFinite(n)||n>1000000000||(kind==="count"&&!Number.isSafeInteger(n))||(kind==="decimal"&&n<1))throw Error("Invalid aggregate metric.");
 return n;
}
export function compare(current,prior){if(current===null||prior===null)return null;return {difference:current-prior,percent:prior===0?null:(current-prior)/prior*100};}
export function ctr(clicks,impressions){return clicks===null||impressions===null||impressions===0||clicks>impressions?null:100*clicks/impressions;}
export function parseGroup(group,values){
 const current={},prior={};for(const [id,,kind] of group.metrics){current[id]=metricValue(values[id]?.current??"",kind);prior[id]=metricValue(values[id]?.prior??"",kind);}
 if(group.id==="search"){
  for(const v of [current,prior])if(v.clicks!==null&&v.impressions!==null&&v.clicks>v.impressions)throw Error("Clicks cannot exceed impressions in the same property report.");
  current.ctr=ctr(current.clicks,current.impressions);prior.ctr=ctr(prior.clicks,prior.impressions);
 }
 return {current,prior};
}
export function activeEmailCount(result){return result?.version===1&&Number.isSafeInteger(result.activeEmailContacts)&&result.activeEmailContacts>=0?result.activeEmailContacts:null;}
export function selectAnalyticsModule(root,allowed=()=>false){
 if(!root||root.hidden||!allowed())return false;
 const buttons=Array.from(root.querySelectorAll('[data-module]')),panels=Array.from(root.querySelectorAll('[data-module-panel]'));
 if(!buttons.some(b=>b.dataset.module==='analytics')||!panels.some(p=>p.dataset.modulePanel==='analytics'))return false;
 for(const b of buttons)b.setAttribute('aria-pressed',String(b.dataset.module==='analytics'));
 for(const p of panels)p.hidden=p.dataset.modulePanel!=='analytics';return true;
}
export function attachAnalytics(root,{allowed=()=>false,rpc}={}){
 const panel=root?.querySelector("[data-analytics]");if(!panel)return {clear(){}};
 root.querySelector('[data-module="analytics"]')?.addEventListener('click',()=>selectAnalyticsModule(root,allowed));
 const doc=panel.ownerDocument,form=panel.querySelector("form"),fields=panel.querySelector("[data-analytics-fields]"),output=panel.querySelector("[data-analytics-output]"),status=panel.querySelector("[data-analytics-status]"),active=panel.querySelector("[data-analytics-active]"),load=panel.querySelector("[data-analytics-load]"),date=panel.querySelector("[data-analytics-end]");
 const node=(tag,text)=>{const el=doc.createElement(tag);if(text!==undefined)el.textContent=text;return el;};
 const groups=new Map();let epoch=0;
 for(const g of GROUPS){
  const section=node("section");section.className="plan-block";section.append(node("h4",g.label),node("p",g.source+" · "+g.timezone));
  if(g.url){const a=node("a","Open source dashboard");a.href=g.url;a.target="_blank";a.rel="noopener noreferrer";section.append(a);}
  const inputs={};
  for(const [id,label,kind] of g.metrics){const row=node("div");row.className="cms-actions";for(const period of ["current","prior"]){const lab=node("label",label+" — "+(period==="current"?"Current":"Prior"));const field=node("input");field.type="number";field.min=kind==="decimal"?"1":"0";field.max="1000000000";field.step=kind==="decimal"?"0.001":"1";field.inputMode="decimal";field.placeholder="Unavailable";field.id="analytics-"+id+"-"+period;lab.htmlFor=field.id;lab.append(field);row.append(lab);(inputs[id]??={})[period]=field;}section.append(row);}
  groups.set(g.id,inputs);fields.append(section);
 }
 const today=()=>{const parts=Object.fromEntries(new Intl.DateTimeFormat("en-US",{timeZone:"America/Chicago",year:"numeric",month:"2-digit",day:"2-digit"}).formatToParts(new Date()).map(x=>[x.type,x.value]));return parts.year+"-"+parts.month+"-"+parts.day;};
 const yesterday=()=>new Date(Date.parse(today()+"T00:00:00Z")-day).toISOString().slice(0,10);
 const fmt=(v,percent=false)=>v===null?"Unavailable":new Intl.NumberFormat("en-US",{maximumFractionDigits:2}).format(v)+(percent?"%":"");
 const clear=()=>{epoch++;form.reset();date.value=yesterday();output.replaceChildren();active.textContent="Unavailable — refresh authorized count.";status.textContent="Enter aggregate totals only. Blank values remain unavailable.";load.disabled=false;};
 form.addEventListener("submit",e=>{
  e.preventDefault();if(!allowed()||root.hidden)return;output.replaceChildren();
  try{
   const period=period28(date.value,today());if(!period)throw Error("Choose the last complete day of a 28-day period.");
   const reports=GROUPS.map(g=>{const inputs=groups.get(g.id);return [g,parseGroup(g,Object.fromEntries(Object.entries(inputs).map(([k,v])=>[k,{current:v.current.value,prior:v.prior.value}])))]});
   output.append(node("h4",period.start+" to "+period.end+" versus "+period.priorStart+" to "+period.priorEnd));
   for(const [g,v] of reports){
    const section=node("section");section.className="plan-block";section.append(node("h4",g.label));const dl=node("dl");dl.className="record-card";
    for(const [id,label] of [...g.metrics,...(g.id==="search"?[["ctr","Search click-through rate"]]:[])]){
     const c=v.current[id],p=v.prior[id],d=compare(c,p),suffix=id==="ctr";
     const change=d===null?"Unavailable":id==="ctr"?fmt(d.difference)+" percentage points":id==="position"?fmt(d.difference)+" positions (lower is better)":d.percent===null?fmt(d.difference)+" absolute change (prior zero)":fmt(d.percent,true);
     dl.append(node("dt",label),node("dd",fmt(c,suffix)+" · Prior "+fmt(p,suffix)+" · Change "+change));
    }
    section.append(dl);output.append(section);
   }
   status.textContent="Session report generated from manually entered aggregate totals; no cross-source conversion rate or individual attribution.";
  }catch{status.textContent="Report not generated. Check dates and numeric totals.";}
 });
 panel.querySelector("[data-analytics-clear]").addEventListener("click",clear);
 load.addEventListener("click",async()=>{
  if(!allowed()||root.hidden||typeof rpc!=="function")return;
  const id=++epoch;load.disabled=true;active.textContent="Loading authorized aggregate…";
  try{const data=await rpc("hag_admin_email_overview",{});if(id!==epoch||!allowed()||root.hidden)return;const n=activeEmailCount(data);active.textContent=n===null?"Unavailable":fmt(n)+" active, unsuppressed email methods · current snapshot (not new subscribers)";}
  catch{if(id===epoch&&allowed()&&!root.hidden)active.textContent="Unavailable — authorized aggregate could not be loaded.";}
  finally{if(id===epoch)load.disabled=false;}
 });
 clear();return {clear};
}
