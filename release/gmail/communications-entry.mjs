// Draft Deno entrypoint. Explicitly not included in a deployed bundle.
// The same pinned dependency and frozen lock as the existing Gmail release.
import postgres from "npm:postgres@3.4.9";
import {oneClickMode} from "./runtime/one-click-candidate.mjs";
import {createIntegratedCommunications,createEmailOnlyCommunications,disabledCommunications,COMMUNICATIONS_RUNTIME_RELEASE_UNLOCKED} from "./runtime/integrated-communications.mjs";
// Two source locks plus independent environment and durable database gates.
// Provisioning secrets cannot enable this code.
export const HOSTED_COMMUNICATIONS_ENTRY_UNLOCKED=false;
export function createHostedCommunicationsRuntime(kind){
 if(!HOSTED_COMMUNICATIONS_ENTRY_UNLOCKED||!COMMUNICATIONS_RUNTIME_RELEASE_UNLOCKED)return disabledCommunications();
 const read=name=>Deno.env.get(name),enabled=name=>read(name)==="true";
 if(read("HAG_COMMUNICATIONS_RUNTIME_STATE")!=="approved-runtime")return disabledCommunications();
 try{
  const database=(prefix,kinds)=>Object.fromEntries(kinds.map(k=>[k,read("HAG_"+prefix+"_"+k.toUpperCase()+"_DATABASE_URL")]));
  // An email endpoint never reads Twilio variables or opens SMS connections.
  if(kind==="email"){
   if(!enabled("HAG_GMAIL_SEND_ENABLED")||!enabled("HAG_CAMPAIGN_EMAIL_ENABLED"))return disabledCommunications();
   const config={runtime:"release-candidate",...(oneClickMode("release-candidate")?{oneClickMode:"release-candidate"}:{}),ca:read("HAG_DATABASE_CA_PEM"),vault:{key:read("HAG_GMAIL_VAULT_KEY"),version:read("HAG_GMAIL_VAULT_KEY_VERSION")},clientId:read("HAG_GMAIL_CLIENT_ID"),clientSecret:read("HAG_GMAIL_CLIENT_SECRET"),campaign:{database:database("CAMPAIGN",["email","broker"]),keys:{email:read("HAG_CAMPAIGN_EMAIL_WORKER_KEY")}},flags:{campaignEmail:true}};
   return createEmailOnlyCommunications({mode:"release-candidate",config,postgres,fetcher:globalThis.fetch.bind(globalThis)});
  }
  const config={
   runtime:"release-candidate",ca:read("HAG_DATABASE_CA_PEM"),
   vault:{key:read("HAG_GMAIL_VAULT_KEY"),version:read("HAG_GMAIL_VAULT_KEY_VERSION")},
   clientId:read("HAG_GMAIL_CLIENT_ID"),clientSecret:read("HAG_GMAIL_CLIENT_SECRET"),
   sms:{database:database("SMS",["intake","inbound","dispatch","receipts"]),accountSid:read("HAG_SMS_ACCOUNT_SID"),serviceSid:read("HAG_SMS_SERVICE_SID"),number:read("HAG_SMS_NUMBER"),authToken:read("HAG_SMS_WEBHOOK_AUTH_TOKEN"),apiKeySid:read("HAG_SMS_API_KEY_SID"),apiSecret:read("HAG_SMS_API_KEY_SECRET"),joinKey:read("HAG_SMS_JOIN_KEY"),workerKey:read("HAG_SMS_WORKER_KEY"),enrollment:enabled("HAG_SMS_ENROLLMENT_ENABLED"),dispatch:enabled("HAG_SMS_DISPATCH_ENABLED")},
   campaign:{database:database("CAMPAIGN",["email","sms","broker","receipts"]),keys:{email:read("HAG_CAMPAIGN_EMAIL_WORKER_KEY"),sms:read("HAG_CAMPAIGN_SMS_WORKER_KEY")}},
   flags:{inbound:enabled("HAG_SMS_INBOUND_ENABLED"),receipts:enabled("HAG_SMS_RECEIPTS_ENABLED"),campaignEmail:enabled("HAG_GMAIL_SEND_ENABLED")&&enabled("HAG_CAMPAIGN_EMAIL_ENABLED"),campaignSms:enabled("HAG_SMS_DISPATCH_ENABLED")&&enabled("HAG_CAMPAIGN_SMS_ENABLED")}
  };
  // Fixed URLs, bounded requests and provider-specific response validation
  // are enforced by the composed broker, ack and provider wire adapters.
  return createIntegratedCommunications({mode:"release-candidate",config,postgres,fetcher:globalThis.fetch.bind(globalThis)});
 }catch{return disabledCommunications();}
}
