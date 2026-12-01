// Native campaign route accepts only a fixed, single-use queue wake proof.
import {campaignWorkerSignature} from "./campaign-signed-workers-fixture.mjs";
import {CAMPAIGN_PUBLIC_URL as URL,campaignRouteMatches} from "./campaign-route.mjs";
const uuid=s=>/^[a-f0-9]{8}-[a-f0-9]{4}-4[0-9a-f]{3}-[89ab][a-f0-9]{3}-[a-f0-9]{12}$/.test(s||"");
const response=status=>new Response(null,{status,headers:{"Cache-Control":"no-store","Referrer-Policy":"no-referrer"}});
export function nativeCampaignWake({execute,worker,key,clock=Date.now,hostedRoute=false}){
 if(typeof execute!=="function"||typeof worker!=="function")throw Error("Invalid native campaign dependencies");
 return async req=>{
  try{
   if(!campaignRouteMatches(req.url,hostedRoute)||req.method!=="POST"||req.headers.has("origin")||req.headers.has("content-encoding")||["x-hag-timestamp","x-hag-nonce","x-hag-signature"].some(h=>req.headers.has(h)))return response(403);
   const nonce=req.headers.get("x-hag-campaign-native-nonce"),proof=req.headers.get("x-hag-campaign-native-proof");
   if(!uuid(nonce)||!/^[a-f0-9]{64}$/.test(proof||""))return response(403);
   const reader=req.body?.getReader();if(!reader)return response(400);
   let timer,size=0;const chunks=[];
   try{
    const timeout=new Promise((_,reject)=>{timer=setTimeout(()=>reject(Error("timeout")),1000);});
    for(;;){const {done,value}=await Promise.race([reader.read(),timeout]);if(done)break;size+=value.byteLength;if(size>32)return response(400);chunks.push(value);}
    const all=new Uint8Array(size);let offset=0;for(const c of chunks){all.set(c,offset);offset+=c.byteLength;}
    if(!/^\s*\{\s*\}\s*$/.test(new TextDecoder("utf-8",{fatal:true}).decode(all)))return response(400);
   }finally{clearTimeout(timer);void reader.cancel().catch(()=>{});}
   const r=await execute("select hag_private.email_campaign_native_redeem($1::uuid,$2) as value",[nonce,proof]);
   if(r?.rows?.length!==1||r.rows[0].value!==true)return response(403);
   const epoch=Math.floor(clock()/1000);
   let status=503;
   try{
    const sig=campaignWorkerSignature({channel:"email",key,epoch,nonce});
    const result=await worker(new Request(URL,{method:"POST",headers:{"x-hag-timestamp":String(epoch),"x-hag-nonce":nonce,"x-hag-signature":sig}}));
    if(result.status===204)status=204;
   }catch{}
   const done=await execute("select hag_private.email_campaign_native_complete($1::uuid,$2::integer) as value",[nonce,status]);
   if(done?.rows?.length!==1||done.rows[0].value!==true)return response(503);
   return response(status);
  }catch{return response(503);}
 };
}
