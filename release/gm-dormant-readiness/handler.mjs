// Acceptance-only, no registration, document writes or release changes.
// Never return credentials, provider bodies, tokens, identifiers or exception messages.
const ORIGINS=new Set(["https://www.heartlandathleticsgroup.com","https://heartlandathleticsgroup.com"]);
const EVENT="20270000-0000-4000-8000-000000000001";
const EMAIL="machine-gm-volunteers@heartlandathleticsgroup.com";
const BASE="https://unrqbfngcgvqnytxbtgj.supabase.co";
export function createDormantReadiness({read,request}){
 return async req=>{
 const origin=req.headers.get("origin");
 const h={"Content-Type":"application/json","Cache-Control":"no-store","Vary":"Origin","Access-Control-Allow-Headers":"authorization,apikey,content-type,x-client-info","Access-Control-Allow-Methods":"POST,OPTIONS"};
 if(ORIGINS.has(origin))h["Access-Control-Allow-Origin"]=origin;
 const reply=(status,value)=>new Response(JSON.stringify(value),{status,headers:h});
 if(!ORIGINS.has(origin))return reply(403,{ok:false});
 if(req.method==="OPTIONS")return new Response(null,{status:204,headers:h});
 if(req.method!=="POST")return reply(405,{ok:false});
 const bearer=req.headers.get("authorization")??"";
 if(!/^Bearer [A-Za-z0-9_.-]{20,8192}$/.test(bearer))return reply(403,{ok:false});
 try{
  const body=await req.text();if(body.length>64||JSON.stringify(JSON.parse(body))!=="{}")return reply(400,{ok:false});
  // Built-in public key is used only for the proof RPC. Never use service_role.
  const pub=read("SUPABASE_ANON_KEY");if(typeof pub!=="string"||!pub)return reply(503,{ok:false});
  const post=(path,key,authorization,value)=>request(BASE+path,{method:"POST",headers:{apikey:key,Authorization:authorization,"Content-Type":"application/json"},body:JSON.stringify(value),redirect:"error",signal:AbortSignal.timeout(12000)});
  const snapshot=async name=>{
   const r=await post("/rest/v1/rpc/"+name,pub,bearer,{p_action:"snapshot",p_event:EVENT,p_data:{}});
   if(!r.ok)throw Error("Access denied");const v=await r.json();if(v?.ok!==true)throw Error("Access denied");return v;
  };
  // The document snapshot pins the sole Master Administrator and requires existing fresh proof.
  const doc=await snapshot("hag_admin_gm_documents");
  const vol=await snapshot("hag_admin_gm_volunteers");
  if(doc.generalEnabled!==false||doc.taxEnabled!==false||vol.campaign?.enabled!==false||vol.open!==false)return reply(409,{ok:false});
  // Access dedicated secrets only after both real owner checks and closed-state checks pass.
  const key=read("HAG_PROJECT_PUBLISHABLE_KEY"),challenge=read("HAG_GM_VOLUNTEER_TURNSTILE_SECRET"),
   email=read("HAG_GM_VOLUNTEER_MACHINE_EMAIL"),password=read("HAG_GM_VOLUNTEER_MACHINE_PASSWORD");
  const result={ok:true,ownerVerified:true,documentClosed:true,campaignClosed:true,publishableKeyPresent:typeof key==="string"&&key.length>0,turnstileSecretPresent:typeof challenge==="string"&&challenge.length>0,machineEmailMatches:email===EMAIL,machinePasswordPresent:typeof password==="string"&&password.length>0,machineLoginVerified:false,disabledMachineDenied:false,sessionCleanupConfirmed:false,turnstileChallengeVerified:false};
  // Only the exact dedicated account can be used. Never authenticate any other account.
  if(result.publishableKeyPresent&&result.machineEmailMatches&&result.machinePasswordPresent){
   let token;
   try{
    const login=await post("/auth/v1/token?grant_type=password",key,"Bearer "+key,{email,password});
    if(login.ok){
     const v=await login.json();if(typeof v.access_token==="string"&&v.access_token.length<=8192){
      token=v.access_token;
      if(v.user?.email===EMAIL){
       result.machineLoginVerified=true;
       const denial=await post("/rest/v1/rpc/hag_gm_volunteer_machine",key,"Bearer "+token,{p_action:"status",p_event:EVENT,p_data:{}});
       // Require a genuine permission denial; an outage is not a successful test.
       if(denial.status===403){const e=await denial.json();result.disabledMachineDenied=e?.code==="42501";}
      }
     }
    }
   }catch{}finally{
    if(token){try{const r=await post("/auth/v1/logout?scope=local",key,"Bearer "+token,{});result.sessionCleanupConfirmed=r.ok;}catch{}}
   }
  }
  return reply(200,result);
 }catch{return reply(403,{ok:false});}
 };
}
