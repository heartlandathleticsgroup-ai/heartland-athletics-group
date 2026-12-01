import {communicationsMode} from "./communications-mode.mjs";
// Offline candidate: no connection at import, no environment access, no provider transport.
const PROJECT="unrqbfngcgvqnytxbtgj";
const probeQueries=Object.freeze({email:"select hag_private.email_campaign_identity_probe_redeem($1::uuid,$2) as value",broker:"select hag_private.email_campaign_identity_probe_complete($1::uuid) as value"});
const map=Object.freeze({
 broker:Object.freeze({
  [probeQueries.broker]:[probeQueries.broker,1,[0]],
  "select hag_private.campaign_runtime_broker_read($1::uuid,$2::bigint) as value":["select hag_private.campaign_runtime_broker_read($1::uuid,$2::bigint) as value",2,[0,1]]
 }),
 email:Object.freeze({
  [probeQueries.email]:[probeQueries.email,2,[0,1]],
  "select hag_private.email_campaign_native_redeem($1::uuid,$2) as value":["select hag_private.email_campaign_native_redeem($1::uuid,$2) as value",2,[0,1]],
  "select hag_private.email_campaign_native_complete($1::uuid,$2::integer) as value":["select hag_private.email_campaign_native_complete($1::uuid,$2::integer) as value",2,[0,1]],
  "select hag_private.campaign_runtime_email_authorize($1::uuid,$2::bigint,$3,$4,$5) as value":["select hag_private.campaign_runtime_email_authorize($1::uuid,$2::bigint,$3,$4,$5) as value",5,[0,1,2,3,4]],
  "select hag_private.campaign_channel_ready($1) as value":["select hag_private.campaign_runtime_email_ready() as value",1,[]],
  "select hag_private.campaign_signed_claim($1,$2::uuid,$3::bigint) as value":["select hag_private.campaign_runtime_email_claim($1::uuid,$2::bigint) as value",3,[1,2]],
  "select hag_private.campaign_email_generation() as value":["select hag_private.campaign_runtime_email_generation() as value",0,[]],
  "select hag_private.campaign_prepare_email($1::uuid,$2::uuid,$3::bigint,$4::uuid,$5,$6::bigint) as value":["select hag_private.campaign_runtime_email_prepare($1::uuid,$2::uuid,$3::bigint,$4::uuid,$5,$6::bigint) as value",6,[0,1,2,3,4,5]],
  "select hag_private.campaign_finish_provider($1::uuid,$2,$3,$4) as value":["select hag_private.campaign_runtime_email_finish($1::uuid,$2,$3) as value",4,[0,2,3]]
 }),
 sms:Object.freeze({
  "select hag_private.campaign_runtime_sms_authorize($1::uuid,$2,$3) as value":["select hag_private.campaign_runtime_sms_authorize($1::uuid,$2,$3) as value",3,[0,1,2]],
  "select hag_private.campaign_channel_ready($1) as value":["select hag_private.campaign_runtime_sms_ready() as value",1,[]],
  "select hag_private.campaign_signed_claim($1,$2::uuid,$3::bigint) as value":["select hag_private.campaign_runtime_sms_claim($1::uuid,$2::bigint) as value",3,[1,2]],
  "select hag_private.campaign_start_rendered($1::uuid,$2::uuid,$3::bigint,$4::uuid,$5,$6,$7,$8) as value":["select hag_private.campaign_runtime_sms_start($1::uuid,$2::uuid,$3::bigint,$4::uuid,$5,$6) as value",8,[0,1,2,3,5,6]],
  "select hag_private.campaign_finish_provider($1::uuid,$2,$3,$4) as value":["select hag_private.campaign_runtime_sms_finish($1::uuid,$2,$3) as value",4,[0,2,3]]
 }),
 receipts:Object.freeze({
  "select hag_private.campaign_receive_receipt($1,$2,$3,$4) as value":["select hag_private.campaign_runtime_receipts_record($1,$2,$3,$4) as value",4,[0,1,2,3]]
 })
});
export function campaignRestrictedStatement(kind,q,args,acceptanceOnly=false){
 if(acceptanceOnly===true){if(![probeQueries[kind],kind==="email"?"select hag_private.campaign_channel_ready($1) as value":kind==="broker"?"select hag_private.campaign_runtime_broker_read($1::uuid,$2::bigint) as value":null].includes(q))throw Error("Acceptance capability denied");}
 else if(Object.values(probeQueries).includes(q))throw Error("Acceptance capability denied");
 if(!Object.hasOwn(map,kind)||!Object.hasOwn(map[kind],q)||!Array.isArray(args))throw Error("Campaign capability denied");
 const [sql,n,indices]=map[kind][q];
 if(args.length!==n)throw Error("Campaign argument count");
 if(q.includes("campaign_channel_ready")||q.includes("campaign_signed_claim")){if(args[0]!==kind)throw Error("Channel mismatch");}
 if(q.includes("campaign_finish_provider")&&args[1]!==kind)throw Error("Channel mismatch");
 if(q.includes("campaign_start_rendered")&&(args[4]!==kind||args[7]!==null))throw Error("Channel mismatch");
 return {sql,args:indices.map(i=>args[i])};
}
export function createRestrictedCampaignExecutor({mode,postgres,url,ca,kind,acceptanceOnly=false}){
 if(acceptanceOnly&&(mode!=="isolated-acceptance"||!["email","broker"].includes(kind)))throw Error("Acceptance mode denied");
 if(!communicationsMode(mode)||typeof postgres!=="function"||!Object.hasOwn(map,kind))throw Error("Campaign runtime disabled");
 const role="hag_campaign_"+kind,login=role+"_login",u=new URL(url);
 if(!["postgres:","postgresql:"].includes(u.protocol)||!/^aws-[0-9]+-us-east-2\.pooler\.supabase\.com$/.test(u.hostname)||u.port!=="6543"||u.pathname!=="/postgres"||decodeURIComponent(u.username)!==login+"."+PROJECT||!u.password||u.search||u.hash||typeof ca!=="string"||ca.length>16384||!/^-----BEGIN CERTIFICATE-----[\s\S]+-----END CERTIFICATE-----\s*$/.test(ca))throw Error("Invalid restricted campaign connection");
 const db=postgres({host:u.hostname,port:6543,database:"postgres",username:decodeURIComponent(u.username),password:decodeURIComponent(u.password),ssl:{ca,rejectUnauthorized:true,servername:u.hostname},prepare:false,max:1,connect_timeout:5,idle_timeout:10,max_lifetime:60});
 let busy=false;
 return Object.freeze({execute:async(q,args)=>{
  const stmt=campaignRestrictedStatement(kind,q,args,acceptanceOnly);
  if(busy)throw Error("Campaign executor busy");
  busy=true;
  try{return await db.begin(async tx=>{
   await tx.unsafe("SET LOCAL statement_timeout = '3000ms'");
   await tx.unsafe("SET LOCAL lock_timeout = '1000ms'");
   await tx.unsafe("SET LOCAL idle_in_transaction_session_timeout = '5000ms'");
   await tx.unsafe("SET LOCAL ROLE "+role);
   const proof=await tx.unsafe("select current_user as role, session_user as login, (select not (rolsuper or rolbypassrls or rolcreaterole or rolcreatedb or rolinherit or rolreplication) from pg_roles where rolname=session_user) as narrow");
   if(proof[0]?.role!==role||proof[0]?.login!==login||proof[0]?.narrow!==true)throw Error("Unexpected campaign identity");
   const rows=await tx.unsafe(stmt.sql,stmt.args);
   // postgres.js intentionally returns int8 as text. Only normalize this
   // one scalar and reject overflow, negatives and malformed responses.
   if(stmt.sql==="select hag_private.campaign_runtime_email_generation() as value"){
    if(rows.length!==1||!Object.hasOwn(rows[0],"value"))throw Error("Invalid generation result");
    const v=rows[0].value;
    if(v===null)return {rows:[{value:null}]};
    const g=typeof v==="string"&&/^(0|[1-9][0-9]*)$/.test(v)?Number(v):v;
    if(!Number.isSafeInteger(g)||g<0)throw Error("Invalid Gmail generation");
    return {rows:[{value:g}]};
   }
   return {rows};
  });}catch{throw Error("Campaign database unavailable");}finally{busy=false;}
 },close:()=>db.end({timeout:1})});
}
