// Dormant candidate. Separate restricted identity and dedicated challenge; no existing secret reuse.
import {createVolunteerIngress} from "./ingress.mjs";
import {EVENT} from "./contract.mjs";
export const VOLUNTEER_HOSTED_ENABLED=false;
const BASE="https://unrqbfngcgvqnytxbtgj.supabase.co";
export function createVolunteerRuntime({read,request,enabled=VOLUNTEER_HOSTED_ENABLED}={}){
 if(!enabled||!VOLUNTEER_HOSTED_ENABLED)return async()=>new Response(null,{status:503,headers:{"Cache-Control":"no-store"}});
 const needed=n=>{const v=read(n);if(typeof v!=="string"||!v)throw Error("Configuration unavailable");return v;};
 let token=null,expiry=0,pending=null;
 async function post(url,headers,body){const r=await request(url,{method:"POST",headers:{"Content-Type":"application/json",...headers},body:JSON.stringify(body),signal:AbortSignal.timeout(4000),redirect:"error",cache:"no-store"});if(r.status!==200||r.redirected)throw Error("Unavailable");return r.json();}
 async function login(pub){if(token&&Date.now()<expiry)return token;if(pending)return pending;pending=(async()=>{const v=await post(BASE+"/auth/v1/token?grant_type=password",{apikey:pub},{email:needed("HAG_GM_VOLUNTEER_MACHINE_EMAIL"),password:needed("HAG_GM_VOLUNTEER_MACHINE_PASSWORD")});if(typeof v.access_token!=="string"||!Number.isInteger(v.expires_in)||v.expires_in<60)throw Error("Unavailable");token=v.access_token;expiry=Date.now()+Math.min(600000,(v.expires_in-30)*1000);return token;})();try{return await pending;}finally{pending=null;}}
 return createVolunteerIngress({execute:async(action,event,data)=>{if(event!==EVENT||!["status","admit"].includes(action))throw Error("Unavailable");const pub=needed("HAG_PROJECT_PUBLISHABLE_KEY");try{return await post(BASE+"/rest/v1/rpc/hag_gm_volunteer_machine",{apikey:pub,Authorization:"Bearer "+await login(pub)},{p_action:action,p_event:event,p_data:data});}catch{token=null;expiry=0;throw Error("Unavailable");}},verifyChallenge:async token=>{const v=await post("https://challenges.cloudflare.com/turnstile/v0/siteverify",{},{secret:needed("HAG_GM_VOLUNTEER_TURNSTILE_SECRET"),response:token});return v.success===true&&["heartlandathleticsgroup.com","www.heartlandathleticsgroup.com"].includes(v.hostname)&&v.action==="hag_gm_volunteer";}});
}
