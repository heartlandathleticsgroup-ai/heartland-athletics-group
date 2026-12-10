// Future SMS-only intake. Existing email route and public SMS evidence unchanged.
export const SMS_FIXED_INTAKE_RELEASED=false;
export const SMS_RPC_URL="https://unrqbfngcgvqnytxbtgj.supabase.co/rest/v1/rpc/hag_sms_fixed_intake";
const NUMBER="+18339470815";
const PUBLISHABLE_KEY="sb_publishable_JeTzqF2gS0-pEHLs3VLOmg_GmK22bon"; // Existing public browser key, not privileged.
const uuid=v=>typeof v==="string"&&/^[a-f0-9]{8}-[a-f0-9]{4}-4[a-f0-9]{3}-[89ab][0-9a-f]{3}-[a-f0-9]{12}$/.test(v);
const hex=b=>Array.from(b,x=>x.toString(16).padStart(2,"0")).join("");
export function createFixedSmsIntake({mode,request,cryptoSource=globalThis.crypto}){
 if(mode!=="isolated"&&(mode!=="release"||!SMS_FIXED_INTAKE_RELEASED)||typeof request!=="function"||(mode==="isolated"&&request===globalThis.fetch))throw Error("SMS enrollment unavailable");
 let pending=null,busy=false;
 return async payload=>{
  const f=payload?.form,s=f?.sms;
  if(payload?.action!=="sport-subscribe"||payload.version!=="hag-sports-v1"||!uuid(payload.requestId)||f?.adult!==true||f.email?.enabled!==false||s?.enabled!==true||s.consent!==true||!/^\+1[2-9][0-9]{9}$/.test(s.destination||"")||typeof f.name!=="string"||!f.name.trim()||f.name.length>120||!Array.isArray(s.sports)||!Array.isArray(s.updates))throw Error("SMS enrollment unavailable");
  const fields={p_id:payload.requestId,p_name:f.name,p_adult:true,p_dest:s.destination,p_sports:s.sports,p_updates:s.updates,p_consent:true,p_version:payload.version},identity=JSON.stringify(fields);
  if(busy)throw Error("SMS enrollment unavailable");busy=true;
  try{
  if(pending?.identity!==identity||Date.now()-pending.createdAt>=900000){
   const code=hex(cryptoSource.getRandomValues(new Uint8Array(12)));
   const hash=hex(new Uint8Array(await cryptoSource.subtle.digest("SHA-256",new TextEncoder().encode(code))));
   pending={identity,code,hash,createdAt:Date.now()};
  }
  const attempt=pending,controller=new AbortController();let timer;
  try{
   const deadline=new Promise((_,reject)=>{timer=setTimeout(()=>{controller.abort();reject(Error("deadline"));},5000);});
   const result=await Promise.race([(async()=>{
    const r=await request(SMS_RPC_URL,{method:"POST",headers:{apikey:PUBLISHABLE_KEY,"Content-Type":"application/json"},body:JSON.stringify({...fields,p_hash:attempt.hash}),cache:"no-store",credentials:"omit",redirect:"error",referrerPolicy:"no-referrer",signal:controller.signal});
    if(r.status!==200||r.redirected||!r.body)return false;
    const reader=r.body.getReader();let size=0,parts=[];
    try{for(;;){const {done,value}=await reader.read();if(done)break;size+=value.byteLength;if(size>128)return false;parts.push(value);}const bytes=new Uint8Array(size);let n=0;for(const p of parts){bytes.set(p,n);n+=p.length;}return JSON.parse(new TextDecoder("utf-8",{fatal:true}).decode(bytes));}finally{void reader.cancel().catch(()=>{});}
   })(),deadline]);
   const expiry=typeof result?.expiresAt==="string"?Date.parse(result.expiresAt):NaN,remaining=expiry-Date.now();
   if(!Number.isFinite(remaining)||remaining<=0||remaining>905000)return {smsConfirmation:null};
   return {smsConfirmation:{number:NUMBER,command:"JOIN "+attempt.code,expiresMinutes:Math.max(1,Math.ceil(remaining/60000))}};
  }catch{throw Error("SMS enrollment unavailable");}finally{clearTimeout(timer);controller.abort();}
  }finally{busy=false;}
 };
}
