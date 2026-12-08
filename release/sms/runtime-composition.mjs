// Review package composition. No request can enable the source lock.
import {createAuthenticatedWebhook} from "./webhook-candidate.mjs";
import {createRestrictedRoleQuery} from "./role-query-candidate.mjs";
import {createPostgresTransaction} from "./postgres-driver-candidate.mjs";
export const SMS_RUNTIME_ENABLED=false;
const unavailable=async()=>{throw Error("Wrong webhook lane");};
const locked=()=>new Response(null,{status:503,headers:{"Cache-Control":"no-store","X-Content-Type-Options":"nosniff"}});
export function composeReviewWebhook({mode,lane,driver,db,twilio}){
 if(!["inbound","receipts"].includes(lane)||!["isolated-acceptance","hosted-review"].includes(mode))throw Error("SMS runtime locked");
 const transaction=createPostgresTransaction({...db,mode,lane,driver});
 const query=createRestrictedRoleQuery({lane,transaction,routing:"cycle"});
 const handlers=createAuthenticatedWebhook({...twilio,inboundQuery:lane==="inbound"?query:unavailable,receiptQuery:lane==="receipts"?query:unavailable});
 return lane==="inbound"?handlers.inbound:handlers.status;
}
// Load only the matching role's pre-existing owner-controlled configuration after
// a future, separately authorized source unlock. Never fall back to service_role,
// SUPABASE_DB_URL, generic postgres, or the other lane's password.
export function createPackagedHandler({lane,loadConfig,loadDriver}){
 if(!["inbound","receipts"].includes(lane)||typeof loadConfig!=="function"||typeof loadDriver!=="function")throw Error("Invalid webhook lane");
 return async request=>{
  if(!SMS_RUNTIME_ENABLED)return locked();
  try{
   const config=await loadConfig(lane);
   const driver=await loadDriver();
   return await composeReviewWebhook({...config,mode:"hosted-review",lane,driver})(request);
  }catch{return locked();}
 };
}
