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
