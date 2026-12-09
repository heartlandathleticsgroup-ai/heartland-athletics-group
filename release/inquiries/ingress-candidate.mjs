import {normalizeInquiry,INQUIRY_RELEASE_ENABLED} from "./contract.mjs";
const ORIGIN="https://heartlandathleticsgroup.com";
export const INQUIRY_EDGE_URL="https://unrqbfngcgvqnytxbtgj.supabase.co/functions/v1/hag-inquiries";
const ORIGINS=new Set([ORIGIN,"https://www.heartlandathleticsgroup.com"]);
const reply=(status,body)=>new Response(JSON.stringify(body),{status,headers:{"Content-Type":"application/json; charset=utf-8","Cache-Control":"no-store","X-Content-Type-Options":"nosniff"}});
async function boundedBody(req){
 if(!req.body||req.headers.has("content-encoding")||!/^application\/json(?:;\s*charset=utf-8)?$/i.test(req.headers.get("content-type")||""))throw Error("Invalid body");
 const len=req.headers.get("content-length");if(len!==null&&(!/^\d+$/.test(len)||Number(len)>24000))throw Error("Too large");
 const reader=req.body.getReader(),parts=[];let size=0,timer;
 try{
 const timeout=new Promise((_,reject)=>{timer=setTimeout(()=>reject(Error("Deadline")),2000)});
 for(;;){const {done,value}=await Promise.race([reader.read(),timeout]);if(done)break;size+=value.byteLength;if(size>24000)throw Error("Too large");parts.push(value);}
 const data=new Uint8Array(size);let offset=0;for(const p of parts){data.set(p,offset);offset+=p.byteLength;}
 return JSON.parse(new TextDecoder("utf-8",{fatal:true}).decode(data));
 }finally{clearTimeout(timer);void reader.cancel().catch(()=>{});}
}
// Trusted transport and challenge verification are injected by an independently
// reviewed same-origin server adapter. Browser-supplied booleans never suffice.
export function createInquiryIngress({mode,verifyChallenge,persist,endpoint="same-origin"}={}){
 if(mode!=="isolated"||typeof verifyChallenge!=="function"||typeof persist!=="function")return async()=>reply(503,{ok:false});
 return async req=>{
  const origin=req.headers.get("origin");
  // The managed gateway may strip /functions/v1. Trust only the exact routed paths, never forwarded URL headers.
  const url=new URL(req.url);
  const valid=endpoint==="edge"?ORIGINS.has(origin)&&["/functions/v1/hag-inquiries","/hag-inquiries"].includes(url.pathname)&&!url.search&&!url.hash:endpoint==="same-origin"&&origin===ORIGIN&&req.url===ORIGIN+"/api/inquiries";
  if(!valid)return reply(403,{ok:false});
  const cors=endpoint==="edge"?{"Access-Control-Allow-Origin":origin,"Vary":"Origin"}:{};
  const respond=(status,body)=>{const r=reply(status,body);for(const [k,v] of Object.entries(cors))r.headers.set(k,v);return r;};
  if(endpoint==="edge"&&req.method==="OPTIONS"&&req.headers.get("access-control-request-method")==="POST"&&(req.headers.get("access-control-request-headers")||"").toLowerCase()==="content-type")return new Response(null,{status:204,headers:{...cors,"Access-Control-Allow-Methods":"POST","Access-Control-Allow-Headers":"content-type","Cache-Control":"no-store"}});
  if(req.method!=="POST"||req.headers.has("authorization"))return respond(403,{ok:false});
  let parsed;try{const raw=await boundedBody(req);if(!raw||Object.keys(raw).sort().join(",")!=="challenge,inquiry"||typeof raw.challenge!=="string"||raw.challenge.length<1||raw.challenge.length>2048)throw Error();parsed={challenge:raw.challenge,inquiry:normalizeInquiry(raw.inquiry)};}catch{return respond(400,{ok:false});}
  try{
   if(await verifyChallenge(parsed.challenge,req)!==true)return respond(403,{ok:false});
   const saved=await persist(parsed.inquiry);
   return saved===true?respond(202,{ok:true,reference:parsed.inquiry.requestId}):respond(409,{ok:false});
  }catch{return respond(503,{ok:false});}
 };
}
export const hostedInquiryIngress=async()=>reply(503,{ok:false});
