import {EVENT,isOpen,normalize} from "./contract.mjs";
const origins=new Set(["https://heartlandathleticsgroup.com","https://www.heartlandathleticsgroup.com"]);
const paths=["/functions/v1/hag-gm-volunteers","/hag-gm-volunteers"];
export function createVolunteerIngress({execute,verifyChallenge,clock=Date.now}={}){
 return async req=>{
  const origin=req.headers.get("origin"),url=new URL(req.url);
  const respond=(status,body)=>new Response(body===null?null:JSON.stringify(body),{status,headers:{"Content-Type":"application/json","Cache-Control":"no-store","X-Content-Type-Options":"nosniff",...(origins.has(origin)?{"Access-Control-Allow-Origin":origin,"Vary":"Origin","Access-Control-Allow-Methods":"GET, POST, OPTIONS","Access-Control-Allow-Headers":"content-type"}:{})}});
  if(!origins.has(origin)||!paths.includes(url.pathname)||url.search||url.hash||req.headers.has("authorization"))return respond(403,{ok:false});
  if(req.method==="OPTIONS")return respond(204,null);
  if(!["GET","POST"].includes(req.method)||typeof execute!=="function")return respond(503,{ok:false});
  try{
   const status=await execute("status",EVENT,{});
   if(!isOpen(status,clock()))return respond(req.method==="GET"?200:410,{ok:true,open:false});
   if(req.method==="GET")return respond(200,{ok:true,open:true,closesAt:status.closesAt,agreementVersion:status.agreementVersion});
   if(!req.body||req.headers.has("content-encoding")||!/^application\/json(?:;\s*charset=utf-8)?$/i.test(req.headers.get("content-type")||""))return respond(400,{ok:false});
   const reader=req.body.getReader(),chunks=[];let len=0,timer;let body;
   try{const stop=new Promise((_,reject)=>{timer=setTimeout(()=>reject(Error()),2000)});for(;;){const {done,value}=await Promise.race([reader.read(),stop]);if(done)break;len+=value.byteLength;if(len>8192)throw Error();chunks.push(value);}const bytes=new Uint8Array(len);let at=0;for(const part of chunks){bytes.set(part,at);at+=part.length;}body=JSON.parse(new TextDecoder("utf-8",{fatal:true}).decode(bytes));if(!body||Object.keys(body).sort().join(",")!=="challenge,registration"||typeof body.challenge!=="string"||body.challenge.length<1||body.challenge.length>2048)throw Error();body.registration=normalize(body.registration);}catch{return respond(400,{ok:false});}finally{clearTimeout(timer);void reader.cancel().catch(()=>{});}
   if(typeof verifyChallenge!=="function"||await verifyChallenge(body.challenge)!==true)return respond(403,{ok:false});
   const result=await execute("admit",EVENT,body.registration);
   if(result?.open===false)return respond(410,{ok:true,open:false});
   if(result?.ok===true&&result.accepted===true)return respond(202,{ok:true,accepted:true});
   return respond(503,{ok:false});
  }catch{return respond(503,{ok:false});}
 };
}
