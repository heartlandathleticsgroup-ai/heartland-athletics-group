// Isolated connection contract; no driver import, network, secrets, or activation.
export const SMS_HOSTED_ADAPTER_UNLOCKED=false;
const lanes=Object.freeze({
 inbound:{role:"hag_sms_inbound",queries:["select hag_private.sms_inbound_event($1,$2,$3,$4,$5) as value"]},
 receipts:{role:"hag_sms_receipts",queries:["select hag_private.sms_webhook_receipt($1,$2,$3,$4) as value"]},
 intake:{role:"hag_sms_intake",queries:["select hag_private.sms_intake_stage($1,$2,$3,$4,$5,$6,$7,$8,$9) as value"]},
 dispatch:{role:"hag_sms_dispatch",queries:["select hag_private.sms_worker_claim($1,$2) as value","select hag_private.sms_quiet_start($1) as value","select hag_private.sms_finish_reconcile($1,$2,$3) as value"]}
});
const cycleSql=Object.freeze({inbound:"select hag_private.sms_cycle_inbound_event($1,$2,$3,$4,$5) as value",receipts:"select hag_private.sms_cycle_webhook_receipt($1,$2,$3,$4) as value"});
export function createRestrictedRoleQuery({lane,transaction,routing="legacy"}){
 const spec=lanes[lane];
 if(!spec||typeof transaction!=="function"||!["legacy","cycle"].includes(routing)||(routing==="cycle"&&!cycleSql[lane]))throw Error("SMS adapter locked");
 return async(sql,args)=>{
  if(!spec.queries.includes(sql)||!Array.isArray(args)||args.length!==[...sql.matchAll(/\$\d+/g)].length)throw Error("Unapproved query");
  return transaction(async query=>{
   // Transaction callback must pin a single connection and roll back on throw.
   await query("set local statement_timeout = '2000ms'",[]);
   await query("set local lock_timeout = '1000ms'",[]);
   await query("set local role "+spec.role,[]);
   const proof=await query("select session_user::text as login, current_user::text as capability",[]);
   if(proof?.rows?.length!==1||proof.rows[0].login!==spec.role+"_login"||proof.rows[0].capability!==spec.role)throw Error("Role proof failed");
   return query(routing==="cycle"?cycleSql[lane]:sql,args);
  });
 };
}

// Driver-shaped transaction boundary for disposable, injected connections.
// A future hosted driver must separately prove TLS, pooler identity, bounded
// connection acquisition, prepared-statement settings and session cleanup.
export function createPinnedTransactionFixture({mode,connect}){
 if(mode!=="isolated-acceptance"||typeof connect!=="function")throw Error("Transaction adapter locked");
 return async callback=>{
  if(typeof callback!=="function")throw Error("Invalid transaction callback");
  const client=await connect();
  if(!client||typeof client.query!=="function"||typeof client.release!=="function")throw Error("Invalid pinned client");
  let active=false,committing=false,discard=false;
  const query=async(sql,args)=>{
   if(!active||typeof sql!=="string"||!Array.isArray(args))throw Error("Transaction closed");
   return client.query(sql,args);
  };
  try{
   await client.query("BEGIN",[]);active=true;
   const result=await callback(query);
   active=false;committing=true;
   await client.query("COMMIT",[]);
   return result;
  }catch(error){
   active=false;
   // A failed BEGIN or ambiguous COMMIT must not return a reusable client.
   discard=true;
   try{await client.query("ROLLBACK",[]);}catch{/* discard regardless */}
   throw Error(committing?"Transaction outcome uncertain":"Transaction failed");
  }finally{
   active=false;
   // Driver contract: true destroys connection; never retry a failed commit.
   await client.release(discard);
  }
 };
}

export function createIsolatedRoleQuery({mode,...config}){
 if(mode!=="isolated-acceptance")throw Error("SMS adapter locked");
 return createRestrictedRoleQuery(config);
}
