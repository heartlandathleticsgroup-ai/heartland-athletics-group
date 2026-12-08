// Review-only one-shot probe. No HTTP endpoint, environment reads, business SQL or retries.
import {createHash,X509Certificate} from "node:crypto";
import {postgresOptions} from "./postgres-driver-candidate.mjs";
export const HOSTED_IDENTITY_PROBE_UNLOCKED=false;
const roles=Object.freeze({
 inbound:{cap:"hag_sms_inbound",allowed:["hag_private.sms_inbound_event(text, text, text, text, text)"]},
 receipts:{cap:"hag_sms_receipts",allowed:["hag_private.sms_receive_receipt(text, text, text, text)"]}
});
const specFor=lane=>Object.hasOwn(roles,lane)?roles[lane]:null;
const invalid=()=>Error("Identity configuration rejected");
const sha256=s=>createHash("sha256").update(s,"utf8").digest("hex");
export function validateHostedIdentityConfig({lane,config,approved}={}){
 try{
  if(!specFor(lane)||!config||!approved||
   Object.keys(config).sort().join(",")!=="ca,host,password"||
   Object.keys(approved).sort().join(",")!=="caSha256,host"||
   typeof approved.caSha256!=="string"||!/^[a-f0-9]{64}$/.test(approved.caSha256)||
   config.host!==approved.host||typeof config.ca!=="string"||
   !/^-----BEGIN CERTIFICATE-----\r?\n[A-Za-z0-9+/=\r\n]+-----END CERTIFICATE-----\r?\n?$/.test(config.ca)||
   sha256(config.ca)!==approved.caSha256||
   typeof config.password!=="string"||/[\x00-\x1f\x7f]/.test(config.password))throw invalid();
  const cert=new X509Certificate(config.ca);
  if(!cert.ca||Date.parse(cert.validFrom)>Date.now()||Date.parse(cert.validTo)<=Date.now())throw invalid();
  postgresOptions({mode:"hosted-review",lane,...config});
  return Object.freeze({valid:true,lane,hostVerified:true,certificateVerifiedAgainstRecordedFingerprint:true});
 }catch{throw invalid();}
}
const IDENTITY_SQL="select session_user::text as login, current_user::text as capability, current_setting('transaction_read_only') as read_only";
const FLAGS_SQL="select rolname,rolsuper,rolcreaterole,rolcreatedb,rolreplication,rolbypassrls,rolinherit,rolcanlogin from pg_catalog.pg_roles where rolname in (session_user,current_user) order by rolname";
const MEMBERS_SQL="select p.rolname as capability,m.admin_option,m.inherit_option,m.set_option from pg_catalog.pg_auth_members m join pg_catalog.pg_roles r on r.oid=m.member join pg_catalog.pg_roles p on p.oid=m.roleid where r.rolname=session_user order by p.rolname";
const CAP_MEMBERS_SQL="select 1 from pg_catalog.pg_auth_members m join pg_catalog.pg_roles r on r.oid=m.member where r.rolname=current_user";
const ACCESS_SQL="select has_schema_privilege(current_user,'hag_private','USAGE') as usage,has_schema_privilege(current_user,'hag_private','CREATE') as create_schema, exists(select 1 from pg_catalog.pg_class c join pg_catalog.pg_namespace n on n.oid=c.relnamespace where n.nspname in ('hag_private','public') and c.relkind in ('r','v','m','p','f') and (has_table_privilege(current_user,c.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER') or has_any_column_privilege(current_user,c.oid,'SELECT,INSERT,UPDATE,REFERENCES'))) as raw_access";
const FUNCTIONS_SQL="select n.nspname||'.'||p.proname||'('||pg_catalog.oidvectortypes(p.proargtypes)||')' as signature from pg_catalog.pg_proc p join pg_catalog.pg_namespace n on n.oid=p.pronamespace where n.nspname in ('hag_private','public') and has_schema_privilege(current_user,n.oid,'USAGE') and has_function_privilege(current_user,p.oid,'EXECUTE') order by 1";
function demand(x){if(!x)throw Error("Identity proof rejected");}
function only(rows){demand(rows?.length===1);return rows[0];}
function safeFlags(r){return ["rolsuper","rolcreaterole","rolcreatedb","rolreplication","rolbypassrls","rolinherit"].every(k=>r[k]===false);}
function accessOk(a,usage){return a.usage===usage&&a.create_schema===false&&a.raw_access===false;}
// Fixed SQL only. Exact pre-deployment legacy ACL; no proposed cycle grants.
export async function runIdentityDiagnostic({mode,lane,driver,config,approved}={}){
 const spec=specFor(lane);
 if(!spec||typeof driver!=="function")throw Error("Identity diagnostic locked");
 let options;
 if(mode==="hosted-review"){
  if(!HOSTED_IDENTITY_PROBE_UNLOCKED)throw Error("Identity diagnostic locked");
  validateHostedIdentityConfig({lane,config,approved});
  options=postgresOptions({mode,lane,...config});
 }else if(mode==="isolated-acceptance"&&config?.host==="127.0.0.1"&&config?.password==="fixture-only-not-production"&&Object.keys(config).sort().join(",")==="host,password"){
  options={...postgresOptions({mode,lane,...config}),database:"hag_sms_catalog_review"};
 }else throw Error("Identity diagnostic locked");
 const login=spec.cap+"_login";
 const rollbackMarker=new Error("intentional read-only rollback");
 let sql,timer,proof=false,finished=false,closing;
 const close=()=>closing??=Promise.resolve().then(()=>sql?.end({timeout:0}));
 try{
  sql=driver(options);
  const work=sql.begin("read only",async tx=>{
   const q=async statement=>Array.from(await tx.unsafe(statement,[],{prepare:false}));
   await q("set local statement_timeout = '2000ms'");
   await q("set local lock_timeout = '1000ms'");
   let id=only(await q(IDENTITY_SQL));
   demand(id.login===login&&id.capability===login&&id.read_only==="on");
   let flags=only(await q(FLAGS_SQL));demand(flags.rolname===login&&safeFlags(flags)&&flags.rolcanlogin===true);
   const member=only(await q(MEMBERS_SQL));
   demand(member.capability===spec.cap&&member.admin_option===false&&member.inherit_option===false&&member.set_option===true);
   demand(accessOk(only(await q(ACCESS_SQL)),false));
   demand((await q(FUNCTIONS_SQL)).length===0);
   await q("set local role "+spec.cap);
   id=only(await q(IDENTITY_SQL));demand(id.login===login&&id.capability===spec.cap&&id.read_only==="on");
   const both=await q(FLAGS_SQL);demand(both.length===2&&both.every(safeFlags)&&both.some(x=>x.rolname===spec.cap&&x.rolcanlogin===false)&&both.some(x=>x.rolname===login&&x.rolcanlogin===true));
   demand((await q(CAP_MEMBERS_SQL)).length===0);
   demand(accessOk(only(await q(ACCESS_SQL)),true));
   const functions=(await q(FUNCTIONS_SQL)).map(x=>x.signature);
   demand(JSON.stringify(functions)===JSON.stringify(spec.allowed));
   proof=true;
   throw rollbackMarker;
  });
  const deadline=new Promise((_,reject)=>{timer=setTimeout(()=>{void close().catch(()=>{});reject(Error("Identity deadline"));},6000);});
  try{await Promise.race([work,deadline]);}catch(e){if(e===rollbackMarker&&proof)finished=true;else throw e;}
  demand(finished);
  await close();
  return Object.freeze({passed:true,lane,readOnly:true,rollbackRequested:true,connectionClosed:true,exactRole:true,exactLegacyFunctionAllowlist:true});
 }catch{throw Error("Identity diagnostic failed; stop and restore login lock");}
 finally{clearTimeout(timer);try{await close();}catch{throw Error("Identity diagnostic cleanup failed; stop and restore login lock");}}
}
