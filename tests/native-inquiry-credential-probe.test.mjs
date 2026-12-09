import assert from "node:assert/strict";
import {createCredentialProbe} from "../release/inquiries/credential-probe-candidate.mjs";
const endpoint="https://unrqbfngcgvqnytxbtgj.supabase.co/functions/v1/hag-inquiry-credential-check";
const fixture={HAG_PROJECT_PUBLISHABLE_KEY:"sb_publishable_fixture",HAG_INQUIRY_TURNSTILE_SECRET:"fixture-turnstile"};
for(const l of ["ingress","worker","broker"]){fixture["HAG_INQUIRY_"+l.toUpperCase()+"_MACHINE_EMAIL"]="inquiry-"+l+"@heartlandathleticsgroup.com";fixture["HAG_INQUIRY_"+l.toUpperCase()+"_MACHINE_PASSWORD"]="fixture-not-a-real-password-123456789";}
let allow=false,signins=0,logouts=0,failedLane="",ownerCalls=0;
const mock=async(url,init)=>{
 assert.equal(init.redirect,"error");
 if(url.endsWith("/rpc/hag_native_inquiry_credential_check")){
  const lane=JSON.parse(init.body).p_lane;
  if(lane==="owner"){ownerCalls++;const a=allow;allow=false;return Response.json(a);}
  return Response.json(lane!==failedLane&&init.headers.Authorization==="Bearer fixture."+lane+".token");
 }
 if(url.endsWith("grant_type=password")){signins++;const email=JSON.parse(init.body).email,lane=email.split("@")[0].replace("inquiry-","");return Response.json({access_token:"fixture."+lane+".token",user:{email}});}
 if(url.endsWith("logout?scope=local")){logouts++;return new Response(null,{status:204});}
 throw Error("Unexpected network destination");
};
const read=n=>fixture[n];
const req=(origin="https://heartlandathleticsgroup.com")=>new Request(endpoint,{method:"POST",headers:{origin,authorization:"Bearer fixture.owner.token","content-type":"application/json"},body:"{}"});
assert.equal((await createCredentialProbe({mode:"hosted-review",read:()=>{throw Error("locked read")},request:mock})(req())).status,503);
const h=createCredentialProbe({mode:"isolated",read,request:mock});
assert.equal((await h(req("https://untrusted.invalid"))).status,403);assert.equal(ownerCalls,0);
assert.equal((await h(req())).status,403);assert.equal(signins,0);
allow=true;const ok=await h(req());assert.equal(ok.status,200);assert.deepEqual(await ok.json(),{ingress:true,worker:true,broker:true,turnstileConfigured:true});assert.equal(signins,3);assert.equal(logouts,3);
assert.equal((await h(req())).status,403);assert.equal(signins,3);
allow=true;failedLane="broker";const fail=await h(req());assert.equal(fail.status,503);assert.deepEqual(await fail.json(),{ingress:true,worker:true,broker:false,turnstileConfigured:true});assert.equal(logouts,6);
console.log("PASS: owner admission, fixed auth destinations, lane proof, local sign-out and sanitized results");

for(const url of [endpoint,"http://edge-runtime/hag-inquiry-credential-check"]){
 const pre=await h(new Request(url,{method:"OPTIONS",headers:{origin:"https://heartlandathleticsgroup.com","access-control-request-method":"POST","access-control-request-headers":"authorization,content-type"}}));
 assert.equal(pre.status,204);assert.equal(pre.headers.get("access-control-allow-origin"),"https://heartlandathleticsgroup.com");
}
const denied=await h(new Request("http://edge-runtime/other",{method:"OPTIONS",headers:{origin:"https://heartlandathleticsgroup.com","access-control-request-method":"POST"}}));assert.equal(denied.status,403);
const badOrigin=await h(new Request(endpoint,{method:"OPTIONS",headers:{origin:"https://untrusted.invalid","access-control-request-method":"POST"}}));assert.equal(badOrigin.status,403);assert.equal(badOrigin.headers.get("access-control-allow-origin"),null);
allow=true;failedLane="";
const internal=await h(new Request("http://edge-runtime/hag-inquiry-credential-check",{method:"POST",headers:{origin:"https://heartlandathleticsgroup.com",authorization:"Bearer fixture.owner.token","content-type":"application/json"},body:"{}"}));
assert.equal(internal.status,200);
