// Isolated-only coordinator. No real provider transport, credentials, URL,
// secret reads or hosted worker wiring. A committed database handoff is consumed
// once; any ambiguous result remains held, never refunded or retried.
export const SMS_TRANSPORT_HANDOFF_UNLOCKED=false;
const uuid=v=>typeof v==="string"&&/^[a-f0-9]{8}-[a-f0-9]{4}-4[a-f0-9]{3}-[89ab][a-f0-9]{3}-[a-f0-9]{12}$/.test(v);
const sid=(v,p)=>typeof v==="string"&&new RegExp("^"+p+"[a-fA-F0-9]{32}$").test(v);
const held=()=>Object.freeze({outcome:"held",receipt:null,errorCode:null});
const bounded=async(fn,ms,controller)=>{
 let timer;
 try{return await Promise.race([Promise.resolve().then(fn),new Promise((_,reject)=>{timer=setTimeout(()=>{controller?.abort();reject(Error("deadline"));},ms);})]);}
 finally{clearTimeout(timer);}
};
export function createHandoffFixture({mode,accountSid,serviceSid,number,consumeCommitted,deliverFixture,authorizeMs=1000,transportMs=3000}={}){
 if(mode!=="isolated-acceptance"||!sid(accountSid,"AC")||!sid(serviceSid,"MG")||!/^\+1[2-9][0-9]{9}$/.test(number||"")||typeof consumeCommitted!=="function"||typeof deliverFixture!=="function"||deliverFixture===globalThis.fetch||
 !Number.isInteger(authorizeMs)||authorizeMs<1||authorizeMs>1000||!Number.isInteger(transportMs)||transportMs<1||transportMs>3000)throw Error("SMS transport locked");
 return async input=>{
  let request;
  try{
   if(!input||!["legacy","cycle","campaign"].includes(input.lane)||!uuid(input.ticket)||! /^\+1[2-9][0-9]{9}$/.test(input.destination||"")||
    typeof input.body!=="string"||new TextEncoder().encode(input.body).length<1||new TextEncoder().encode(input.body).length>650)return held();
   // Fixed primitives snapshotted before first await; no mutable caller object.
   request=Object.freeze({lane:input.lane,ticket:input.ticket,destination:input.destination,body:input.body,accountSid,serviceSid,number});
   const started=performance.now();
   // Must resolve only AFTER successful commit, never merely after SQL row.
   // Contract is isolated; actual role-pinned runtime needs separate review.
   if(await bounded(()=>consumeCommitted(request),authorizeMs)!==true||performance.now()-started>=authorizeMs)return held();
   const controller=new AbortController();
   try{
    // No second authorization call or retry after this point.
    const response=await bounded(()=>deliverFixture(request,controller.signal),transportMs,controller);
    if(response?.status===400&&[21610,30630].includes(response?.body?.code))return Object.freeze({outcome:"provider-blocked",receipt:null,errorCode:String(response.body.code)});
    const m=response?.body;
    if(response?.status!==201||!sid(m?.sid,"SM")||m.account_sid!==accountSid||m.messaging_service_sid!==serviceSid||m.from!==number||m.to!==request.destination)return held();
    return Object.freeze({outcome:"accepted",receipt:m.sid,errorCode:null});
   }finally{controller.abort();}
  }catch{return held();}
 };
}
