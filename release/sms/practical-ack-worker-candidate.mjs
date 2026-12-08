import {REGISTERED_CONFIRMATION} from "./twilio-profile-candidate.mjs";
import {createOperationalProvider} from "./operational-provider-candidate.mjs";
import {createPostgresTransaction} from "./postgres-driver-candidate.mjs";
export const SMS_ACK_RUNTIME_UNLOCKED=false;
export const ACK_URL="https://unrqbfngcgvqnytxbtgj.supabase.co/functions/v1/hag-sms-ack-worker";
const uuid=v=>typeof v==="string"&&/^[a-f0-9]{8}-[a-f0-9]{4}-4[a-f0-9]{3}-[89ab][a-f0-9]{3}-[a-f0-9]{12}$/.test(v);
const reply=status=>new Response(null,{status,headers:{"Cache-Control":"no-store","X-Content-Type-Options":"nosniff"}});
const CALLS={take:"select hag_private.sms_practical_take($1::uuid,$2) as value",finish:"select hag_private.sms_practical_finish($1::uuid,$2,$3,$4) as value"};
export function practicalDispatchDb(transaction){
 if(typeof transaction!=="function")throw Error("Invalid restricted dispatch transaction");
 return async(name,args)=>{
  if(!Object.hasOwn(CALLS,name)||!Array.isArray(args)||args.length!==(name==="take"?2:4))throw Error("Dispatch capability denied");
  return transaction(async query=>{
   await query("set local statement_timeout = '2000ms'",[]);
   await query("set local lock_timeout = '1000ms'",[]);
   await query("set local role hag_sms_dispatch",[]);
   const proof=await query("select session_user::text as login,current_user::text as capability",[]);
   if(proof?.rows?.length!==1||proof.rows[0].login!=="hag_sms_dispatch_login"||proof.rows[0].capability!=="hag_sms_dispatch")throw Error("Dispatch role rejected");
   const r=await query(CALLS[name],args);
   if(r?.rows?.length!==1||!Object.hasOwn(r.rows[0],"value"))throw Error("Unexpected dispatch result");
   return r.rows[0].value;
  });
 };
}
export function createAckWorker({mode,db,provider}){
 if(mode!=="isolated-acceptance"&&(mode!=="hosted-review"||!SMS_ACK_RUNTIME_UNLOCKED))throw Error("SMS ack worker locked");
 if(typeof db!=="function"||typeof provider?.send!=="function")throw Error("SMS ack worker locked");
 return async req=>{
  if(req.url!==ACK_URL||req.method!=="POST"||req.headers.has("origin")||req.headers.has("content-encoding"))return reply(403);
  const n=req.headers.get("x-hag-sms-wake"),p=req.headers.get("x-hag-sms-proof");
  if(!uuid(n)||!/^[a-f0-9]{64}$/.test(p||""))return reply(403);
  // No arbitrary request payload, no recipient or message supplied by caller.
  let reader,timer;
  try{
   reader=req.body?.getReader();if(!reader)return reply(400);
   const timeout=new Promise((_,reject)=>{timer=setTimeout(()=>reject(Error("deadline")),1000);});
   let size=0;const chunks=[];
   for(;;){const {done,value}=await Promise.race([reader.read(),timeout]);if(done)break;size+=value.byteLength;if(size>16)return reply(400);chunks.push(value);}
   const bytes=new Uint8Array(size);let i=0;for(const chunk of chunks){bytes.set(chunk,i);i+=chunk.byteLength;}
   if(!/^\s*\{\s*\}\s*$/.test(new TextDecoder("utf-8",{fatal:true}).decode(bytes)))return reply(400);
  }catch{return reply(400);}finally{clearTimeout(timer);if(reader)void reader.cancel().catch(()=>{});}
  try{
   // take resolves only after the real transaction commits. A failed or
   // ambiguous commit sends nothing; no attempt is ever replayed automatically.
   const before=performance.now(),j=await db("take",[n,p]);
   if(j===null)return reply(204);
   if(!uuid(j?.ticket)||!["legacy","cycle"].includes(j.lane)||!/^\+1[2-9][0-9]{9}$/.test(j.destination||""))return reply(503);
   let result={outcome:"held",receipt:null,errorCode:null};
   if(performance.now()-before<5000){
    try{result=await provider.send(Object.freeze({ticket:j.ticket,lane:j.lane,destination:j.destination,body:REGISTERED_CONFIRMATION}));}catch{}
   }
   const ok=await db("finish",[j.ticket,result.outcome,result.receipt,result.errorCode]);
   return reply(ok===true&&result.outcome!=="held"?204:503);
  }catch{return reply(503);}
 };
}
export function packagedAckWorker({loadDb,read,driver,transport}){
 return async req=>{
  if(!SMS_ACK_RUNTIME_UNLOCKED)return reply(503);
  try{
   const db=practicalDispatchDb(createPostgresTransaction({...loadDb(),driver,mode:"hosted-review",lane:"dispatch"}));
   const provider=createOperationalProvider({mode:"hosted-review",read,transport});
   return await createAckWorker({mode:"hosted-review",db,provider})(req);
  }catch{return reply(503);}
 };
}
