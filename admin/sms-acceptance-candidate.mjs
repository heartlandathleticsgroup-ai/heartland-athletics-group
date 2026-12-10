// Standalone review candidate. Not connected to live admin navigation.
export const ADMIN_SMS_ACCEPTANCE_RELEASED=false;
const URL="https://unrqbfngcgvqnytxbtgj.supabase.co/rest/v1/rpc/hag_sms_fixed_acceptance";
export function createSmsAcceptanceClient({mode,allowed,getBearer,publishableKey,request}){
 if(mode!=="isolated"&&(mode!=="release"||!ADMIN_SMS_ACCEPTANCE_RELEASED)||typeof allowed!=="function"||typeof getBearer!=="function"||typeof request!=="function"||(mode==="isolated"&&request===globalThis.fetch)||!/^sb_publishable_[A-Za-z0-9_-]+$/.test(publishableKey||""))throw Error("SMS acceptance unavailable");
 return async()=>{
  if(!allowed())return false;
  let bearer;try{bearer=await getBearer();}catch{return false;}
  if(!allowed()||typeof bearer!=="string"||bearer.length>8192||!/^[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+$/.test(bearer))return false;
  const c=new AbortController();let timer,reader;
  try{
   const deadline=new Promise((_,reject)=>{timer=setTimeout(()=>{c.abort();reject(Error("deadline"));},3000);});
   return await Promise.race([(async()=>{
    const r=await request(URL,{method:"POST",headers:{apikey:publishableKey,Authorization:"Bearer "+bearer,"Content-Type":"application/json"},body:"{}",credentials:"omit",cache:"no-store",redirect:"error",signal:c.signal});
    if(!allowed()||r.status!==200||r.redirected||!r.body)return false;
    reader=r.body.getReader();let size=0,parts=[];for(;;){const {done,value}=await reader.read();if(done)break;size+=value.byteLength;if(size>16)return false;parts.push(value);}
    const bytes=new Uint8Array(size);let pos=0;for(const p of parts){bytes.set(p,pos);pos+=p.byteLength;}
    return allowed()&&JSON.parse(new TextDecoder("utf-8",{fatal:true}).decode(bytes))===true;
   })(),deadline]);
  }catch{return false;}finally{clearTimeout(timer);c.abort();if(reader)void reader.cancel().catch(()=>{});}
 };
}
