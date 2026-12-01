// Standalone draft diagnostic. No Gmail/runtime assembly, fetch, provider,
// delivery function calls, arbitrary SQL, secrets export or persistent state.
// Existing driver contract validates TLS and dispatch identity.
import {createHash,timingSafeEqual} from "node:crypto";
import {Buffer} from "node:buffer";
import {checkedDbOptions} from "../runtime/driver.mjs";
export const DIAGNOSTIC_URL="https://unrqbfngcgvqnytxbtgj.supabase.co/functions/v1/hag-gmail-dispatch-diagnostic";
const HOST="aws-1-us-east-2.pooler.supabase.com";
export const SECRET_NAMES=Object.freeze(["HAG_GMAIL_DISPATCH_DATABASE_URL","HAG_DATABASE_CA_PEM"]);
export const ACL=`(select count(*) from pg_roles where rolname in ('hag_gmail_dispatch','hag_gmail_dispatch_login') and not (rolsuper or rolbypassrls or rolcreaterole or rolcreatedb or rolinherit or rolreplication))=2
 and (select count(*) from pg_auth_members where member in ('hag_gmail_dispatch_login'::regrole,'hag_gmail_dispatch'::regrole))=1
 and exists(select 1 from pg_auth_members where member='hag_gmail_dispatch_login'::regrole and roleid='hag_gmail_dispatch'::regrole and set_option and not inherit_option and not admin_option)
 and has_schema_privilege('hag_gmail_dispatch','hag_private','usage')
 and not has_schema_privilege('hag_gmail_dispatch_login','hag_private','usage')
 and (select count(*) from pg_proc p where p.pronamespace='hag_private'::regnamespace and has_function_privilege('hag_gmail_dispatch',p.oid,'execute'))=8
 and not exists(select 1 from unnest(array['hag_private.gmail_external_admit(uuid,bigint)','hag_private.gmail_external_allowed(uuid,uuid,bigint,text,text,text)','hag_private.gmail_external_claim(uuid)','hag_private.gmail_external_reserve(uuid,uuid,uuid,text,text)','hag_private.gmail_finish(uuid,text)','hag_private.gmail_sender_test_claim(uuid)','hag_private.gmail_sender_test_finish(uuid,text)','hag_private.gmail_sender_test_start(uuid,bigint)']) s where not has_function_privilege('hag_gmail_dispatch',s,'execute'))
 and not exists(select 1 from pg_proc p where p.pronamespace='hag_private'::regnamespace and has_function_privilege('hag_gmail_dispatch_login',p.oid,'execute'))
 and not exists(select 1 from pg_roles r cross join pg_class c where r.rolname in ('hag_gmail_dispatch','hag_gmail_dispatch_login') and c.relnamespace='hag_private'::regnamespace and case when c.relkind in ('r','p','v','m','f') then has_table_privilege(r.oid,c.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER') when c.relkind='S' then has_sequence_privilege(r.oid,c.oid,'USAGE,SELECT,UPDATE') else false end)`;
