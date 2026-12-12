// Separate acceptance gate. Never poll or run provider checks on sign-in.
export const READINESS_RELEASED=false;
const checks=[
 ["bucketsReady","Private PDF bucket configuration"],
 ["publishableKeyPresent","Publishable key present"],
 ["turnstileSecretPresent","Challenge configuration present"],
 ["machineEmailMatches","Dedicated account configured"],
 ["machinePasswordPresent","Machine credential present"],
 ["machineLoginVerified","Machine sign-in"],
 ["disabledMachineDenied","Disabled registration identity denied"],
 ["sessionCleanupConfirmed","Diagnostic session closed"]
];
export function summary(value){
 if(!["ok","ownerVerified","documentClosed","campaignClosed","machineDisabled"].every(k=>value?.[k]===true))
   return "Readiness unavailable. Verify Master Administrator access and release locks.";
 return checks.map(([key,label])=>label+" — "+(value[key]===true?"confirmed":"unverified")).join("\n")+
   "\nLive challenge and file transfers require separate acceptance. Enrollment remains locked.";
}
export function mountReadiness(host,allowed,invoke){
 const run=document.createElement("button"),result=document.createElement("pre");
 run.type="button";
 run.textContent="Run Master Administrator readiness check";
 result.setAttribute("role","status");
 result.style.whiteSpace="pre-wrap";
 let epoch=0;
 run.onclick=async()=>{
   if(run.disabled||!allowed()||!confirm("Check closed gates and attempt one dedicated machine sign-in?"))return;
   const ticket=++epoch;
   run.disabled=true;
   result.textContent="Checking…";
   let value;
   try{value=await invoke();}catch{/* Never display provider details. */}
   if(ticket!==epoch)return;
   result.textContent=allowed()?summary(value):"";
   run.disabled=false;
 };
 host.append(run,result);
 return {clear(){epoch++;result.textContent="";run.disabled=false;}};
}
