// Owner-authorized optional AI. Server-side gates and expiration remain authoritative. Never add a secret or raw visitor text here.
import {selectTopics,validPublicPlan,approvedSections,OPENINGS} from "./assistant-public-topics.mjs?v=8";
import {enrichAnswer} from "./assistant-cms.mjs";
export const PUBLIC_CONFIG=Object.freeze({enabled:true,sitekey:"0x4AAAAAAGcGUiIZV3l7QDq-",endpoint:"https://hag-assistant-public.heartlandathleticsgroup.workers.dev/public/compose"});
const ENDPOINT=PUBLIC_CONFIG.endpoint;
const SCRIPT="https://challenges.cloudflare.com/turnstile/v0/api.js?render=explicit";
export function createTurnstileClient(doc,{timeoutMs=45000}={}){
 let loading=null;
 function load(){
  const win=doc.defaultView;
  if(win.turnstile?.render)return Promise.resolve(win.turnstile);
  if(!loading)loading=new Promise((resolve,reject)=>{
   const script=doc.createElement("script");script.src=SCRIPT;script.async=true;
   const timer=win.setTimeout(()=>{script.remove();reject(Error("challenge script timeout"))},12000);
   script.addEventListener("load",()=>{win.clearTimeout(timer);win.turnstile?.render?resolve(win.turnstile):reject(Error("challenge script not initialized"))},{once:true});
   script.addEventListener("error",()=>{win.clearTimeout(timer);script.remove();reject(Error("challenge script blocked"))},{once:true});
   doc.head.append(script);
  }).catch(e=>{loading=null;throw e});
  return loading;
 }
 return async({sitekey,container,signal})=>{
  const ts=await load();if(signal?.aborted)throw Error("cancelled");
  return new Promise((resolve,reject)=>{
   let widget=null,finished=false;
   const win=doc.defaultView;
   const finish=(err,token)=>{
    if(finished)return;finished=true;win.clearTimeout(timer);signal?.removeEventListener("abort",cancel);
    if(widget!==null)try{ts.remove(widget)}catch{}
    err?reject(err):resolve(token);
   };
   const cancel=()=>finish(Error("cancelled"));
   const timer=win.setTimeout(()=>finish(Error("challenge timeout")),timeoutMs);
   signal?.addEventListener("abort",cancel,{once:true});
   try{
    widget=ts.render(container,{sitekey,action:"hag_assistant",execution:"render",appearance:"always",size:"flexible",retry:"never","refresh-expired":"never","refresh-timeout":"never",callback:token=>finish(null,token),"error-callback":code=>finish(Error("challenge failed"+(/^[0-9]{3,8}$/.test(String(code))?" ("+code+")":""))),"expired-callback":()=>finish(Error("challenge expired")),"timeout-callback":()=>finish(Error("challenge timeout")),"unsupported-callback":()=>finish(Error("challenge unsupported"))});
    if(finished&&widget!==null)try{ts.remove(widget)}catch{}
   }catch(e){finish(e)}
  });
 };
}
export function createPublicClient({config=PUBLIC_CONFIG,challenge,request=(url,options)=>globalThis.fetch(url,options)}={}){
 const ready=config.enabled===true&&config.endpoint===ENDPOINT&&typeof config.sitekey==="string"&&/^[A-Za-z0-9_-]{10,100}$/.test(config.sitekey)&&typeof challenge==="function";
 async function plan({question,previousTopic,consent,container,signal},information=false){
  if(!ready||(!information&&consent!==true)||signal?.aborted)return null;
  const topics=selectTopics(question,previousTopic);if(!topics)return null;
  try{
   const token=await challenge({sitekey:config.sitekey,container,signal});
   if(signal?.aborted||typeof token!=="string"||!token||token.length>2048)return null;
   const response=await request(ENDPOINT,{method:"POST",headers:{"content-type":"application/json"},credentials:"omit",cache:"no-store",redirect:"error",referrerPolicy:"no-referrer",signal:signal?AbortSignal.any([signal,AbortSignal.timeout(10000)]):AbortSignal.timeout(10000),body:JSON.stringify({...topics,...(information?{request:"website-information-v1"}:{consent:true}),challenge:token})});
   if(!response.ok||signal?.aborted)return null;
   const value=await response.json();
   return value?.ok===true&&validPublicPlan(value.plan,topics)?{topics,plan:value.plan}:null;
  }catch{return null}
 }
 return {ready,plan:args=>plan(args),planInformation:args=>plan(args,true)};
}
// The browser constructs every answer/link from the approved catalog, never remote text.
export function renderPublicPlan(value,question,facts){
 const sections=approvedSections(value?.topics,value?.plan);if(!sections)return null;
 const answers=sections.map(x=>enrichAnswer(x,question,facts));
 return {...answers[0],answer:[OPENINGS[value.plan.opening],...answers.map(x=>x.answer)].filter(Boolean).join("\n\n"),links:[...new Map(answers.flatMap(x=>x.links).map(x=>[x[1],x])).values()],mode:"model-composed"};
}
