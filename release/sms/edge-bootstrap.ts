// Never read secrets until a separately approved source unlock.
import {createPackagedHandler} from "./runtime-composition.mjs";
function required(name:string):string {
 const value=Deno.env.get(name);
 if(!value)throw Error("Missing required SMS runtime configuration");
 return value;
}
export function startEdge(lane:"inbound"|"receipts"){
 Deno.serve(createPackagedHandler({
  lane,
  loadDriver:async()=>(await import("npm:postgres@3.4.7")).default,
  loadConfig:async()=>({
   db:{host:required("HAG_SMS_POOLER_HOST"),ca:required("HAG_SMS_POOLER_CA"),password:required(lane==="inbound"?"HAG_SMS_INBOUND_DB_PASSWORD":"HAG_SMS_RECEIPTS_DB_PASSWORD")},
   twilio:{accountSid:required("HAG_SMS_TWILIO_ACCOUNT_SID"),serviceSid:required("HAG_SMS_TWILIO_SERVICE_SID"),number:required("HAG_SMS_TWILIO_NUMBER"),authToken:required("HAG_SMS_TWILIO_AUTH_TOKEN")}
  })
 }));
}