export const CHECK="select case when current_user='hag_gmail_dispatch' and session_user='hag_gmail_dispatch_login' and current_database()='postgres' and current_setting('transaction_read_only')='on' and exists(select 1 from pg_roles where rolname=session_user and rolcanlogin and rolvaliduntil>clock_timestamp() and rolvaliduntil<=clock_timestamp()+interval '180 seconds') and "+ACL+" then true else false end as ok";
const HEX=/^[a-f0-9]{64}$/;
const response=(status,outcome)=>new Response(JSON.stringify({outcome}),{status,headers:{"Content-Type":"application/json","Cache-Control":"no-store","Referrer-Policy":"no-referrer","X-Content-Type-Options":"nosniff"}});
export const disabledDiagnostic=async()=>response(503,"disabled");
function validApproval(a,now){
 return a&&typeof a.digest==="string"&&HEX.test(a.digest)&&Number.isSafeInteger(a.notBefore)&&Number.isSafeInteger(a.expires)&&a.expires>a.notBefore&&a.expires-a.notBefore<=180000&&now>=a.notBefore&&now<a.expires;
}
function validRoute(req){
 if(req.method!=="POST"||req.headers.has("origin")||req.headers.has("content-encoding")||req.headers.get("content-type")!=="application/octet-stream")return false;
 const u=new URL(req.url);
 return !u.search&&!u.hash&&!u.username&&!u.password&&((u.origin==="https://unrqbfngcgvqnytxbtgj.supabase.co"&&u.pathname==="/functions/v1/hag-gmail-dispatch-diagnostic")||u.pathname==="/hag-gmail-dispatch-diagnostic");
}
async function readProof(req){
 const reader=req.body?.getReader();if(!reader)return null;
 let timer,n=0;const chunks=[];
 try{
  const deadline=new Promise((_,reject)=>{timer=setTimeout(()=>reject(Error("Body timeout")),1000);});
  while(true){const {done,value}=await Promise.race([reader.read(),deadline]);if(done)break;n+=value.byteLength;if(n>64)return null;chunks.push(value);}
  if(n!==64)return null;
  const proof=new TextDecoder("utf-8",{fatal:true}).decode(Buffer.concat(chunks));
  return HEX.test(proof)?proof:null;
 }catch{return null;}
 finally{clearTimeout(timer);void reader.cancel().catch(()=>{});}
}
async function checkDatabase(read,postgres){
 let sql,timer,result="unavailable";
 try{
  const {options}=checkedDbOptions(read(SECRET_NAMES[0]),read(SECRET_NAMES[1]),"dispatch");
  if(options.host!==HOST)return "unavailable";
  sql=postgres({...options,connect_timeout:5,idle_timeout:1,max_lifetime:15,debug:false,onnotice:()=>{}});
  const deadline=new Promise((_,reject)=>{timer=setTimeout(()=>reject(Error("Diagnostic timeout")),12000);});
  const rows=await Promise.race([sql.begin(async tx=>{
   await tx.unsafe("SET TRANSACTION READ ONLY");
   await tx.unsafe("SET LOCAL statement_timeout = '3000ms'");
   await tx.unsafe("SET LOCAL lock_timeout = '1000ms'");
   await tx.unsafe("SET LOCAL idle_in_transaction_session_timeout = '5000ms'");
   await tx.unsafe("SET LOCAL ROLE hag_gmail_dispatch");
   // Serializes concurrent valid attempts only, not a durable one-use ledger.
   const lock=await tx.unsafe("select pg_try_advisory_xact_lock(721344,28) as ok");
   if(lock.length!==1||lock[0].ok!==true)return [];
   return tx.unsafe(CHECK);
  }),deadline]);
  if(rows.length===1&&rows[0].ok===true)result="accepted";
 }catch{result="unavailable";}
 finally{
  clearTimeout(timer);
  if(sql){try{await sql.end({timeout:1});}catch{result="unavailable";}}
 }
 return result;
}
// Isolation-only factory. A future independently approved temporary package
// can call this with a privately generated challenge digest and short window.
export function createDiagnosticFixture({mode,approval,read,postgres,clock=Date.now}={}){
 if(mode!=="isolated-acceptance"||typeof read!=="function"||typeof postgres!=="function")return disabledDiagnostic;
 let consumed=false;
 return async req=>{
  try{
   if(!validApproval(approval,clock()))return response(503,"disabled");
   if(!validRoute(req))return response(403,"denied");
   const proof=await readProof(req);
   if(!proof||!validApproval(approval,clock())||!timingSafeEqual(createHash("sha256").update(proof,"utf8").digest(),Buffer.from(approval.digest,"hex")))return response(403,"denied");
   if(consumed)return response(409,"unavailable");
   consumed=true;
   const result=await checkDatabase(read,postgres);
   return response(result==="accepted"?200:503,result);
  }catch{return response(503,"unavailable");}
 };
}
