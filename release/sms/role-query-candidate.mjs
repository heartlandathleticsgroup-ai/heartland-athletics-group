// Isolated connection contract; no driver import, network, secrets, or activation.
export const SMS_HOSTED_ADAPTER_UNLOCKED=false;
const lanes=Object.freeze({
 inbound:{role:"hag_sms_inbound",queries:["select hag_private.sms_inbound_event($1,$2,$3,$4,$5) as value"]},
 receipts:{role:"hag_sms_receipts",queries:["select hag_private.sms_webhook_receipt($1,$2,$3,$4) as value"]},
 intake:{role:"hag_sms_intake",queries:["select hag_private.sms_intake_stage($1,$2,$3,$4,$5,$6,$7,$8,$9) as value"]},
 dispatch:{role:"hag_sms_dispatch",queries:["select hag_private.sms_worker_claim($1,$2) as value","select hag_private.sms_quiet_start($1) as value","select hag_private.sms_finish_reconcile($1,$2,$3) as value"]}
});
export function createIsolatedRoleQuery({mode,lane,transaction}){
 const spec=lanes[lane];
 if(mode!=="isolated-acceptance"||!spec||typeof transaction!=="function")throw Error("SMS adapter locked");
 return async(sql,args)=>{
  if(!spec.queries.includes(sql)||!Array.isArray(args)||args.length!==[...sql.matchAll(/\$\d+/g)].length)throw Error("Unapproved query");
  return transaction(async query=>{
   // Transaction callback must pin a single connection and roll back on throw.
   await query("set local statement_timeout = '2000ms'",[]);
   await query("set local lock_timeout = '1000ms'",[]);
   await query("set local role "+spec.role,[]);
   const proof=await query("select session_user::text as login, current_user::text as capability",[]);
   if(proof?.rows?.length!==1||proof.rows[0].login!==spec.role+"_login"||proof.rows[0].capability!==spec.role)throw Error("Role proof failed");
   return query(sql,args);
  });
 };
}
