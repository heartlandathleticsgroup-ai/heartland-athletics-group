import {normalizeInquiry,INQUIRY_RELEASE_ENABLED} from "./contract.mjs";
const ORIGIN="https://heartlandathleticsgroup.com";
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
export function createInquiryIngress({mode,verifyChallenge,persist}={}){
 if(mode!=="isolated"||typeof verifyChallenge!=="function"||typeof persist!=="function")return async()=>reply(503,{ok:false});
 return async req=>{
  if(req.method!=="POST"||req.url!==ORIGIN+"/api/inquiries"||req.headers.get("origin")!==ORIGIN)return reply(403,{ok:false});
  let parsed;try{const raw=await boundedBody(req);if(!raw||Object.keys(raw).sort().join(",")!=="challenge,inquiry"||typeof raw.challenge!=="string"||raw.challenge.length<1||raw.challenge.length>2048)throw Error();parsed={challenge:raw.challenge,inquiry:normalizeInquiry(raw.inquiry)};}catch{return reply(400,{ok:false});}
  try{
   if(await verifyChallenge(parsed.challenge,req)!==true)return reply(403,{ok:false});
   const saved=await persist(parsed.inquiry);
   return saved===true?reply(202,{ok:true,reference:parsed.inquiry.requestId}):reply(409,{ok:false});
  }catch{return reply(503,{ok:false});}
 };
}
export const hostedInquiryIngress=async()=>reply(503,{ok:false});
