// Temporary review-only UI; production source is locked. No token or ticket output.
export const SMS_CANARY_UI_ENABLED=false;
const success=/^cafe0000-[a-f0-9]{4}-4[a-f0-9]{3}-[89ab][a-f0-9]{3}-[a-f0-9]{12}$/;
const fault=/^cafe0001-[a-f0-9]{4}-4[a-f0-9]{3}-[89ab][a-f0-9]{3}-[a-f0-9]{12}$/;
const absent="cafe0000-0000-4000-8000-000000000001";
export function validCanaryTickets(f,s){return typeof f==="string"&&typeof s==="string"&&fault.test(f)&&success.test(s)&&s!==absent;}
const safeStatus=n=>Number.isInteger(n)&&n>=100&&n<=599?n:null;
async function result(response){
 const status=safeStatus(response?.status);
 if(!status||response.redirected||!response.body||typeof response.body.getReader!=="function")return {status,passed:null};
 const reader=response.body.getReader();let bytes=0;const pieces=[];
 try{
  for(;;){const {done,value}=await reader.read();if(done)break;bytes+=value.byteLength;if(bytes>64)return {status,passed:null};pieces.push(value);}
  const all=new Uint8Array(bytes);let offset=0;for(const p of pieces){all.set(p,offset);offset+=p.byteLength;}
  const v=JSON.parse(new TextDecoder("utf-8",{fatal:true}).decode(all));
  return {status,passed:v&&typeof v==="object"&&Object.keys(v).length===1&&typeof v.passed==="boolean"?v.passed:null};
 }catch{return {status,passed:null};}finally{void reader.cancel().catch(()=>{});}
}
export function createCanaryAcceptance({enabled=SMS_CANARY_UI_ENABLED,allowed,diagnostic,invoke}){
 let phase="idle",epoch=0,controller=null;
 const live=()=>enabled===true&&allowed()===true;
 const clear=()=>{epoch++;controller?.abort();controller=null;phase="idle";};
 const ready=async()=>{
  if(!live()||phase!=="idle")return false;
  const n=++epoch;phase="checking";
  try{const ok=await diagnostic();if(n!==epoch)return false;phase=ok===true&&live()?"ready":"stopped";return phase==="ready";}
  catch{if(n===epoch)phase="stopped";return false;}
 };
 const run=async(f,s,onResult=()=>{})=>{
  if(!live()||phase!=="ready"||!validCanaryTickets(f,s))return false;
  phase="running";const n=++epoch;const c=new AbortController();controller=c;
  const current=()=>n===epoch&&!c.signal.aborted&&live();
  const cases=[["Unissued ticket",absent,403],["Intentional failure",f,409],["Failure replay",f,403],["Synthetic success",s,200],["Success replay",s,403]];
  try{
   for(const [label,id,expected] of cases){
    if(!current())return false;
    const signal=AbortSignal.any([c.signal,AbortSignal.timeout(10000)]);
    const v=await result(await invoke(id,signal));
    if(!current())return false;
    const ok=v.status===expected&&v.passed===(expected===200);
    onResult({label,status:v.status,passed:v.passed,ok});
    if(!ok)return false;
   }
   return true;
  }catch{return false;}
  finally{if(n===epoch){phase="stopped";controller=null;}c.abort();}
 };
 return {ready,run,clear,state:()=>phase};
}
export function attachSmsCanaryAcceptance(root,{enabled=SMS_CANARY_UI_ENABLED,allowed,diagnostic,invoke}){
 if(!enabled||!root)return {clear(){}};
 const doc=root.ownerDocument,make=(tag,label)=>{const e=doc.createElement(tag);if(label)e.textContent=label;return e;};
 const section=make("section");section.className="record-card";section.setAttribute("aria-label","Temporary synthetic SMS acceptance");
 const title=make("h3","Temporary SMS synthetic acceptance"),desc=make("p","Synthetic fixtures only. Check readiness before requesting authorization. No SMS is sent.");
 const check=make("button","Check readiness"),run=make("button","Run synthetic acceptance");
 check.type=run.type="button";run.disabled=true;
 const status=make("p","Check readiness first.");status.setAttribute("role","status");status.setAttribute("aria-live","polite");
 const results=make("ol");results.setAttribute("aria-label","Sanitized test results");
 const inputs=["Intentional failure authorization","Synthetic success authorization"].map(label=>{const l=make("label",label),i=make("input");i.type="text";i.autocomplete="off";i.spellcheck=false;i.maxLength=36;i.disabled=true;l.append(i);return {l,i};});
 const api=createCanaryAcceptance({enabled,allowed:()=>allowed()&&!root.hidden,diagnostic,invoke});
 let generation=0;
 const sync=()=>{const ready=api.state()==="ready"&&allowed()&&!root.hidden;for(const {i} of inputs)i.disabled=!ready;run.disabled=!ready||!validCanaryTickets(inputs[0].i.value.trim(),inputs[1].i.value.trim());check.disabled=api.state()!=="idle"||!allowed()||root.hidden;};
 const clear=()=>{generation++;api.clear();for(const {i} of inputs)i.value="";results.replaceChildren();status.textContent="Check readiness first.";sync();};
 check.addEventListener("click",async()=>{if(check.disabled)return;const n=++generation;status.textContent="Checking current administrator access…";check.disabled=true;const ok=await api.ready();if(n!==generation)return;status.textContent=ok?"READY — request the two short-lived synthetic authorizations.":"STOP — administrator readiness not verified. No test sent.";sync();});
 for(const {i} of inputs)i.addEventListener("input",sync);
 run.addEventListener("click",async()=>{if(run.disabled)return;const n=++generation,f=inputs[0].i.value.trim(),s=inputs[1].i.value.trim();for(const {i} of inputs){i.value="";i.disabled=true;}run.disabled=true;status.textContent="Running synthetic acceptance…";results.replaceChildren();
  const ok=await api.run(f,s,v=>{if(n===generation)results.append(make("li",v.label+" — HTTP "+(v.status??"unavailable")+" — "+(v.passed===null?"unverified":String(v.passed))));});
  if(n!==generation)return;status.textContent=ok?"SYNTHETIC INVOCATIONS COMPLETE — cleanup and log review required.":"STOP — unexpected or unavailable result. Do not retry.";sync();
 });
 section.append(title,desc,check,...inputs.map(x=>x.l),run,status,results);root.prepend(section);
 // Existing auth lifecycle calls this on lock; readiness is re-evaluated when authorized.
 return {clear,refreshAccess:sync};
}
