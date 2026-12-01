import {randomBytes} from "node:crypto";
import {createCredentialVault} from "./backend.mjs";
import {nativeCampaignWake} from "./campaign-native-wake.mjs";
import {encodeBrandedCampaign} from "./branded-campaign-mime.mjs";
import {communicationsMode} from "./communications-mode.mjs";
// Locked release entrypoint; never reads env or opens a connection.
import {createCampaignWorkersFixture,createDisabledCampaignWorkers} from "./campaign-signed-workers-fixture.mjs";
import {createRestrictedCampaignExecutor} from "./campaign-restricted-driver-candidate.mjs";
import {createGmailCampaignBrokerFixture} from "./gmail-campaign-broker-candidate.mjs";
import {createProviderWireFixture} from "./provider-wire-candidate.mjs";
export const FUNCTIONAL_CAMPAIGN_RUNTIME_UNLOCKED=false;
export function createHostedCampaignRuntime(options){
 // Both independent compile-time locks must be approved before any configuration is read.
 if(!FUNCTIONAL_CAMPAIGN_RUNTIME_UNLOCKED||!communicationsMode("release-candidate"))return createDisabledCampaignWorkers();
 try{
  if(options?.kind!=="email"||typeof options.read!=="function"||typeof options.postgres!=="function"||typeof options.fetcher!=="function")return createDisabledCampaignWorkers();
  const read=options.read,required=name=>{const v=read(name);if(typeof v!=="string"||!v.length)throw Error("Missing private configuration");return v;};
  const vault=createCredentialVault({key:required("HAG_GMAIL_VAULT_KEY"),version:required("HAG_GMAIL_VAULT_KEY_VERSION")});
  // Internal process-only signature bridge; never stored or transmitted to pg_net.
  const key=randomBytes(32).toString("hex");
  const config={database:{email:required("HAG_CAMPAIGN_EMAIL_DATABASE_URL"),broker:required("HAG_CAMPAIGN_BROKER_DATABASE_URL")},ca:required("HAG_DATABASE_CA_PEM"),keys:{email:key},clientId:required("HAG_GMAIL_CLIENT_ID"),clientSecret:required("HAG_GMAIL_CLIENT_SECRET")};
  return createFunctionalCampaignFixture({mode:"release-candidate",config,postgres:options.postgres,fetchFixture:(url,init)=>options.fetcher(url,init),vaultFor:v=>v===vault.version?vault:null,emailOnly:true,brandedEmail:true,nativeOnly:true});
 }catch{return createDisabledCampaignWorkers();}
}
export function createFunctionalCampaignFixture({mode,config,postgres,fetchFixture,vaultFor,clock=Date.now,emailOnly=false,brandedEmail=false,nativeOnly=false}){
 if(!communicationsMode(mode)||typeof postgres!=="function"||typeof fetchFixture!=="function"||fetchFixture===globalThis.fetch||typeof vaultFor!=="function")throw Error("Runtime locked");
 const only=emailOnly===true;
 if(nativeOnly&&!only||mode==="release-candidate"&&(!FUNCTIONAL_CAMPAIGN_RUNTIME_UNLOCKED||!only||!nativeOnly||!brandedEmail))throw Error("Hosted campaign release locked");
 const kinds=only?["email","broker"]:["email","sms","receipts","broker"];
 if(new Set(kinds.map(k=>config.database[k])).size!==kinds.length)throw Error("Distinct runtime identities required");
 const db=Object.fromEntries(kinds.map(kind=>[kind,createRestrictedCampaignExecutor({mode,postgres,url:config.database[kind],ca:config.ca,kind})]));
 const call=async(kind,q,args)=>{const r=await db[kind].execute(q,args);if(r?.rows?.length!==1||!Object.hasOwn(r.rows[0],"value"))throw Error("Unexpected result");return r.rows[0].value;};
 const broker=createGmailCampaignBrokerFixture({mode,credentialSource:r=>call("broker","select hag_private.campaign_runtime_broker_read($1::uuid,$2::bigint) as value",[r.ticket,r.generation]),vaultFor,fetchFixture,clientId:config.clientId,clientSecret:config.clientSecret});
 const providers=createProviderWireFixture({mode,fetchFixture,tokenBroker:broker,emailOnly:only,...(brandedEmail?{encodeEmail:encodeBrandedCampaign}:{}),twilio:only?undefined:config.twilio,
  finalEmailCheck:m=>call("email","select hag_private.campaign_runtime_email_authorize($1::uuid,$2::bigint,$3,$4,$5) as value",[m.ticket,m.generation,m.destination,m.subject,m.body]),
  finalSmsCheck:only?undefined:m=>call("sms","select hag_private.campaign_runtime_sms_authorize($1::uuid,$2,$3) as value",[m.ticket,m.destination,m.body])});
 const workers=createCampaignWorkersFixture({mode,keys:config.keys,queries:only?{email:db.email.execute}:{email:db.email.execute,sms:db.sms.execute,receipts:db.receipts.execute},providerFixtures:providers,twilio:only?undefined:config.twilio,emailOnly:only,clock,...(brandedEmail?{encodeEmail:encodeBrandedCampaign}:{})});
 const email=nativeOnly?nativeCampaignWake({execute:db.email.execute,worker:workers.email,key:config.keys.email,clock,hostedRoute:mode==="release-candidate"}):workers.email;
 return Object.freeze({...workers,email,close:async()=>Promise.allSettled(kinds.map(k=>db[k].close()))});
}
