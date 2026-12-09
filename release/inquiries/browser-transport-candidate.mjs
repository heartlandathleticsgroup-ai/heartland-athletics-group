import {INQUIRY_RELEASE_ENABLED} from "./contract.mjs";
import {attachInquiryCandidate} from "./browser-candidate.mjs?v=6e2";
const ENDPOINT="https://unrqbfngcgvqnytxbtgj.supabase.co/functions/v1/hag-inquiries";
// Separate action/widget; existing AI challenge is untouched.
export function inquiryWidgetSize(width){return Number.isFinite(width)&&width>=300?"flexible":"compact";}
export function mountInquiryForm(form,{enabled=INQUIRY_RELEASE_ENABLED,turnstile,siteKey,container,status,request=(url,init)=>globalThis.fetch(url,init),randomId=()=>crypto.randomUUID()}={}){
 if(!enabled||!form||!turnstile||typeof siteKey!=="string"||!siteKey||!container||typeof status!=="function")return false;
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
  const r=await request(ENDPOINT,{method:"POST",headers:{"Content-Type":"application/json"},body:JSON.stringify(body),credentials:"omit",redirect:"error",cache:"no-store",signal:AbortSignal.timeout(12000)});
  if(r.status!==202||r.redirected)return null;return r.json();
 }});
}
