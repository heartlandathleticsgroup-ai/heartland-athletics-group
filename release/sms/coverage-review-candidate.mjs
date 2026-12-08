// No provider or monitoring network, secrets, automatic lease renewal or sends.
// Pure review of independently collected evidence. A matching snapshot is NOT
// provider proof; its provenance must be established outside this module.
import {createHash} from "node:crypto";
import {TWILIO_PROFILE} from "./twilio-profile-candidate.mjs";
export const SMS_COVERAGE_SOURCE_VERIFIED=false;
const sid=(v,p)=>typeof v==="string"&&new RegExp("^"+p+"[a-fA-F0-9]{32}$").test(v);
const event=v=>sid(v,"NO")||sid(v,"EZ");
const digest=v=>typeof v==="string"&&/^[a-f0-9]{64}$/.test(v);
const integer=(v,min,max)=>Number.isSafeInteger(v)&&v>=min&&v<=max;
const keys=(v,k)=>v&&typeof v==="object"&&!Array.isArray(v)&&Object.keys(v).sort().join(",")===k;
const denied=reason=>Object.freeze({eligible:false,action:"hold",reason});
export function reviewCoverageFixture({mode,now,profile,evidence,ledger}={}){
 if(mode!=="isolated-acceptance")return denied("source-locked");
 if(!integer(now,1,Number.MAX_SAFE_INTEGER)||!keys(profile,"accountSid,number,serviceSid,sinkSid,subscriptionSid")||
 !sid(profile.accountSid,"AC")||profile.number!==TWILIO_PROFILE.number||profile.serviceSid!==TWILIO_PROFILE.serviceSid||
 !sid(profile.sinkSid,"DG")||!sid(profile.subscriptionSid,"DF"))return denied("identity");
 // Evidence contract for a future independent authenticated collector.
 // No actual collector or claim of complete provider coverage exists today.
 if(!keys(evidence,"accountSid,complete,errors,from,lagMs,number,observedAt,proofDigest,serviceSid,sinkSid,stopIds,subscriptionSid,through")||
 Object.keys(profile).some(k=>evidence[k]!==profile[k])||!digest(evidence.proofDigest)||
 evidence.complete!==true||evidence.errors!==0||!integer(evidence.lagMs,0,5000)||
 !integer(evidence.observedAt,now-30000,now)||!integer(evidence.through,now-30000,evidence.observedAt)||
 !integer(evidence.from,1,evidence.through)||evidence.through-evidence.from>86400000)return denied("coverage-unproven");
 if(!keys(ledger,"from,previousThrough,stopIds,through")||ledger.from!==evidence.from||ledger.through!==evidence.through||
 ledger.previousThrough!==evidence.from)return denied("gap");
 const ids=a=>Array.isArray(a)&&a.length<=10000&&a.every(event)&&new Set(a.map(x=>x.toLowerCase())).size===a.length;
 if(!ids(evidence.stopIds)||!ids(ledger.stopIds))return denied("invalid-evidence");
 const expected=evidence.stopIds.map(x=>x.toLowerCase()).sort(),actual=ledger.stopIds.map(x=>x.toLowerCase()).sort();
 if(expected.length!==actual.length||expected.some((x,i)=>x!==actual[i]))return denied("unreconciled-stop");
 // Deliberately no "healthy" boolean for a worker. Owner review must still
 // authenticate source completeness, scope, continuity, and actual ledger.
 return Object.freeze({eligible:true,action:"review-only",observedAt:evidence.observedAt,through:evidence.through,
 evidenceDigest:createHash("sha256").update(JSON.stringify([profile,evidence.from,evidence.through,evidence.proofDigest,expected])).digest("hex")});
}

// Documented read-only topology endpoints. Caller injects synthetic responses;
// never follows a returned URL or calls the provider. An active sink is not
// evidence of complete delivery. No approval or renewal output.
export function topologyReviewRequests({mode,accountSid,sinkSid,subscriptionSid}={}){
 if(mode!=="isolated-acceptance"||!sid(accountSid,"AC")||!sid(sinkSid,"DG")||!sid(subscriptionSid,"DF"))throw Error("Topology review locked");
 const base="https://events.twilio.com/v1/";
 return Object.freeze([base+"Sinks/"+sinkSid,base+"Subscriptions/"+subscriptionSid,base+"Subscriptions/"+subscriptionSid+"/SubscribedEvents"].map(url=>Object.freeze({url,method:"GET",redirect:"error"})));
}
export function reviewTopologyFixture({mode,accountSid,sinkSid,subscriptionSid,sink,subscription,events}={}){
 try{
  topologyReviewRequests({mode,accountSid,sinkSid,subscriptionSid});
  const config=sink?.sink_configuration;
  if(sink?.sid!==sinkSid||sink?.sink_type!=="webhook"||sink?.status!=="active"||
   config?.destination!=="https://fixture.invalid/hag-twilio-suppression"||config?.method!=="POST"||
   subscription?.sid!==subscriptionSid||subscription?.account_sid!==accountSid||subscription?.sink_sid!==sinkSid||
   !Array.isArray(events?.types)||events.types.length!==1||events?.meta?.page!==0||events.meta.next_page_url!==null||
   events.types[0]?.account_sid!==accountSid||events.types[0]?.subscription_sid!==subscriptionSid||
   events.types[0]?.type!=="com.twilio.messaging.inbound-message.received"||events.types[0]?.schema_version!==8)return denied("topology-mismatch");
  return Object.freeze({eligible:true,action:"review-only",coverageProven:false});
 }catch{return denied("topology-mismatch");}
}
