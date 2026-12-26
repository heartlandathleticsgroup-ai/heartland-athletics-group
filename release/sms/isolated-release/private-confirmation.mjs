// Internal worker only. No caller-selected destination, template, or repeat.
// claimOnce must atomically spend a unique owner grant, reserve 100000 USD
// micros and return the verified contact under the existing STOP lock.
// A lost claim or response requires reconciliation, never automatic retry.
import {REGISTERED_CONFIRMATION as body} from "./twilio-profile-candidate.mjs";
import {createHash} from "node:crypto";
const digest=createHash("sha256").update(body).digest("hex");
export async function confirmOwner({claimOnce,preflight,provider,settle,
  clock=()=>performance.now(),wall=Date.now}){
  if(body.length!==210 || !/^[A-Za-z0-9 .,!:&']+$/.test(body) ||
     !body.endsWith("Reply STOP to opt out or HELP for help.")) return "held";
  let ticket, result={outcome:"held",receipt:null,errorCode:null};
  try {
    const grant=await claimOnce({digest,segments:2,ceilingMicros:100000});
    if(!grant || typeof grant.ticket!=="string" ||
       !/^[a-f0-9]{8}-[a-f0-9]{4}-4[a-f0-9]{3}-[89ab][a-f0-9]{3}-[a-f0-9]{12}$/.test(grant.ticket)) return "held";
    ticket=grant.ticket;
    const {destination,revision}=grant;
    const start=clock(),utc=wall();
    const p=await preflight(ticket);
    if(typeof destination!=="string"||!/^\+1[2-9]\d{2}[2-9]\d{6}$/.test(destination)||
       !Number.isSafeInteger(revision)||revision<1||p.revision!==revision||
       p.ticket!==ticket||p.destination!==destination||p.digest!==digest||
       !["ownerVerified","activeConsent","unsuppressed","usLocalWindow","publicClosed",
         "campaignsClosed","grantCurrent","reserved"].every(k=>p[k]===true)||
       !Number.isSafeInteger(p.totalMicros)||p.totalMicros<1||p.totalMicros>100000||
       !Number.isInteger(p.remainingMs)||p.remainingMs<5000||p.remainingMs>30000) throw Error();
    const limit=p.remainingMs;
    let last=start,stamp=utc,closed=false;
    function guard(){
      const now=clock(),date=wall();
      if(now<last||date<stamp||!(Math.max(now-start,date-utc)+4000<limit))closed=true;
      last=now;stamp=date;
      return !closed;
    }
    if(guard()){
      const r=await provider.send(Object.freeze({lane:"cycle",destination,body,validitySeconds:1,guard}));
      closed=true;
      if(r?.outcome==="accepted" && typeof r.receipt==="string" && /^SM[0-9a-f]{32}$/i.test(r.receipt))
        result={outcome:"accepted",receipt:r.receipt,errorCode:null};
      else if(r?.outcome==="provider-blocked" && ["21610","30630"].includes(r.errorCode))
        result={outcome:"provider-blocked",receipt:null,errorCode:r.errorCode};
      else result={outcome:"review",receipt:null,errorCode:null};
    }
  } catch {result={outcome:"review",receipt:null,errorCode:null};}
  // Even an expired grant must allow authenticated settlement. Acceptance
  // remains pending until an authenticated matching delivery receipt arrives.
  try {if(ticket && await settle(ticket,result)===true)return result.outcome;} catch {}
  return "review";
}
