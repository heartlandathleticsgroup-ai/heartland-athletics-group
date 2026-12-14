// Read-only status. No credentials, recipient information, dispatch or authorization writes.
const flags=["intake","enrollment","cycle","release","practical","machine","ack","campaign","inbound","receipts","campaignEnabled","campaignProviderReviewed"];
const counts=["dailySegments","monthlySegments","recentTimezones","reviewedPolicies","confirmedCycles","legacyPending","cyclePending","attempts"];
export function parseSmsAuthorization(v){
 if(v?.ok!==true||v?.freshAdmin!==true||flags.some(k=>typeof v[k]!=="boolean")||counts.some(k=>!Number.isSafeInteger(v[k])||v[k]<0))throw Error("Readiness not verified");
 return {flags:flags.map(k=>[k,v[k]]),counts:counts.map(k=>[k,v[k]])};
}
const labels={intake:"Public intake",enrollment:"Enrollment",cycle:"Renewed consent",release:"Release gate",practical:"Practical dispatch gate",machine:"Machine access",ack:"Confirmation lane",campaign:"Campaign lane",inbound:"Inbound lane",receipts:"Receipt lane",campaignEnabled:"Campaign gate",campaignProviderReviewed:"Campaign provider review",dailySegments:"Daily segment allowance",monthlySegments:"Monthly segment allowance",recentTimezones:"Recently verified timezones",reviewedPolicies:"Current jurisdiction reviews",confirmedCycles:"Confirmed renewed-consent cycles",legacyPending:"Pending legacy acknowledgments",cyclePending:"Pending cycle acknowledgments",attempts:"Practical acknowledgment attempts"};
export function mountSmsAuthorizationReadiness(host,{allowed,read}){
 const d=host.ownerDocument,el=(tag,t)=>{const e=d.createElement(tag);if(t!==undefined)e.textContent=t;return e;};
 const section=el("section"),button=el("button","Check current administrator and SMS readiness"),out=el("div"),status=el("p","No current check. Fresh administrator verification is required.");
 button.type="button";status.setAttribute("role","status");section.append(el("h4","SMS authorization readiness — read only"),el("p","This confirms a current administrator session and reads aggregate gate status. It does not authorize dispatch, verify a recipient, alter policy, open enrollment or send messages."),button,status,out);host.append(section);
 let epoch=0,busy=false;
 const live=()=>allowed()&&host.isConnected&&!host.hidden;
 const clear=()=>{epoch++;busy=false;button.disabled=false;out.replaceChildren();status.textContent="No current check. Fresh administrator verification is required.";};
 const observer=new MutationObserver(()=>{if(host.hidden)clear();});observer.observe(host,{attributes:true,attributeFilter:["hidden"]});
 button.addEventListener("click",async()=>{if(!live()||busy)return;clear();const n=epoch;busy=true;button.disabled=true;status.textContent="Checking…";try{
 const v=parseSmsAuthorization(await read());if(n!==epoch||!live())return;
 const dl=el("dl");for(const [k,val] of [...v.flags,...v.counts])dl.append(el("dt",labels[k]),el("dd",typeof val==="boolean"?(val?"Enabled / recorded":"Disabled / not recorded"):String(val)));out.append(dl);
 status.textContent="Fresh administrator proof accepted. Snapshot only; no permission to send is granted.";
 }catch{if(n===epoch&&live())status.textContent="Readiness not verified. Fresh sign-in or further review may be required. No changes made.";}finally{if(n===epoch){busy=false;button.disabled=false;}}});
 return {clear};
}
