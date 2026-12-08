// Read-only provider lookup contract. No live transport, credentials, or dispatch.
export const SMS_RECONCILIATION_UNLOCKED=false;
const sid=(x,p)=>typeof x==="string"&&new RegExp("^"+p+"[a-fA-F0-9]{32}$").test(x);
const phone=x=>typeof x==="string"&&/^\+1[2-9][0-9]{9}$/.test(x);
const statuses=new Set(["accepted","queued","sending","sent","delivered","undelivered","failed","canceled"]);
export function createReconciliationFixture({mode,accountSid,serviceSid,number,lookup,record}){
 if(mode!=="isolated-acceptance"||!sid(accountSid,"AC")||!sid(serviceSid,"MG")||!phone(number)||typeof lookup!=="function"||lookup===globalThis.fetch||typeof record!=="function")throw Error("Reconciliation locked");
 return async attempt=>{
  // No discovery by phone number, content matching, or retry of a held attempt.
  if(!attempt||attempt.state!=="accepted"||!sid(attempt.providerSid,"SM")||!phone(attempt.destination))return "held";
  const messageSid=attempt.providerSid,destination=attempt.destination;
  const url="https://api.twilio.com/2010-04-01/Accounts/"+accountSid+"/Messages/"+messageSid+".json";
  let timer;
  try{
   const r=await Promise.race([Promise.resolve().then(()=>lookup(Object.freeze({url,method:"GET",redirect:"error"}))),new Promise((_,reject)=>{timer=setTimeout(()=>reject(Error("deadline")),2000)})]);
   const m=r?.body;
   if(r?.status!==200||r.redirected===true||m?.sid!==messageSid||m.account_sid!==accountSid||m.messaging_service_sid!==serviceSid||m.from!==number||m.to!==destination||!statuses.has(m.status))return "held";
   const error=m.error_code==null?null:String(m.error_code);
   if(error!==null&&!/^\d{1,8}$/.test(error))return "held";
   return await record(Object.freeze({messageSid,destination,status:m.status,errorCode:error}))===true?"recorded":"held";
  }catch{return "held";}finally{clearTimeout(timer);}
 };
}

// Transport factory for isolated review. Caller supplies the existing credential
// and a fetch-compatible transport. Never construct a list/search or POST URL.
// Production wiring is deliberately absent; no environment secrets are read.
export function createBoundedLookup({mode,accountSid,authToken,transport,deadlineMs=1500,maxBytes=32768}){
 if(mode!=="isolated-acceptance"||!sid(accountSid,"AC")||!/^[A-Za-z0-9]{32}$/.test(authToken||"")||typeof transport!=="function"||transport===globalThis.fetch||!Number.isInteger(deadlineMs)||deadlineMs<1||deadlineMs>1500||!Number.isInteger(maxBytes)||maxBytes<1||maxBytes>32768)throw Error("Provider transport locked");
 const prefix="https://api.twilio.com/2010-04-01/Accounts/"+accountSid+"/Messages/";
 return async req=>{
  if(req?.method!=="GET"||req.redirect!=="error"||typeof req.url!=="string"||!req.url.startsWith(prefix)||!/^SM[a-fA-F0-9]{32}\\.json$/.test(req.url.slice(prefix.length)))throw Error("Unapproved provider lookup");
  const controller=new AbortController();let reader,timer;
  const timeout=new Promise((_,reject)=>{timer=setTimeout(()=>{controller.abort();reject(Error("Provider deadline"));},deadlineMs)});
  try{
   const response=await Promise.race([Promise.resolve().then(()=>transport(req.url,{method:"GET",redirect:"error",cache:"no-store",credentials:"omit",headers:{Authorization:"Basic "+btoa(accountSid+":"+authToken),Accept:"application/json"},signal:controller.signal})),timeout]);
   if(response?.status!==200||response.redirected||!response.body||!/^application\\/json(?:\\s*;|$)/i.test(response.headers.get("content-type")||""))throw Error("Invalid provider response");
   const len=response.headers.get("content-length");if(len!==null&&(!/^\\d+$/.test(len)||Number(len)>maxBytes))throw Error("Provider response too large");
   reader=response.body.getReader();let size=0;const chunks=[];
   while(true){const {done,value}=await Promise.race([reader.read(),timeout]);if(done)break;size+=value.byteLength;if(size>maxBytes)throw Error("Provider response too large");chunks.push(value);}
   const bytes=new Uint8Array(size);let offset=0;for(const chunk of chunks){bytes.set(chunk,offset);offset+=chunk.byteLength;}
   const m=JSON.parse(new TextDecoder("utf-8",{fatal:true}).decode(bytes));
   if(!m||typeof m!=="object"||Array.isArray(m))throw Error("Invalid provider object");
   // Strip body, media, links and other provider PII before returning the record.
   const {sid,account_sid,messaging_service_sid,from,to,status,error_code}=m;
   return {status:200,redirected:false,body:{sid,account_sid,messaging_service_sid,from,to,status,error_code}};
  }finally{clearTimeout(timer);controller.abort();if(reader)void reader.cancel().catch(()=>{});}
 };
}
