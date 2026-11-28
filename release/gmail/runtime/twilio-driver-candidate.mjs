// Review-only SMS driver. No credentials, connections or calls at module load.
// Separate roles, TLS hostname verification, fixed statements, bounded transactions.
const project="unrqbfngcgvqnytxbtgj";
const capabilities=Object.freeze({
 intake:["select hag_private.sms_intake_stage($1::uuid,$2,$3,$4,$5::text[],$6::text[],$7,$8,$9) as value"],
 inbound:["select hag_private.sms_inbound_event($1,$2,$3,$4,$5) as value"],
 receipts:["select hag_private.sms_receive_receipt($1,$2,$3,$4) as value"],
 dispatch:["select hag_private.sms_worker_claim($1::uuid,$2::bigint) as value","select hag_private.sms_quiet_start($1::uuid) as value","select hag_private.sms_finish_reconcile($1::uuid,$2,$3) as value"]
});
export function checkedSmsDbOptions(url,ca,kind){
 if(!Object.hasOwn(capabilities,kind))throw Error("Unknown SMS identity");
 const role="hag_sms_"+kind,login=role+"_login",u=new URL(url);
 if(!["postgres:","postgresql:"].includes(u.protocol)||!/^aws-[0-9]+-us-east-2\.pooler\.supabase\.com$/.test(u.hostname)||u.port!=="6543"||u.pathname!=="/postgres"||decodeURIComponent(u.username)!==login+"."+project||!u.password||u.search||u.hash)throw Error("Invalid SMS database connection");
 if(typeof ca!=="string"||ca.length>16384||!/^-----BEGIN CERTIFICATE-----[\s\S]+-----END CERTIFICATE-----\s*$/.test(ca))throw Error("Verified database CA required");
 return {role,login,options:{host:u.hostname,port:6543,database:"postgres",username:decodeURIComponent(u.username),password:decodeURIComponent(u.password),ssl:{ca,rejectUnauthorized:true,servername:u.hostname},prepare:false,max:1,connect_timeout:5,idle_timeout:10,max_lifetime:60}};
}
export function createSmsExecutor({postgres,url,ca,kind}){
 if(typeof postgres!=="function")throw Error("Pinned driver required");
 const {role,login,options}=checkedSmsDbOptions(url,ca,kind),sql=postgres(options);
 let active=false;
 return Object.freeze({
 execute:async(q,args)=>{
  if(!capabilities[kind].includes(q)||!Array.isArray(args)||active)throw Error("SMS capability unavailable");
  active=true;
  try{return await sql.begin(async tx=>{
   await tx.unsafe("SET LOCAL statement_timeout = '3000ms'");
   await tx.unsafe("SET LOCAL lock_timeout = '1000ms'");
   await tx.unsafe("SET LOCAL idle_in_transaction_session_timeout = '5000ms'");
   await tx.unsafe("SET LOCAL ROLE "+role);
   const proof=await tx.unsafe("select current_user as role, session_user as login, (select not (rolsuper or rolbypassrls or rolcreaterole or rolcreatedb or rolinherit or rolreplication) from pg_roles where rolname=session_user) as narrow");
   if(proof[0]?.role!==role||proof[0]?.login!==login||proof[0]?.narrow!==true)throw Error("Unexpected SMS identity");
   return {rows:await tx.unsafe(q,args.map(x=>Array.isArray(x)?tx.array(x,25):x))};
  });}catch{throw Error("SMS database unavailable");}finally{active=false;}
 },close:()=>sql.end({timeout:1})});
}
