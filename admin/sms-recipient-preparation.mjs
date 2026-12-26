// Review only. Does not stage consent, persist timezone, install policy or send.
export const ILLINOIS_POLICY=Object.freeze({jurisdiction:"IL",opens:"09:00",closes:"19:00",weekdays:Object.freeze([1,2,3,4,5,6,7]),timezoneReviewDays:30});
export function parseRecipientPreparation(v){
 if(v?.ok!==true||v.freshAdmin!==true||!Number.isSafeInteger(v.reviewMatches)||v.reviewMatches<0||!Number.isSafeInteger(v.timezonePrerequisites)||v.timezonePrerequisites<0||typeof v.currentIllinoisPolicyMatches!=="boolean"||v.stagingAvailable!==false||v.sendAuthorized!==false)throw Error("Preparation not verified");
 return {reviewMatches:v.reviewMatches,timezonePrerequisites:v.timezonePrerequisites,currentIllinoisPolicyMatches:v.currentIllinoisPolicyMatches};
}
export function mountSmsRecipientPreparation(host,{allowed,read}){
 const d=host.ownerDocument,el=(tag,t)=>{const e=d.createElement(tag);if(t!==undefined)e.textContent=t;return e;};
 const section=el("section"),button=el("button","Review recipient and Illinois policy preparation"),status=el("p","No current review."),out=el("div");
 button.type="button";status.setAttribute("role","status");
 section.append(el("h4","Recipient and policy preparation — read only"),el("p","H.A.G. has reviewed all 50 states through June 30, 2027. The daily window is 9 AM to 7 PM in the subscriber’s local time, subject to stricter state limits. This diagnostic checks Illinois only. Use SMS readiness above for current sending controls."),el("p","START does not restore marketing consent. Genuine renewed consent must precede timezone verification. This review cannot change consent or send messages."),button,status,out);host.append(section);
 let epoch=0,busy=false;const live=()=>allowed()&&host.isConnected&&!host.hidden;
 const clear=()=>{epoch++;busy=false;button.disabled=false;out.replaceChildren();status.textContent="No current review.";};
 const observer=new MutationObserver(()=>{if(host.hidden)clear();});observer.observe(host,{attributes:true,attributeFilter:["hidden"]});
 button.addEventListener("click",async()=>{if(!live()||busy)return;clear();const n=epoch;busy=true;button.disabled=true;status.textContent="Checking…";try{
 const v=parseRecipientPreparation(await read());if(n!==epoch||!live())return;
 out.append(el("p","Matching prior consent-review records: "+v.reviewMatches),el("p","Reviewed contacts meeting basic timezone prerequisites: "+v.timezonePrerequisites),el("p","Current Illinois policy matches proposed seven-day window: "+(v.currentIllinoisPolicyMatches?"Yes":"No")),el("p","Consent staging, timezone recording, policy changes and dispatch are not available from this review."));
 status.textContent="Fresh administrator proof accepted. Preparation only.";
 }catch{if(n===epoch&&live())status.textContent="Preparation not verified. Fresh administrator sign-in may be required."; }finally{if(n===epoch){busy=false;button.disabled=false;}}});
 return {clear};
}
