// Single-use database-issued wake proof. No reusable secret in pg_net.
// A copied wake proof can only request the same fixed, already-authorized queue pump.
import {workerSignature,WORKER_URL} from "./signed-worker-candidate.mjs";
export function nativeWake({execute,worker,key,now=Date.now}){
 const uuid=/^[a-f0-9]{8}-[a-f0-9]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[a-f0-9]{12}$/;
 const reply=status=>new Response(JSON.stringify({ok:status===200||status===409}),{status,headers:{"Content-Type":"application/json","Cache-Control":"no-store","Referrer-Policy":"no-referrer"}});
 return async req=>{
  if(!req.headers.has("x-hag-native-nonce")&&!req.headers.has("x-hag-native-proof"))return worker(req);
  try{
   if(req.url!==WORKER_URL||req.method!=="POST"||req.headers.has("origin")||req.headers.has("content-encoding")||["x-hag-timestamp","x-hag-nonce","x-hag-signature"].some(h=>req.headers.has(h)))return reply(403);
   const nonce=req.headers.get("x-hag-native-nonce"),proof=req.headers.get("x-hag-native-proof");
   if(!uuid.test(nonce||"")||! /^[a-f0-9]{64}$/.test(proof||""))return reply(403);
   const reader=req.body?.getReader();if(!reader)return reply(400);
   let n=0,timer,parts=[];try{
    const timeout=new Promise((_,reject)=>{timer=setTimeout(()=>reject(Error("timeout")),1000);});
    for(;;){const {done,value}=await Promise.race([reader.read(),timeout]);if(done)break;n+=value.byteLength;if(n>32)return reply(400);parts.push(value);}
    const data=new Uint8Array(n);let offset=0;for(const part of parts){data.set(part,offset);offset+=part.byteLength;}
    if(!/^\s*\{\s*\}\s*$/.test(new TextDecoder("utf-8",{fatal:true}).decode(data)))return reply(400);
   }finally{clearTimeout(timer);void reader.cancel().catch(()=>{});}
   const r=await execute("select hag_private.gmail_native_redeem($1::uuid,$2) as value",[nonce,proof]);
   if(r?.rows?.length!==1||r.rows[0].value!==true)return reply(403);
   const timestamp=Math.floor(now()/1000),sig=workerSignature({key,timestamp,nonce});
   let status=503;
   try{
    const result=await worker(new Request(WORKER_URL,{method:"POST",headers:{"Content-Type":"application/json","x-hag-timestamp":String(timestamp),"x-hag-nonce":nonce,"x-hag-signature":sig},body:"{}"}));
    if(result.status===409)status=409;
    else if(result.status===200){const body=await result.json();if(body?.ok===true&&["empty","accepted-not-delivered"].includes(body.outcome))status=200;}
   }catch{}
   const completion=await execute("select hag_private.gmail_native_complete($1::uuid,$2::integer) as value",[nonce,status]);
   if(completion?.rows?.length!==1||completion.rows[0].value!==true)return reply(503);
   return reply(status);
  }catch{return reply(503);}
 };
}