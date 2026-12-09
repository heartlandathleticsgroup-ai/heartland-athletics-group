import {INQUIRY_RELEASE_ENABLED} from "./contract.mjs";
import {attachInquiryCandidate} from "./browser-candidate.mjs?v=6e2";
const ENDPOINT="https://unrqbfngcgvqnytxbtgj.supabase.co/functions/v1/hag-inquiries";
// Separate action/widget; existing AI challenge is untouched.
export function inquiryWidgetSize(width){return Number.isFinite(width)&&width>=300?"flexible":"compact";}
const ATTEMPT_KEY="hag.inquiry.pending.v1",uuid=v=>typeof v==="string"&&/^[a-f0-9]{8}-[a-f0-9]{4}-4[a-f0-9]{3}-[89ab][0-9a-f]{3}-[a-f0-9]{12}$/.test(v);
export function inquiryAttemptGuard(storage){
 return {
  begin(id){try{if(!uuid(id)||!storage)return false;const prior=storage.getItem(ATTEMPT_KEY);if(prior!==null&&prior!==id)return false;storage.setItem(ATTEMPT_KEY,id);return storage.getItem(ATTEMPT_KEY)===id;}catch{return false;}},
  complete(id){try{if(uuid(id)&&storage?.getItem(ATTEMPT_KEY)===id)storage.removeItem(ATTEMPT_KEY);}catch{}},
  blocked(){try{return !storage||storage.getItem(ATTEMPT_KEY)!==null;}catch{return true;}}
 };
}
function browserStorage(){try{return globalThis.sessionStorage;}catch{return null;}}
export function mountInquiryForm(form,{enabled=INQUIRY_RELEASE_ENABLED,turnstile,siteKey,container,status,request=(url,init)=>globalThis.fetch(url,init),randomId=()=>crypto.randomUUID(),attemptGuard=inquiryAttemptGuard(browserStorage())}={}){
 if(!enabled||!form||!turnstile||typeof siteKey!=="string"||!siteKey||!container||typeof status!=="function")return false;
 if(attemptGuard.blocked()){status("An earlier inquiry may have been sent, or secure browser storage is unavailable. Contact H.A.G. directly before submitting again.");return false;}
 let widget,pending=null;
 const settle=(err,token)=>{if(!pending)return;const p=pending;pending=null;clearTimeout(p.timer);if(err)p.reject(Error("Challenge unavailable"));else p.resolve(token);};
 try{
 widget=turnstile.render(container,{sitekey:siteKey,action:"hag_inquiry",size:inquiryWidgetSize(container.getBoundingClientRect?.().width),"response-field":false,execution:"execute",appearance:"interaction-only",retry:"never","refresh-expired":"never","refresh-timeout":"never",callback:token=>typeof token==="string"&&token.length>0&&token.length<=2048?settle(false,token):settle(true),"error-callback":()=>settle(true),"expired-callback":()=>settle(true),"timeout-callback":()=>settle(true)});
 }catch{return false;}
 const challenge=()=>new Promise((resolve,reject)=>{
  if(pending){reject(Error("Challenge busy"));return;}
  pending={resolve,reject,timer:setTimeout(()=>settle(true),30000)};
  try{turnstile.reset(widget);turnstile.execute(widget);}catch{settle(true);}
 });
 return attachInquiryCandidate(form,{enabled:true,challenge,randomId,status,submit:async body=>{
  if(!attemptGuard.begin(body.inquiry.requestId))throw Error("Submission not safe to retry");
  const r=await request(ENDPOINT,{method:"POST",headers:{"Content-Type":"application/json"},body:JSON.stringify(body),credentials:"omit",redirect:"error",cache:"no-store",signal:AbortSignal.timeout(12000)});
  if(r.redirected)return null;
  if(r.status===400||r.status===403){attemptGuard.complete(body.inquiry.requestId);return null;}
  if(r.status!==202)return null;
  const result=await r.json();if(result?.ok===true&&result.reference===body.inquiry.requestId)attemptGuard.complete(body.inquiry.requestId);return result;
 }});
}
