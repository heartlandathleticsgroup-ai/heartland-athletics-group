import {confirmOwner} from "./private-confirmation.mjs";
import {createOperationalProvider} from "./operational-provider-candidate.mjs";
const url="https://unrqbfngcgvqnytxbtgj.supabase.co/rest/v1/rpc/hag_private_sms_check";
const origins=["https://heartlandathleticsgroup.com","https://www.heartlandathleticsgroup.com"];
export function handler(read,request,mode="hosted-review"){
 return async req=>{
  const origin=req.headers.get("origin");
  if(!origins.includes(origin))return new Response(null,{status:403});
  const headers={"Access-Control-Allow-Origin":origin,"Access-Control-Allow-Methods":"POST",
   "Access-Control-Allow-Headers":"authorization, apikey, content-type, x-client-info",
   "Cache-Control":"no-store","Vary":"Origin"};
  const reply=(status,state)=>Response.json({state},{status,headers});
  if(req.method==="OPTIONS")return new Response(null,{status:204,headers});
  const bearer=req.headers.get("authorization");
  if(req.method!=="POST"||!/^Bearer [\w-]+\.[\w-]+\.[\w-]+$/.test(bearer||"")||
     bearer.length>8200||req.headers.get("content-type")?.split(";")[0]!=="application/json"||
     Number(req.headers.get("content-length"))>128)return reply(403,"denied");
  try {
   const raw=await req.text();
   if(!['{"action":"send"}','{"action":"status"}'].includes(raw))return reply(400,"invalid");
   const api=read("HAG_PROJECT_PUBLISHABLE_KEY")??"sb_publishable_JeTzqF2gS0-pEHLs3VLOmg_GmK22bon";
   async function rpc(p_op,p_ticket=null,p_outcome=null,p_sid=null){
    const res=await request(url,{method:"POST",redirect:"error",cache:"no-store",signal:AbortSignal.timeout(4000),
     headers:{Authorization:bearer,apikey:api,"Content-Type":"application/json"},
     body:JSON.stringify({p_op,p_ticket,p_outcome,p_sid})});
    if(res.status!==200)throw Error();
    return await res.json();
   }
   const provider=createOperationalProvider({mode,native:true,read,transport:request});
   const prior=await rpc("lookup");
   if(prior||JSON.parse(raw).action==="status"){
    if(!prior)return reply(200,"ready");
    if(!["accepted","delivered"].includes(prior.state))return reply(200,"review");
    const info=await provider.lookup(prior.sid,prior.destination);
    return reply(200,info?.status==="delivered"&&!info.errorCode?"delivered":
     ["accepted","queued","sending","sent"].includes(info?.status)?"pending":"review");
   }
   const state=await confirmOwner({provider,claimOnce:()=>rpc("claim"),preflight:k=>rpc("preflight",k),
    settle:(k,r)=>rpc("finish",k,r.outcome,r.receipt)});
   return reply(200,state);
  }catch{return reply(403,"unavailable");}
 };
}
