import {encodeBrandedCampaign} from "./branded-campaign-mime.mjs";
import {communicationsMode} from "./communications-mode.mjs";
// Locked release entrypoint; never reads env or opens a connection.
import {createCampaignWorkersFixture,createDisabledCampaignWorkers} from "./campaign-signed-workers-fixture.mjs";
import {createRestrictedCampaignExecutor} from "./campaign-restricted-driver-candidate.mjs";
import {createGmailCampaignBrokerFixture} from "./gmail-campaign-broker-candidate.mjs";
import {createProviderWireFixture} from "./provider-wire-candidate.mjs";
export const FUNCTIONAL_CAMPAIGN_RUNTIME_UNLOCKED=false;
export function createHostedCampaignRuntime(){return createDisabledCampaignWorkers();}
export function createFunctionalCampaignFixture({mode,config,postgres,fetchFixture,vaultFor,clock=Date.now,emailOnly=false,brandedEmail=false}){
 if(!communicationsMode(mode)||typeof postgres!=="function"||typeof fetchFixture!=="function"||fetchFixture===globalThis.fetch||typeof vaultFor!=="function")throw Error("Runtime locked");
 const only=emailOnly===true;
 const kinds=only?["email","broker"]:["email","sms","receipts","broker"];
 if(new Set(kinds.map(k=>config.database[k])).size!==kinds.length)throw Error("Distinct runtime identities required");
 const db=Object.fromEntries(kinds.map(kind=>[kind,createRestrictedCampaignExecutor({mode,postgres,url:config.database[kind],ca:config.ca,kind})]));
 const call=async(kind,q,args)=>{const r=await db[kind].execute(q,args);if(r?.rows?.length!==1||!Object.hasOwn(r.rows[0],"value"))throw Error("Unexpected result");return r.rows[0].value;};
 const broker=createGmailCampaignBrokerFixture({mode,credentialSource:r=>call("broker","select hag_private.campaign_runtime_broker_read($1::uuid,$2::bigint) as value",[r.ticket,r.generation]),vaultFor,fetchFixture,clientId:config.clientId,clientSecret:config.clientSecret});
 const providers=createProviderWireFixture({mode,fetchFixture,tokenBroker:broker,emailOnly:only,...(brandedEmail?{encodeEmail:encodeBrandedCampaign}:{}),twilio:only?undefined:config.twilio,
  finalEmailCheck:m=>call("email","select hag_private.campaign_runtime_email_authorize($1::uuid,$2::bigint,$3,$4,$5) as value",[m.ticket,m.generation,m.destination,m.subject,m.body]),
  finalSmsCheck:only?undefined:m=>call("sms","select hag_private.campaign_runtime_sms_authorize($1::uuid,$2,$3) as value",[m.ticket,m.destination,m.body])});
 const workers=createCampaignWorkersFixture({mode,keys:config.keys,queries:only?{email:db.email.execute}:{email:db.email.execute,sms:db.sms.execute,receipts:db.receipts.execute},providerFixtures:providers,twilio:only?undefined:config.twilio,emailOnly:only,clock,...(brandedEmail?{encodeEmail:encodeBrandedCampaign}:{})});
 return Object.freeze({...workers,close:async()=>Promise.allSettled(kinds.map(k=>db[k].close()))});
}
