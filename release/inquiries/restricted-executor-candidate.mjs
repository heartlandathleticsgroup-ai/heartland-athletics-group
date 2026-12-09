import {INQUIRY_HOSTED_RUNTIME_ENABLED} from "./release-flags.mjs";
// Isolated fixed SQL capability map; never accepts arbitrary SQL or browser identity.
const statements=Object.freeze({ingress:Object.freeze({admit:["select hag_private.inquiry_runtime_admit($1::uuid,$2,$3,$4,$5,$6,$7) as value",7]}),worker:Object.freeze({claim:["select hag_private.inquiry_runtime_claim() as value",0],authorize:["select hag_private.inquiry_runtime_authorize($1::uuid,$2::bigint) as value",2],finish:["select hag_private.inquiry_runtime_finish($1::uuid,$2) as value",2]}),broker:Object.freeze({broker:["select hag_private.inquiry_runtime_broker($1::uuid,$2::bigint) as value",2]})});
export function restrictedStatement(kind,operation,args){
 if(!Object.hasOwn(statements,kind)||!Object.hasOwn(statements[kind],operation)||!Array.isArray(args)||args.length!==statements[kind][operation][1])throw Error("Inquiry capability denied");
 return {sql:statements[kind][operation][0],args:[...args]};
}
export function createRestrictedInquiryExecutor({mode,kind,query}){
 if(mode!=="isolated"||typeof query!=="function"||!Object.hasOwn(statements,kind))throw Error("Inquiry executor locked");
 return async(operation,args)=>{
  const s=restrictedStatement(kind,operation,args);
  const result=await query(s.sql,s.args);
  if(result?.rows?.length!==1||!Object.hasOwn(result.rows[0],"value"))throw Error("Inquiry database unavailable");
  return result.rows[0].value;
 };
}

const PROJECT="unrqbfngcgvqnytxbtgj";
export function createHostedRestrictedInquiryExecutor({kind,postgres,url,ca}={}){
 if(!INQUIRY_HOSTED_RUNTIME_ENABLED||!Object.hasOwn(statements,kind)||typeof postgres!=="function")throw Error("Hosted inquiry executor locked");
 const role="hag_inquiry_"+kind,login=role+"_login",u=new URL(url);
 if(!["postgres:","postgresql:"].includes(u.protocol)||!/^aws-[0-9]+-us-east-2\.pooler\.supabase\.com$/.test(u.hostname)||u.port!=="6543"||u.pathname!=="/postgres"||decodeURIComponent(u.username)!==login+"."+PROJECT||!u.password||u.search||u.hash||typeof ca!=="string"||ca.length>16384||!/^-----BEGIN CERTIFICATE-----[\s\S]+-----END CERTIFICATE-----\s*$/.test(ca))throw Error("Invalid inquiry identity configuration");
 const db=postgres({host:u.hostname,port:6543,database:"postgres",username:decodeURIComponent(u.username),password:decodeURIComponent(u.password),ssl:{ca,rejectUnauthorized:true,servername:u.hostname},prepare:false,max:1,connect_timeout:5,idle_timeout:10,max_lifetime:60});
 let busy=false;
 return async(operation,args)=>{
  const s=restrictedStatement(kind,operation,args);
  if(busy)throw Error("Inquiry database busy");busy=true;
  try{return await db.begin(async tx=>{
   await tx.unsafe("SET LOCAL statement_timeout = '3000ms'");
   await tx.unsafe("SET LOCAL lock_timeout = '1000ms'");
   await tx.unsafe("SET LOCAL idle_in_transaction_session_timeout = '5000ms'");
   await tx.unsafe("SET LOCAL ROLE "+role);
   const proof=await tx.unsafe("select current_user as role, session_user as login, (select not (rolsuper or rolbypassrls or rolcreaterole or rolcreatedb or rolinherit or rolreplication) from pg_roles where rolname=session_user) as narrow");
   if(proof[0]?.role!==role||proof[0]?.login!==login||proof[0]?.narrow!==true)throw Error("Identity rejected");
   const rows=await tx.unsafe(s.sql,s.args);
   if(rows.length!==1||!Object.hasOwn(rows[0],"value"))throw Error("Unexpected response");
   return rows[0].value;
  });}catch{throw Error("Inquiry database unavailable");}finally{busy=false;}
 };
}
