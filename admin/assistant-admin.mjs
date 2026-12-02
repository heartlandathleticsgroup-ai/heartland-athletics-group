import {TEST_CASES} from "./assistant-cases.mjs?v=4";
import {PUBLIC_CONFIG,createTurnstileClient,renderPublicPlan} from "../assets/js/assistant-public-client.mjs?v=5";
import {selectTopics,validPublicPlan} from "../assets/js/assistant-public-topics.mjs";
export async function safeAcceptanceDenial(response){
 const status=response.status;
 const codes={403:["ticket_denied","challenge_failed"],429:["rate_limited","budget_locked"],503:["public_locked","guide_fallback"]};
 let code=null,reason=null;
 const reasons=["invalid-validation-input","siteverify-http-error","missing-input-secret","invalid-input-secret","missing-input-response","invalid-input-response","bad-request","timeout-or-duplicate","internal-error","siteverify-rejected","hostname-mismatch","action-mismatch","invalid-challenge-timestamp","future-challenge-timestamp","expired-challenge-timestamp","siteverify-unavailable"];
 try{const body=await response.json();if(body?.ok===false&&codes[status]?.includes(body.code)){code=body.code;if(code==="challenge_failed"&&reasons.includes(body.reason))reason=body.reason;}}catch{}
 return "HTTP "+status+(code?" — "+code:" — unclassified rejection")+(reason?" — "+reason:"");
}
export async function readPublicConfiguration({config=PUBLIC_CONFIG,request=(url,options)=>globalThis.fetch(url,options)}={}){
 const browser=config.enabled===true?"Browser AI enabled. ":"Browser AI disabled. ";
 try{
  const response=await request("https://hag-assistant-public.heartlandathleticsgroup.workers.dev/public/status",{method:"GET",credentials:"omit",cache:"no-store",redirect:"error",signal:AbortSignal.timeout(5000)});
  if(!response.ok)throw Error("status");
  const value=await response.json();
  if(value?.ok!==true||typeof value.configured!=="boolean")throw Error("status");
  return browser+(value.configured?"Worker configuration enabled; admission not proven.":"Public Worker locked.");
 }catch{return browser+"Public configuration unavailable; no live status verified."}
}
const ENDPOINT="https://unrqbfngcgvqnytxbtgj.supabase.co/functions/v1/hag-assistant-admin";
export const ASSISTANT_RELAY_RELEASED=true;
export function createAssistantAdminApi({allowed,getBearer,publishableKey,enabled=ASSISTANT_RELAY_RELEASED,request=globalThis.fetch}){
 const invoke=async(body)=>{
  if(!enabled||!allowed())throw Error("Pilot locked");
  const bearer=await getBearer();if(!allowed()||typeof bearer!=="string"||!bearer)throw Error("Access unavailable");
  const response=await request(ENDPOINT,{method:"POST",headers:{authorization:"Bearer "+bearer,apikey:publishableKey,"content-type":"application/json"},body:JSON.stringify(body),credentials:"omit",redirect:"error",signal:AbortSignal.timeout(20000)});
  if(!allowed()||!response.ok)throw Error("Pilot unavailable");
  const v=await response.json();if(!allowed()||v?.ok!==true)throw Error("Pilot unavailable");return v;
 };
 return {enabled,status:()=>invoke({action:"status"}),ticket:(caseId,digest)=>{if(!TEST_CASES.some(x=>x.id===caseId&&x.topics?.length)||!/^[a-f0-9]{64}$/.test(digest))throw Error("Invalid test");return invoke({action:"public-ticket",caseId,digest});},test:id=>{if(!TEST_CASES.some(x=>x.id===id))throw Error("Unknown test");return invoke({action:"test",caseId:id});},stop:confirm=>{if(confirm!==true)throw Error("Confirmation required");return invoke({action:"stop",confirm:true});}};
}
// Dedicated navigation for the new authorized AI module; existing dashboard modules stay unchanged.
export function selectAssistantModule(root,allowed){
 if(!root||root.hidden||!allowed())return false;
 const buttons=[...root.querySelectorAll("[data-module]")],panels=[...root.querySelectorAll("[data-module-panel]")];
 if(buttons.filter(b=>b.dataset.module==="assistant").length!==1||panels.filter(p=>p.dataset.modulePanel==="assistant").length!==1)return false;
 for(const b of buttons)b.setAttribute("aria-pressed",String(b.dataset.module==="assistant"));
 for(const p of panels)p.hidden=p.dataset.modulePanel!=="assistant";
 return true;
}
export function attachAssistantAdmin(root,{allowed,api}){
 const panel=root.querySelector("[data-assistant-admin]");if(!panel)return {clear(){}};
 const $=id=>panel.querySelector("[data-assistant-"+id+"]"),doc=panel.ownerDocument;
 const status=$("status"),select=$("case"),question=$("question"),result=$("result"),report=$("report"),confirm=$("confirm"),refresh=$("refresh"),test=$("test"),stop=$("stop");
 const publicStatus=$("public-status"),publicRefresh=$("public-refresh");
 const acceptance=$("acceptance"),acceptConsent=$("accept-consent"),acceptOutput=$("accept-output"),acceptChallenge=$("accept-challenge");
 let epoch=0,busy=false,verifiedStatus=null,acceptController=null;
 for(const x of TEST_CASES){const o=doc.createElement("option");o.value=x.id;o.textContent=x.id+" — "+x.expected;select.append(o);}
 const sync=()=>{question.textContent=TEST_CASES.find(x=>x.id===select.value)?.question||"";const locked=!api.enabled||!allowed()||busy;refresh.disabled=locked;if(publicRefresh)publicRefresh.disabled=locked;const selected=TEST_CASES.find(x=>x.id===select.value);test.disabled=locked||!verifiedStatus?.enabled||!verifiedStatus?.freePlanVerified||verifiedStatus?.stopped===true||Boolean(selected?.topics&&!verifiedStatus?.compositionAvailable);if(acceptance)acceptance.disabled=locked||!verifiedStatus?.enabled||!verifiedStatus?.freePlanVerified||verifiedStatus?.stopped!==false||!selected?.topics?.length||!acceptConsent?.checked;stop.disabled=locked||!confirm.checked;confirm.disabled=locked;};
 const clear=()=>{epoch++;acceptController?.abort();acceptController=null;if(acceptConsent)acceptConsent.checked=false;if(acceptOutput)acceptOutput.textContent="";if(publicStatus)publicStatus.textContent="Refresh public configuration. Usage counters below/above are shared with the private pilot.";busy=false;verifiedStatus=null;confirm.checked=false;result.textContent="";report.textContent="";status.textContent=api.enabled?"Refresh live pilot status.":"Private pilot relay locked. No AI request will be sent.";sync();};
 const perform=async(fn,render,onFailure)=>{if(!api.enabled||!allowed()||busy)return;const current=++epoch;busy=true;sync();status.textContent="Checking private pilot…";try{const v=await fn();if(current!==epoch||!allowed())return;render(v);status.textContent="Private pilot response verified.";}catch{if(current===epoch&&allowed()){verifiedStatus=null;report.textContent="";status.textContent="Pilot unavailable or access expired. No live result can be confirmed.";onFailure?.();}}finally{if(current===epoch){busy=false;confirm.checked=false;sync();}}};
 const showStatus=v=>{verifiedStatus=v;report.textContent="Model: "+v.model+" | Inference: "+(v.enabled?"enabled":"disabled")+" | Durable stop: "+(v.stopped?"active":"not active")+" | UTC daily attempts: "+v.dayUsed+"/"+v.dayCap+" | Minute attempts: "+v.minuteUsed+"/"+v.minuteCap+" | Hosted synthetic cases: "+(v.syntheticCaseCount??7)+" | Composition: "+(v.compositionAvailable===true?"available for private testing":"not yet verified")+" | Pilot expiry: "+(v.pilotExpiresAt||"not reported")+" | Private pilot has no public route. Usage counters are shared with the public release candidate.";};
 select.addEventListener("change",sync);confirm.addEventListener("change",sync);
 acceptConsent?.addEventListener("change",()=>{if(!acceptConsent.checked)acceptController?.abort();sync();});
 acceptance?.addEventListener("click",()=>{
  const selected=TEST_CASES.find(x=>x.id===select.value);
  if(!selected?.topics?.length||!acceptConsent?.checked||!verifiedStatus?.enabled||verifiedStatus.stopped!==false)return;
  const controller=new AbortController();acceptController=controller;
  let stage="Checking authenticated status",detail="";
  const progress=s=>{stage=s;acceptOutput.textContent=s+"…";};
  void perform(async()=>{
   progress("Checking authenticated status");
   const before=await api.status();if(!before.enabled||!before.freePlanVerified||before.stopped||!allowed()||controller.signal.aborted)throw Error("Locked");
   const topics=selectTopics(selected.question);
   if(!topics||topics.primary!==selected.expected||JSON.stringify(topics.optional)!==JSON.stringify(selected.topics))throw Error("Topic mismatch");
   progress("Cloudflare verification — complete the visible challenge if prompted");
   let token;try{token=await createTurnstileClient(doc)({sitekey:PUBLIC_CONFIG.sitekey,container:acceptChallenge,signal:controller.signal});}catch(e){const message=String(e?.message||"");if(/^challenge (?:script timeout|script blocked|script not initialized|timeout|expired|unsupported|failed(?: \([0-9]{3,8}\))?)$/.test(message))detail=message;throw e;}
   if(!allowed()||controller.signal.aborted||!acceptConsent.checked)throw Error("Cancelled");
   const digest=Array.from(new Uint8Array(await crypto.subtle.digest("SHA-256",new TextEncoder().encode(token))),x=>x.toString(16).padStart(2,"0")).join("");
   progress("Requesting signed owner-only test ticket");
   const {ticket}=await api.ticket(selected.id,digest);
   if(!allowed()||controller.signal.aborted||!acceptConsent.checked||typeof ticket!=="string")throw Error("Cancelled");
   const url=PUBLIC_CONFIG.endpoint.replace("/public/compose","/acceptance/compose");
   const opts={method:"POST",headers:{"content-type":"application/json"},credentials:"omit",cache:"no-store",redirect:"error",referrerPolicy:"no-referrer",signal:AbortSignal.any([controller.signal,AbortSignal.timeout(10000)]),body:JSON.stringify({...topics,consent:true,challenge:token,ticket})};
   progress("Running hosted public-path inference");
   const response=await globalThis.fetch(url,opts);if(!response.ok){detail=await safeAcceptanceDenial(response);throw Error("Hosted acceptance denied");}
   const value=await response.json();if(value?.ok!==true||!validPublicPlan(value.plan,topics)||!selected.topics.every(id=>value.plan.include.includes(id)))throw Error("Invalid hosted plan");
   if(!allowed()||controller.signal.aborted)throw Error("Cancelled");
   progress("Checking replay rejection");
   const replay=await globalThis.fetch(url,{...opts,signal:AbortSignal.any([controller.signal,AbortSignal.timeout(10000)])});
   progress("Verifying shared usage counters");
   const after=await api.status();
   const answer=renderPublicPlan({topics,plan:value.plan},selected.question,null);
   return {answer,after,pass:[403,429].includes(replay.status)&&after.dayUsed===before.dayUsed+1&&after.stopped===false,replayStatus:replay.status,delta:after.dayUsed-before.dayUsed};
  },v=>{acceptOutput.textContent=(v.pass?"PASS":"REVIEW REQUIRED")+" — real Turnstile + hosted public-path model — replay HTTP "+v.replayStatus+" — budget delta "+v.delta+"\n"+v.answer.answer;showStatus(v.after);},()=>{acceptOutput.textContent="REVIEW REQUIRED — "+stage+(detail?" — "+detail:"")+". No acceptance recorded. Refresh verified status before retrying.";});
 });
 refresh.addEventListener("click",()=>void perform(api.status,showStatus));
 publicRefresh?.addEventListener("click",async()=>{if(!allowed()||busy)return;const current=epoch;publicRefresh.disabled=true;const message=await readPublicConfiguration();if(current===epoch&&allowed()){publicStatus.textContent=message;sync();}});
 test.addEventListener("click",()=>{if(!verifiedStatus?.enabled||!verifiedStatus?.freePlanVerified||verifiedStatus?.stopped||TEST_CASES.find(x=>x.id===select.value)?.topics&&!verifiedStatus?.compositionAvailable)return;void perform(async()=>{const answer=await api.test(select.value);let next=null;try{next=await api.status();}catch{}return {answer,next};},({answer:v,next})=>{result.textContent=(v.passed?"PASS":"REVIEW REQUIRED")+" — "+v.mode+" — "+(v.modelEvidence===true?"model result":v.modelEvidence===false?"local guide; no model acceptance":"model evidence not reported")+" — expected "+v.expected+", actual "+v.actual+"\n"+v.answer;if(next)showStatus(next);else{verifiedStatus=null;report.textContent="Usage status unavailable; refresh before another test.";}});});
 stop.addEventListener("click",()=>{if(confirm.checked)void perform(()=>api.stop(true),showStatus);});
 root.querySelectorAll("[data-module]").forEach(b=>b.addEventListener("click",()=>{clear();if(b.dataset.module==="assistant"&&selectAssistantModule(root,allowed)&&api.enabled)void perform(api.status,showStatus);}));
 clear();return {clear};
}
