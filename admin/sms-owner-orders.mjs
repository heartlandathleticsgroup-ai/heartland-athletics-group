import {parseSmsAuthorization} from "./sms-authorization-readiness.mjs?v=1";
const check=v=>{if(!v)throw Error("SMS order unavailable");};
const uuid=v=>typeof v==="string"&&/^[a-f0-9]{8}-[a-f0-9]{4}-4[a-f0-9]{3}-[89ab][a-f0-9]{3}-[a-f0-9]{12}$/.test(v);
const fields=["p_action","p_draft","p_review","p_revision","p_at","p_key","p_count"];
// Staff MFA and owner/session binding are enforced by the database. No credentials
// or destinations go through the order interface. Never repeat a mutation.
export function createOwnerOrders({client,allowed,host,data}){
 const live=()=>allowed()&&host.isConnected&&!host.hidden;
 let running=false;
 return async input=>{
  check(!running&&live()&&input&&Object.keys(input).length===fields.length&&fields.every(k=>Object.hasOwn(input,k)));
  const args=Object.freeze(Object.fromEntries(fields.map(k=>[k,input[k]])));
  const {p_action:action,p_draft:id,p_review:review,p_revision:rev,p_at:at,p_key:key,p_count:n}=args;
  check(uuid(id)&&Number.isSafeInteger(rev)&&rev>0);
  check(["checkStatus","cancelDelivery","checkDelivery","sendNow","schedule"].includes(action));
  const status=action==="checkStatus",cancel=action==="cancelDelivery",quote=action==="checkDelivery";
  if(status&&key===null)check(review===null);
  else check(uuid(review)&&(quote?key===null:uuid(key)));
  if(status||cancel||quote)check(n===null);
  else check(Number.isSafeInteger(n)&&n>0&&n<=33);
  if(action==="schedule"||quote&&at!==null)check(typeof at==="string"&&Number.isFinite(Date.parse(at))&&new Date(at).toISOString()===at);
  else check(at===null);
  running=true;
  try{
   if(!status&&!cancel){
    const state=data(await client.rpc("hag_sms_admin_readiness"));
    parseSmsAuthorization(state);
    check(["machine","practical","release","inbound","receipts","campaign","campaignEnabled","campaignProviderReviewed"].every(k=>state[k]===true));
    check(state.reviewedPolicies>0&&state.recentTimezones>0&&state.dailySegments>=10&&state.monthlySegments>=10);
   }
   check(live());
   const result=data(await client.rpc("hag_sms_order_admin",args));
   check(live()&&result?.ok===true&&result.draft===id&&result.action===action);
   return result;
  }finally{running=false;}
 };
}
