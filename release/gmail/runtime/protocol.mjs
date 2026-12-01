// E.9 release candidate, not deployed. Real network gated by private configuration.
// UNPUBLISHED provider adapter. No default transport or live-mode constructor.
import {Buffer} from "node:buffer";
import {GMAIL_SCOPE,GMAIL_FROM,GMAIL_REPLY_TO,scopeIsSendOnly,safeToken,validEmail,jwt} from "./policy.mjs";
const API="https://unrqbfngcgvqnytxbtgj.supabase.co";
export const CONTROL_BASE=API+"/functions/v1/hag-gmail-control";
export const CALLBACK_URI=CONTROL_BASE+"/oauth/gmail/callback";
const TOKEN="https://oauth2.googleapis.com/token",REVOKE="https://oauth2.googleapis.com/revoke",SEND="https://gmail.googleapis.com/gmail/v1/users/me/messages/send";
const idOk=x=>typeof x==="string"&&/^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$/.test(x);
// Fixed welcome template; no tracking, third-party assets or added privileges.
const site="https://heartlandathleticsgroup.com";
const subjectWelcome="Welcome to Heartland Athletics Group";
const escapeHtml=s=>s.replace(/[&<>"']/g,c=>({"&":"&amp;","<":"&lt;",">":"&gt;",'"':"&quot;","'":"&#39;"})[c]);
const mime64=s=>Buffer.from(s,"utf8").toString("base64").match(/.{1,76}/g).join("\r\n");
const dateHeader=()=>new Date().toUTCString().replace(/ GMT$/," +0000");
function renderWelcome(id,destination,token,postalFooter,date){
 const [m,u]=token.split(":"),manage=site+"/preferences/#manage:"+m,unsubscribe=site+"/preferences/#unsubscribe:"+u;
 const plain=["Welcome to Heartland Athletics Group","","Thank you for subscribing to H.A.G. updates. Your selected email preferences are active. No additional confirmation is required.","","Manage preferences: "+manage,"Unsubscribe: "+unsubscribe,"","If your management link has expired, request a new link at "+site+"/preferences/.","If you did not sign up, please unsubscribe or contact us for help.","These optional updates do not register you for a program or tournament.","","Add "+GMAIL_FROM+" to your contacts to help our updates reach your inbox.","","Heartland Athletics Group LLC","Compete. Develop. Inspire.",postalFooter,"Questions: "+GMAIL_REPLY_TO].join("\r\n");
 const html='<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>'+subjectWelcome+'</title></head><body style="margin:0;background:#f5f6fa;color:#171717;font-family:Arial,Helvetica,sans-serif"><table role="presentation" width="100%" cellspacing="0" cellpadding="0" border="0"><tr><td align="center" style="padding:24px 12px"><table role="presentation" width="100%" cellspacing="0" cellpadding="0" border="0" style="max-width:600px;background:#ffffff;border:1px solid #dce1e8"><tr><td align="center" bgcolor="#0d0d0d" style="padding:28px 24px;border-bottom:4px solid #f5b500"><img src="'+site+'/assets/assets/hag-logo.png" width="88" height="88" alt="Heartland Athletics Group logo" style="display:block;margin:0 auto 16px;border:0"><p style="margin:0;color:#f5b500;font-size:13px;font-weight:bold;letter-spacing:2px">HEARTLAND ATHLETICS GROUP</p><h1 style="margin:12px 0 0;color:#ffffff;font-size:30px;line-height:1.2">Welcome to H.A.G.!</h1></td></tr><tr><td style="padding:28px 24px;font-size:16px;line-height:1.6;color:#171717"><p style="margin:0 0 16px">Thank you for subscribing to Heartland Athletics Group updates.</p><p>Your selected email preferences are active. <strong>No additional confirmation is required.</strong></p><p>You can change your interests or unsubscribe anytime.</p><table role="presentation" width="100%" cellspacing="0" cellpadding="0" border="0"><tr><td align="center" bgcolor="#f5b500" style="border-radius:8px"><a href="'+escapeHtml(manage)+'" style="display:block;padding:14px 16px;color:#0d0d0d;font-weight:bold;text-decoration:none">Manage Preferences</a></td></tr><tr><td height="12">&nbsp;</td></tr><tr><td align="center" style="border:1px solid #174baf;border-radius:8px"><a href="'+escapeHtml(unsubscribe)+'" style="display:block;padding:13px 16px;color:#174baf;font-weight:bold;text-decoration:underline">Unsubscribe</a></td></tr></table><p style="font-size:14px">If your management link has expired, <a href="'+site+'/preferences/" style="color:#174baf">request a new link</a>. If you did not sign up, please unsubscribe or contact us for help.</p><p style="font-size:14px">These optional H.A.G. updates do not register you for a program or tournament.</p><p style="font-size:14px">Add <a href="mailto:'+GMAIL_FROM+'" style="color:#174baf">'+GMAIL_FROM+'</a> to your contacts to help our updates reach your inbox.</p></td></tr><tr><td align="center" bgcolor="#0d0d0d" style="padding:24px;border-top:4px solid #0057ff;color:#ffffff;font-size:13px;line-height:1.6"><strong>Heartland Athletics Group LLC</strong><br><span style="color:#f5b500;font-weight:bold">Compete. Develop. Inspire.</span><br><br>'+escapeHtml(postalFooter)+'<br>Questions? <a href="mailto:'+GMAIL_REPLY_TO+'" style="color:#ffffff;text-decoration:underline">'+GMAIL_REPLY_TO+'</a></td></tr></table></td></tr></table></body></html>';
 const b="hag-welcome-"+id;
 return ["From: Heartland Athletics Group <"+GMAIL_FROM+">","Reply-To: "+GMAIL_REPLY_TO,"To: "+destination,"Subject: "+subjectWelcome,"Message-ID: <"+id+"@heartlandathleticsgroup.com>","Date: "+date,"MIME-Version: 1.0",'Content-Type: multipart/alternative; boundary="'+b+'"',"","--"+b,"Content-Type: text/plain; charset=UTF-8","Content-Transfer-Encoding: base64","",mime64(plain),"--"+b,"Content-Type: text/html; charset=UTF-8","Content-Transfer-Encoding: base64","",mime64(html),"--"+b+"--",""].join("\r\n");
}
function validateWelcome(raw,head,postalFooter){
 if(head.length!==8||!head[2]?.startsWith("To: ")||!validEmail(head[2].slice(4)))return false;
 const id=head[4]?.match(/^Message-ID: <([a-f0-9-]{36})@heartlandathleticsgroup\.com>$/)?.[1],date=head[5]?.match(/^Date: ((?:Mon|Tue|Wed|Thu|Fri|Sat|Sun), \d{2} (?:Jan|Feb|Mar|Apr|May|Jun|Jul|Aug|Sep|Oct|Nov|Dec) \d{4} \d{2}:\d{2}:\d{2} \+0000)$/)?.[1];
 if(!idOk(id)||!date||!Number.isFinite(Date.parse(date)))return false;
 const b="hag-welcome-"+id,marker="--"+b+"\r\nContent-Type: text/plain; charset=UTF-8\r\nContent-Transfer-Encoding: base64\r\n\r\n";
 const p=raw.split(marker);if(p.length!==2)return false;
 const encoded=p[1].split("\r\n--"+b+"\r\n",1)[0];
 if(!/^[A-Za-z0-9+/=\r\n]+$/.test(encoded))return false;
 const plain=Buffer.from(encoded,"base64").toString("utf8");
 const m=plain.match(/(?:^|\r\n)Manage preferences: https:\/\/heartlandathleticsgroup\.com\/preferences\/#manage:([a-f0-9]{64})\r\nUnsubscribe: https:\/\/heartlandathleticsgroup\.com\/preferences\/#unsubscribe:([a-f0-9]{64})\r\n/);
 return !!m&&raw===renderWelcome(id,head[2].slice(4),m[1]+":"+m[2],postalFooter,date);
}

async function readJson(r){
 if(!r.body)return null;const reader=r.body.getReader(),parts=[];let total=0;
 try{while(true){const {done,value}=await reader.read();if(done)break;total+=value.byteLength;if(total>65536)throw Error("Provider response too large");parts.push(value);}
 if(!total)return null;
 if(!/^application\/json(?:;|$)/i.test(r.headers.get("content-type")||""))throw Error("Unexpected provider content type");
 return JSON.parse(new TextDecoder("utf-8",{fatal:true}).decode(Buffer.concat(parts)));
 }finally{void reader.cancel().catch(()=>{});}
}
export function createBoundedHttp({mode,fetchFixture}){
 if(mode!=="release-candidate"||typeof fetchFixture!=="function")throw Error("Isolated transport required");
 return async(url,options)=>{
  if(![TOKEN,REVOKE,SEND,API+"/rest/v1/rpc/hag_gmail_admin_proof"].includes(url))throw Error("Endpoint denied");
  const controller=new AbortController();let timer;
  try{
   const task=(async()=>{const r=await fetchFixture(url,{...options,method:"POST",redirect:"error",credentials:"omit",cache:"no-store",referrerPolicy:"no-referrer",signal:controller.signal});if(r.redirected||r.status>=300&&r.status<400)throw Error("Redirect denied");return {status:r.status,body:await readJson(r)};})();
   return await Promise.race([task,new Promise((_,reject)=>{timer=setTimeout(()=>{controller.abort();reject(Error("Timeout"));},5000);})]);
  }catch{throw Error("Provider request unavailable");}finally{clearTimeout(timer);}
 };
}
// Exact response parser. Google refresh may omit scope; only inherit an
// already-validated send-only grant, never assume scope on initial exchange.
export function parseGrant(response,{refresh=false,previousScope=null}={}){
 const b=response?.body;
 if(response?.status!==200||!b||!safeToken(b.access_token)||(typeof b.token_type!=="string"||b.token_type.toLowerCase()!=="bearer")||!Number.isInteger(b.expires_in)||b.expires_in<1||b.expires_in>3600)return null;
 const scope=b.scope===undefined&&refresh?previousScope:b.scope;
 if(!scopeIsSendOnly(scope)||(!refresh&&!safeToken(b.refresh_token))||(refresh&&b.refresh_token!==undefined))return null;
 return {access_token:b.access_token,token_type:"Bearer",scope:GMAIL_SCOPE,expires_in:b.expires_in,...(!refresh?{refresh_token:b.refresh_token}:{})};
}
export function createProductionProtocol({mode,fetchFixture,clientId,clientSecret,postalFooter,network={oauth:false,send:false},diagnostic=()=>{}}){
 if(mode!=="release-candidate"||typeof clientId!=="string"||! /^[a-zA-Z0-9._-]+[.]apps[.]googleusercontent[.]com$/.test(clientId)||!safeToken(clientSecret)||typeof postalFooter!=="string"||postalFooter.trim().length<15||postalFooter.length>300||/[\x00-\x1f\x7f]/.test(postalFooter))throw Error("Invalid private configuration");
 const http=createBoundedHttp({mode,fetchFixture});
 const form=(url,p)=>http(url,{headers:{"Content-Type":"application/x-www-form-urlencoded"},body:new URLSearchParams(p).toString()});
 const request=async({url,method,headers,body})=>{
  if(method!=="POST"||typeof body!=="string"||body.length>65536)throw Error("Invalid provider request");
  if(url===TOKEN){
   if(!network.oauth)throw Error("Google authorization disabled");
   const p=new URLSearchParams(body),keys=[...p.keys()],grant=p.get("grant_type"),refresh=grant==="refresh_token";
   const allowed=refresh?["client_id","client_secret","grant_type","refresh_token"]:["client_id","client_secret","grant_type","code","redirect_uri","code_verifier"];
   if(keys.length!==allowed.length||new Set(keys).size!==keys.length||keys.some(k=>!allowed.includes(k))||p.get("client_id")!==clientId||p.get("client_secret")!==clientSecret)throw Error("Invalid provider grant");
   if(refresh?!safeToken(p.get("refresh_token")):grant!=="authorization_code"||!safeToken(p.get("code"))||p.get("redirect_uri")!==CALLBACK_URI||!/^[A-Za-z0-9_-]{43}$/.test(p.get("code_verifier")||""))throw Error("Invalid provider grant");
   let response;try{response=await form(TOKEN,p);}catch(e){diagnostic("token-transport-unavailable");throw e;}
   const g=parseGrant(response,{refresh,previousScope:GMAIL_SCOPE});
   if(!g){
    const b=response?.body;
    if(response.status!==200){
     const reason=b?.error;
     diagnostic(reason==="invalid_grant"?"token-invalid-grant":reason==="invalid_client"?"token-invalid-client":reason==="unauthorized_client"?"token-unauthorized-client":reason==="access_denied"?"token-access-denied":response.status===429?"token-rate-limited":"token-provider-rejected");
    }else if(!safeToken(b?.access_token))diagnostic("token-access-missing-or-invalid");
    else if(!scopeIsSendOnly(b?.scope===undefined&&refresh?GMAIL_SCOPE:b?.scope))diagnostic("token-scope-not-send-only");
    else if(!refresh&&!safeToken(b?.refresh_token))diagnostic("token-refresh-missing-or-invalid");
    else if(typeof b?.token_type!=="string"||b.token_type.toLowerCase()!=="bearer")diagnostic("token-type-invalid");
    else if(!Number.isInteger(b?.expires_in)||b.expires_in<1||b.expires_in>3600)diagnostic("token-expiry-invalid");
    else diagnostic("token-response-invalid");
    return response.status===200?{status:400,body:response.body}:response;
   }
   diagnostic("token-grant-validated");
   if(!safeToken(g.access_token)||(!refresh&&!safeToken(g.refresh_token)))throw Error("Fixture token required");
   return {status:200,body:g};
  }
  if(url===REVOKE){if(!network.oauth)throw Error("Google authorization disabled");const p=new URLSearchParams(body);if([...p.keys()].length!==1||!safeToken(p.get("token")))throw Error("Invalid revocation");return form(REVOKE,p);}
  if(url===SEND){
   if(!network.oauth||!network.send)throw Error("Email delivery disabled");
   const h=new Headers(headers),access=h.get("authorization")?.match(/^Bearer (.+)$/)?.[1];if(!safeToken(access))throw Error("Invalid send grant");
   const p=JSON.parse(body),raw=Buffer.from(p.raw||"","base64url").toString("utf8"),head=raw.split("\r\n\r\n",1)[0].split("\r\n");
   if(Object.keys(p).length!==1||typeof p.raw!=="string")throw Error("Invalid message");
   if(head[3]==="Subject: "+subjectWelcome){if(!validateWelcome(raw,head,postalFooter))throw Error("Invalid welcome message");}
   else if(head.length!==7||head[0]!=="From: Heartland Athletics Group <"+GMAIL_FROM+">"||head[1]!=="Reply-To: "+GMAIL_REPLY_TO||!head[2]?.startsWith("To: ")||!validEmail(head[2].slice(4))||!/^Subject: (Manage your H\.A\.G\. email preferences|Unsubscribe from H\.A\.G\. marketing email)$/.test(head[3])||!/^Message-ID: <[a-f0-9-]{36}@heartlandathleticsgroup\.com>$/.test(head[4])||head[5]!=="MIME-Version: 1.0"||head[6]!=="Content-Type: text/plain; charset=UTF-8; format=flowed"||!raw.includes("\r\n"+postalFooter+"\r\n"))throw Error("Invalid message");
   const r=await http(SEND,{headers:{"Authorization":"Bearer "+access,"Content-Type":"application/json"},body:JSON.stringify(p)});
   // Gmail message IDs are opaque, not fixture-prefixed in the real protocol.
   if(r.status>=200&&r.status<300&&typeof r.body?.id==="string"&&/^[a-zA-Z0-9_-]{1,256}$/.test(r.body.id))return {status:r.status,body:{id:r.body.id}};
   return r.status>=200&&r.status<300?{status:502,body:null}:r;
  }
  throw Error("Endpoint denied");
 };
 const render=({id,destination,purpose,token})=>{
  if(!idOk(id)||!validEmail(destination)||!["manage","unsubscribe","welcome"].includes(purpose)||typeof token!=="string"||!(purpose==="welcome"?/^[a-f0-9]{64}:[a-f0-9]{64}$/:/^[a-f0-9]{64}$/).test(token))throw Error("Invalid subscription email");
  if(purpose==="welcome")return {raw:Buffer.from(renderWelcome(id,destination,token,postalFooter,dateHeader()),"utf8").toString("base64url")};
  // Access requests retain their existing text-only message.
  const subject=purpose==="welcome"?"Welcome to Heartland Athletics Group":purpose==="manage"?"Manage your H.A.G. email preferences":"Unsubscribe from H.A.G. marketing email";
   const [manage,unsubscribe]=token.split(":");
   const content=purpose==="welcome"?["Thank you for subscribing to Heartland Athletics Group updates.","Your eligible email sports and update preferences are active. No additional confirmation is required.","Please add no-reply@heartlandathleticsgroup.com to your contacts to help our emails reach your inbox.","","Manage preferences: https://heartlandathleticsgroup.com/preferences/#manage:"+manage,"If your secure management link has expired, request a fresh link at https://heartlandathleticsgroup.com/preferences/.","Unsubscribe: https://heartlandathleticsgroup.com/preferences/#unsubscribe:"+unsubscribe,"If you did not sign up, please unsubscribe or contact us for help.","These are optional H.A.G. marketing updates, not a program registration. You can stop marketing email at any time.","","Heartland Athletics Group LLC","Compete. Develop. Inspire."]: [subject+". If you did not request this link, ignore this email.","https://heartlandathleticsgroup.com/preferences/#"+purpose+":"+token,"To stop all marketing email, use an unsubscribe link or contact "+GMAIL_REPLY_TO+". No account or fee is required."];
  const raw=["From: Heartland Athletics Group <"+GMAIL_FROM+">","Reply-To: "+GMAIL_REPLY_TO,"To: "+destination,"Subject: "+subject,"Message-ID: <"+id+"@heartlandathleticsgroup.com>","MIME-Version: 1.0","Content-Type: text/plain; charset=UTF-8; format=flowed","",...content,"",postalFooter,"Questions: "+GMAIL_REPLY_TO,""].join("\r\n");
  return {raw:Buffer.from(raw,"utf8").toString("base64url")};
 };
 return Object.freeze({request,render,callback:CALLBACK_URI});
}
export function createUserProofRpc({mode,fetchFixture,publishableKey}){
 if(mode!=="release-candidate"||typeof publishableKey!=="string"||!publishableKey.startsWith("sb_publishable_"))throw Error("Invalid private configuration");
 const http=createBoundedHttp({mode,fetchFixture});
 return async ({name,args,bearer})=>{
  if(name!=="hag_gmail_admin_proof"||Object.keys(args||{}).length||!jwt(bearer))return {error:true};
  try{const r=await http(API+"/rest/v1/rpc/hag_gmail_admin_proof",{headers:{apikey:publishableKey,Authorization:"Bearer "+bearer,"Content-Type":"application/json"},body:"{}"});return r.status===200?{data:r.body}:{error:true};}catch{return {error:true};}
 };
}
