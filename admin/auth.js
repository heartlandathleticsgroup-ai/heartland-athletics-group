import {createOwnerOrders} from "./sms-owner-orders.mjs";
import {mountSmsPlanning} from "./sms-campaign-panel.mjs?v=1";
import {READINESS_RELEASED,mountReadiness} from "./gm-readiness.mjs";
import {attachRecipientTimezone} from "./sms-recipient-timezone.mjs?v=3";
import {OWNER_RECONSENT_RELEASED,attachOwnerReconsent} from "./sms-owner-reconsent.mjs?v=2";
import {mountSmsRecipientPreparation} from "./sms-recipient-preparation.mjs?v=1";
import {mountSmsAuthorizationReadiness} from "./sms-authorization-readiness.mjs?v=1";
import {mountPhase16Readiness} from "./gm-phase16-readiness.mjs?v=1";
import {privateDownloadFetch} from "./gm-private-download-fetch.mjs?v=1";
import {STAFF_ACCESS_RELEASED,STAFF_INVITATIONS_RELEASED,STAFF_OWNER_PREVIEW_RELEASED} from "./staff-access-release.mjs?v=4";
import {mountStaffOwner} from "./staff-access.mjs?v=4";
import {GM_DOCUMENTS_RELEASED,GM_PUBLIC_VOLUNTEERS_RELEASED,GM_FINANCIAL_IMPORT_RELEASED} from "./gus-macker-release.mjs?v=2";
import {attachGusMacker} from "./gus-macker.mjs?v=14";
import {attachSubscriberProfiles} from "./subscriber-profiles.mjs?v=1";
import {attachAnalytics} from "./analytics.mjs?v=1";
import {attachAssistantAdmin,createAssistantAdminApi} from "./assistant-admin.mjs?v=4-public6";
import {nextPanel,isSixDigit,expired} from "./auth-state.mjs";
import {signInWithVerifiedPasskey} from "./verified-passkey.mjs";
import {attachCommunications} from "./communications.mjs";
import {attachRecordOperations} from "./record-operations.mjs?v=2";
import {attachAdminWorkspace} from "./workspace.mjs";
import {attachWorkspaceQueue} from "./workspace-queue.mjs";
import {attachGovernance} from "./workspace-governance.mjs";
import {attachSportCatalog} from "./sport-catalog-operations.mjs?v=1";
import {attachEmailOptout} from "./email-optout.mjs";
import {attachEmailPlanning,createEmailPlanningApi} from "./email-planning.mjs?v=5";
import {attachGmailControls,createGmailAdminClient} from "./gmail-connection.mjs?v=connected2";
import {attachCMS} from "./cms.mjs?v=3";
const BASE="https://unrqbfngcgvqnytxbtgj.supabase.co", PUBLISHABLE_KEY="sb_publishable_JeTzqF2gS0-pEHLs3VLOmg_GmK22bon";
const $=id=>document.getElementById(id);
const panels=["login","enroll","challenge","authorized"];
const notices={login:"Sign in with your approved administrator account.",enroll:"An authenticator is required before administrative access.",challenge:"Complete authenticator verification.",authorized:"Secure administrator session verified.",denied:"Access denied or session expired. Sign in again."};
const STORAGE="hag-admin-auth-v1", CLOCK="hag-admin-clock-v1";
let communications=null,cms=null,gmailControls=null,emailOptout=null,emailPlanning=null,recordOperations=null,sportCatalog=null,adminWorkspace=null,workspaceQueue=null,governance=null,assistantAdmin=null,analytics=null,subscriberProfiles=null,gusMacker=null;
let staffOwner=null,readiness=null,phase16Readiness=null,smsPlanning=null,smsAuthorizationReadiness=null,smsRecipientPreparation=null,ownerReconsent=null,recipientTimezone=null;
let client=null,busy=false,started=0,last=0,active=false,enrollment=null,currentPanel=null;
const say=s=>{$("notice").textContent=s;};
function passkeyAvailable(){return !!(window.isSecureContext&&window.PublicKeyCredential&&navigator.credentials&&client?.auth?.passkey?.startAuthentication&&client?.auth?.registerPasskey);}
function clearEnrollment(){enrollment=null;$("enroll-details").hidden=true;$("qr").removeAttribute("src");$("setup-key").textContent="";$("enroll-code").value="";$("start-enroll").disabled=false;}
function show(panel){
 if(panel!=="authorized"){communications?.clear();cms?.clear();gmailControls?.clear();emailOptout?.clear();emailPlanning?.clear();recordOperations?.clear();sportCatalog?.clear();adminWorkspace?.clear();workspaceQueue?.clear();governance?.clear();assistantAdmin?.clear();analytics?.clear();subscriberProfiles?.clear();gusMacker?.clear();staffOwner?.clear();readiness?.clear();phase16Readiness?.clear();smsPlanning?.clear();smsAuthorizationReadiness?.clear();smsRecipientPreparation?.clear();ownerReconsent?.clear();recipientTimezone?.clear();}
 panels.forEach(p=>{$(p+"-panel").hidden=p!==panel;});
 currentPanel=panel;$("signout").hidden=panel==="login";
 gmailControls?.refreshAccess?.();
 $("passkey-login").hidden=!passkeyAvailable();$("passkey-hint").hidden=!passkeyAvailable();$("register-passkey").hidden=!passkeyAvailable();
 if(panel!=="enroll")clearEnrollment();
 if(panel!=="challenge")$("challenge-code").value="";
 say(notices[panel]||notices.denied);
}
function saveClock(){sessionStorage.setItem(CLOCK,JSON.stringify({started,last}));}
function clearClock(){active=false;started=0;last=0;try{sessionStorage.removeItem(CLOCK);}catch{}}
function beginClock(){started=Date.now();last=started;active=true;saveClock();}
function data(result){if(result.error)throw result.error;return result.data;}
async function lock(text=notices.denied){
 show("login");clearClock();$("password").value="";$("challenge-code").value="";clearEnrollment();
 let confirmed=false;
 try{const result=await client.auth.signOut({scope:"local"});confirmed=!result.error;}catch{}
 try{sessionStorage.removeItem(STORAGE);}catch{}
 say(confirmed?text:text+" Local access is locked; server sign-out could not be confirmed.");
}
async function assess(){
 const {user}=data(await client.auth.getUser());
 if(!user){await lock();return;}
 const state=data(await client.rpc("hag_admin_access_state"));
 if(state==="denied"){await lock();return;}
 let factors=[];
 if(state==="challenge"){
   const all=data(await client.auth.mfa.listFactors());
   factors=(all.totp||[]).filter(f=>f.status==="verified");
 }
 const panel=nextPanel(state,factors);
 if(panel==="denied"){await lock();return;}
 if(panel==="challenge"){
   $("factor").replaceChildren(...factors.map(f=>{const o=document.createElement("option");o.value=f.id;o.textContent=f.friendly_name||"Authenticator";return o;}));
 }
 const entering=panel==='authorized'&&currentPanel!==panel;
 show(panel);
 if(panel==="authorized"){
   if(entering)void cms?.refresh();
   const assurance=data(await client.auth.mfa.getAuthenticatorAssuranceLevel());
   $("register-passkey").hidden=!passkeyAvailable()||assurance.currentLevel!=="aal2";
 }
}
async function run(fn,onError="Unable to complete this security step. Try again or use account recovery."){
 if(busy||!client)return;
 busy=true;
 const controls=[...document.querySelectorAll("button")];const wasDisabled=controls.map(x=>x.disabled);controls.forEach(x=>x.disabled=true);
 try{
  if(active&&expired(Date.now(),last,started)){await lock("Session ended. Sign in again.");return;}
  await fn();
 }catch{say(onError);}finally{controls.forEach((x,i)=>x.disabled=wasDisabled[i]);busy=false;gmailControls?.refreshAccess?.();}
}
function on(id,event,fn){$(id).addEventListener(event,ev=>{ev.preventDefault();void fn();});}
on("login-form","submit",()=>run(async()=>{
 const password=$("password").value,email=$("email").value.trim();$("password").value="";
 data(await client.auth.signInWithPassword({email,password}));beginClock();
 try{await assess();}catch{await lock("Unable to verify administrative access. Sign in again.");}
},"Sign-in failed. Check your credentials or contact the authorized account owner."));
on("passkey-login","click",()=>run(async()=>{
 if(!passkeyAvailable())throw Error("Unavailable");
 await signInWithVerifiedPasskey(client,BASE,PUBLISHABLE_KEY);beginClock();
 try{await assess();}catch{await lock("Unable to verify administrative access. Sign in again.");}
},"Passkey sign-in unavailable or cancelled. Use your password and authenticator."));
on("start-enroll","click",()=>run(async()=>{
 if(currentPanel!=="enroll"||enrollment)return;
 const state=data(await client.rpc("hag_admin_access_state"));if(state!=="enroll"){await assess();return;}
 const factor=data(await client.auth.mfa.enroll({factorType:"totp",friendlyName:"H.A.G. authenticator",issuer:"Heartland Athletics Group"}));
 if(!factor.id||!factor.totp?.secret||typeof factor.totp.qr_code!=="string"||!factor.totp.qr_code.startsWith("data:image/svg+xml"))throw Error("Invalid enrollment");
 enrollment=factor.id;$("qr").src=factor.totp.qr_code;$("setup-key").textContent=factor.totp.secret;$("enroll-details").hidden=false;say("Add this key to your authenticator and verify its code.");
}));
async function verify(factor,code){
 if(!factor||!isSixDigit(code))throw Error("Invalid code");
 const challenge=data(await client.auth.mfa.challenge({factorId:factor}));
 data(await client.auth.mfa.verify({factorId:factor,challengeId:challenge.id,code}));
 clearEnrollment();
 try{await assess();}catch{await lock("Unable to verify administrative access. Sign in again.");}
}
on("enroll-form","submit",()=>run(async()=>{const code=$("enroll-code").value;$("enroll-code").value="";await verify(enrollment,code);},"Code verification failed. Use a fresh code from your authenticator."));
on("challenge-form","submit",()=>run(async()=>{const code=$("challenge-code").value;$("challenge-code").value="";await verify($("factor").value,code);},"Code verification failed. Use a fresh code from your authenticator."));
on("register-passkey","click",()=>run(async()=>{
 if(currentPanel!=="authorized"||data(await client.rpc("hag_admin_access_state"))!=="authorized"){await lock();return;}
 if(!passkeyAvailable()||data(await client.auth.mfa.getAuthenticatorAssuranceLevel()).currentLevel!=="aal2")throw Error("Password and authenticator session required");
 data(await client.auth.registerPasskey());await assess();if(currentPanel==="authorized")say("Passkey registered. It requires administrator approval for code-free login.");
},"Passkey setup unavailable or cancelled. Password and authenticator sign-in remain available."));
on("signout","click",()=>run(()=>lock("Signed out.")));
function checkClock(){
 if(!active||busy)return;
 if(expired(Date.now(),last,started))void run(()=>lock("Session ended. Sign in again."));
}
function touch(){if(active&&!expired(Date.now(),last,started)){last=Date.now();try{saveClock();}catch{void run(()=>lock());}}else checkClock();}
["pointerdown","keydown","touchstart"].forEach(event=>document.addEventListener(event,touch,{passive:true}));
async function recheck(){
 if(!active||busy)return;
 if(expired(Date.now(),last,started)){await run(()=>lock("Session ended. Sign in again."));return;}
 if(currentPanel==="enroll"&&enrollment){await run(async()=>{try{const state=data(await client.rpc("hag_admin_access_state"));if(state!=="enroll")await assess();}catch{await lock("Unable to verify administrative access. Sign in again.");}});return;}
 await run(async()=>{try{await assess();}catch{await lock("Unable to verify administrative access. Sign in again.");}});
}
document.addEventListener("visibilitychange",()=>{if(document.visibilityState==="visible")void recheck();});
setInterval(checkClock,15000);setInterval(()=>void recheck(),60000);
async function init(){
 try{
  if(!window.isSecureContext||!window.supabase?.createClient)throw Error("Secure context required");
  // Public publishable key only; no privileged keys, passwords or provider secrets.
  client=window.supabase.createClient(BASE,PUBLISHABLE_KEY,{global:{fetch:privateDownloadFetch(BASE)},auth:{flowType:"pkce",detectSessionInUrl:false,storage:sessionStorage,storageKey:STORAGE,persistSession:true,autoRefreshToken:true}});
  const allowed=()=>active&&currentPanel==="authorized"&&!expired(Date.now(),last,started);
  communications=attachCommunications($("authorized-panel"),async(view,offset,channel)=>{
   if(!allowed())throw Error("Access unavailable");
   return data(await client.rpc("hag_communications_read",{p_view:view,p_offset:offset,p_channel:channel}));
  },allowed);
  cms=attachCMS($("authorized-panel"),async(name,args)=>{if(!allowed())throw Error("Access unavailable");return data(await client.rpc(name,args));},allowed);
  const gmailApi=createGmailAdminClient({allowed,getBearer:async()=>{if(!allowed())throw Error("Access unavailable");const {session}=data(await client.auth.getSession());if(!allowed()||!session)throw Error("Access unavailable");return session.access_token;},request:globalThis.fetch.bind(globalThis)});
  gmailControls=attachGmailControls($("authorized-panel"),{allowed,api:gmailApi});
  emailOptout=attachEmailOptout($("authorized-panel"),{allowed,withdraw:async destination=>{if(!allowed())throw Error("Access unavailable");return data(await client.rpc("hag_sport_admin",{p_action:"optout-email",p_code:destination}));}});
  const emailPlanningApi=createEmailPlanningApi({allowed,rpc:async(name,args)=>data(await client.rpc(name,args))});
  emailPlanning=attachEmailPlanning($("authorized-panel"),{allowed,api:emailPlanningApi,
   windowSeconds:async()=>{if(!allowed())throw Error();return data(await client.rpc("hag_email_verification_seconds"));},
   publicSports:async()=>{
    const r=await fetch(BASE+"/functions/v1/hag-subscriptions",{method:"POST",headers:{"Content-Type":"application/json"},credentials:"omit",cache:"no-store",redirect:"error",body:JSON.stringify({action:"sport-catalog"})});
    if(!r.ok)throw Error();return (await r.json()).catalog;
   },
   reverify:async()=>{
    if(!allowed()||!passkeyAvailable()||busy)throw Error();
    const before=data(await client.auth.getUser()).user.id;
    const isolated=window.supabase.createClient(BASE,PUBLISHABLE_KEY,{auth:{storageKey:"hag-campaign-verify",persistSession:false,autoRefreshToken:false,detectSessionInUrl:false}});
    const fresh=await signInWithVerifiedPasskey(isolated,BASE,PUBLISHABLE_KEY);
    if(!allowed()||$("module-email").hidden||fresh.user?.id!==before||data(await isolated.rpc("hag_admin_access_state"))!=="authorized"||data(await client.auth.getUser()).user.id!==before||!allowed())throw Error();
    data(await client.auth.setSession({access_token:fresh.session.access_token,refresh_token:fresh.session.refresh_token}));
    if(!allowed()||data(await client.rpc("hag_admin_access_state"))!=="authorized"){await lock();throw Error();}
   }
  });
  recordOperations=attachRecordOperations($("authorized-panel"),{allowed,rpc:async(name,args)=>{if(!allowed())throw Error("Access unavailable");return data(await client.rpc(name,args));}});
  adminWorkspace=attachAdminWorkspace($("authorized-panel"),{enabled:true,allowed,rpc:async(name,args)=>{if(!allowed())throw Error("Access unavailable");return data(await client.rpc(name,args));}});
  workspaceQueue=attachWorkspaceQueue($("authorized-panel"),{enabled:true,allowed,rpc:async(name,args)=>{if(!allowed())throw Error("Access unavailable");return data(await client.rpc(name,args));}});
  governance=attachGovernance($("authorized-panel"),{enabled:true,allowed,rpc:async(name,args)=>{if(!allowed())throw Error("Access unavailable");return data(await client.rpc(name,args));}});
  sportCatalog=attachSportCatalog($("authorized-panel"),{allowed,rpc:async(name,args)=>{if(!allowed())throw Error("Access unavailable");return data(await client.rpc(name,args));}});
  const assistantApi=createAssistantAdminApi({allowed,publishableKey:PUBLISHABLE_KEY,getBearer:async()=>{if(!allowed())throw Error("Access unavailable");const {session}=data(await client.auth.getSession());if(!allowed()||!session)throw Error("Access unavailable");return session.access_token;}});
  assistantAdmin=attachAssistantAdmin($("authorized-panel"),{allowed,api:assistantApi});
  analytics=attachAnalytics($("authorized-panel"),{allowed,rpc:async(name,args)=>{if(!allowed()||name!=="hag_admin_email_overview")throw Error("Access unavailable");return data(await client.rpc(name,args));}});
  subscriberProfiles=attachSubscriberProfiles($("authorized-panel"),{allowed,rpc:async(name,args)=>{if(!allowed()||name!=="hag_admin_subscriber_profiles")throw Error("Access unavailable");return data(await client.rpc(name,args));}});
  gusMacker=attachGusMacker($("authorized-panel"),{allowed,rpc:async(args)=>{if(!allowed())throw Error("Access unavailable");return data(await client.rpc("hag_admin_gus_macker",args));},importRpc:async(args)=>{if(!allowed()||!GM_FINANCIAL_IMPORT_RELEASED)throw Error('Import unavailable');return data(await client.rpc('hag_admin_gm_import',args));},volunteerRpc:async(args)=>{if(!allowed()||args.p_action==="campaign"&&!GM_PUBLIC_VOLUNTEERS_RELEASED)throw Error("Access unavailable");return data(await client.rpc("hag_admin_gm_volunteers",args));},staffingRpc:async(args)=>{if(!allowed())throw Error("Access unavailable");return data(await client.rpc("hag_admin_gm_staffing",args));},operationsRpc:async(args)=>{if(!allowed())throw Error("Access unavailable");return data(await client.rpc("hag_admin_gm_operations",args));},documentRpc:async(args)=>{if(!allowed()||!GM_DOCUMENTS_RELEASED)throw Error("Access unavailable");return data(await client.rpc("hag_admin_gm_documents",args));},documentUpload:async(bucket,path,file)=>{if(!allowed()||!GM_DOCUMENTS_RELEASED||!["hag-gm-documents-private","hag-gm-tax-private"].includes(bucket))throw Error("Access unavailable");return data(await client.storage.from(bucket).upload(path,file,{contentType:"application/pdf",cacheControl:"0",upsert:false}));},documentDownload:async(bucket,path)=>{if(!allowed()||!GM_DOCUMENTS_RELEASED||!["hag-gm-documents-private","hag-gm-tax-private"].includes(bucket))throw Error("Access unavailable");return data(await client.storage.from(bucket).download(path));}});
  smsPlanning=mountSmsPlanning($("module-sms"),{allowed,delivery:createOwnerOrders({client,allowed,host:$("module-sms"),data}),rpc:async(name,args)=>{
   if(!allowed()||$("module-sms").hidden||!["hag_sport_admin","hag_sport_admin_drafts","hag_sport_admin_campaign_review","hag_sms_campaign_inspection"].includes(name))throw Error("Access unavailable");
   return data(await client.rpc(name,args));
  }});
  smsAuthorizationReadiness=mountSmsAuthorizationReadiness($("module-sms"),{allowed,read:async()=>{if(!allowed())throw Error("Access unavailable");return data(await client.rpc("hag_sms_admin_readiness"));}});
  // Private master check only. Never sends on mount, navigation or status refresh.
  {
    const host=$("module-sms"), box=document.createElement("section");
    const add=(tag,text)=>{const el=document.createElement(tag);el.textContent=text;box.append(el);return el;};
    add("h4","Private SMS delivery check");
    add("p","Master Administrator only. Verify your login within five minutes. This test uses your verified number and reserves up to $0.10. Public signup stays closed.");
    const check=add("button","Check private SMS status"),send=add("button","Send one private confirmation");
    check.type=send.type="button";
    send.hidden=true;
    const status=add("p","No test requested in this session.");
    status.setAttribute("role","status");
    const labels={ready:"Ready for one confirmation to your verified number.",accepted:"Twilio accepted the message. Check status for delivery.",pending:"Waiting for delivery. Check status again shortly.",delivered:"Twilio reports delivery. Please check your phone.",held:"Sending is on hold. Check status before proceeding.",review:"Delivery needs review. Do not resend.","provider-blocked":"Twilio blocked delivery. Do not resend."};
    let busy=false,attempted=false;
    const authorized=()=>allowed()&&host.isConnected&&!host.hidden;
    async function perform(action){
      if(busy||!authorized()||(action==="send"&&(attempted||send.hidden)))return;
      busy=true;check.disabled=true;send.hidden=true;
      if(action==="send")attempted=true;
      status.textContent=attempted?"Checking the one-time request…":"Checking access…";
      try{
        const value=data(await client.functions.invoke("hag-sms-private-check",{body:{action}}));
        if(!authorized())return;
        if(!Object.hasOwn(labels,value?.state))throw Error();
        status.textContent=value.state==="ready"&&attempted?"No confirmation recorded. Report this result before trying again.":labels[value.state];
        send.hidden=action!=="status"||value.state!=="ready"||attempted;
      }catch{
        status.textContent=attempted?"Result unknown. Check status only.":"Verify your Master Administrator session and check again. If unavailable, report this message.";
      }finally{busy=false;check.disabled=false;}
    }
    check.onclick=()=>perform("status");
    send.onclick=()=>perform("send");
    host.append(box);
  }
  smsRecipientPreparation=mountSmsRecipientPreparation($("module-sms"),{allowed,read:async()=>{if(!allowed())throw Error("Access unavailable");return data(await client.rpc("hag_sms_admin_recipient_preparation"));}});
  if(OWNER_RECONSENT_RELEASED){const host=$("module-sms"),ownerAllowed=()=>allowed()&&!host.hidden&&host.isConnected;
    ownerReconsent=attachOwnerReconsent(host,{mode:"owner",allowed:ownerAllowed,rpc:async(name,args)=>{if(!ownerAllowed()||name!=="hag_sms_owner_reconsent")throw Error("Access unavailable");return data(await client.rpc(name,args));}});
    recipientTimezone=attachRecipientTimezone(host,{allowed:ownerAllowed,save:async args=>{if(!ownerAllowed())throw Error("Access unavailable");return data(await client.rpc("hag_sms_admin_timezone",args));}});
    new MutationObserver(()=>{if(host.hidden){ownerReconsent?.clear();recipientTimezone?.clear();}}).observe(host,{attributes:true,attributeFilter:["hidden"]});}
  phase16Readiness=mountPhase16Readiness($("module-security"),{allowed,status:async()=>{if(!allowed())throw Error("Unavailable");return data(await client.rpc("hag_admin_gm_tax_custody",{p_action:"status",p_data:{}}));},readiness:async()=>{if(!allowed())throw Error("Unavailable");return data(await client.rpc("hag_admin_gm_tax_test",{p_action:"readiness",p_data:{}}));}});
  if(READINESS_RELEASED)readiness=mountReadiness($("module-security"),allowed,async()=>data(await client.functions.invoke("hag-gm-dormant-readiness",{body:{}})));
  if(STAFF_ACCESS_RELEASED||STAFF_OWNER_PREVIEW_RELEASED){const host=$("staff-owner-host");$("staff-management-nav").hidden=false;staffOwner=mountStaffOwner(host,{allowed,inviteDelivery:STAFF_INVITATIONS_RELEASED?async(id)=>{if(!allowed())throw Error("Access unavailable");return data(await client.functions.invoke("hag-staff-invite",{body:{id}}));}:undefined,rpc:async(args)=>{if(!allowed())throw Error("Access unavailable");return data(await client.rpc("hag_staff_owner",args));},releaseEnabled:STAFF_ACCESS_RELEASED,previewEnabled:STAFF_OWNER_PREVIEW_RELEASED});$("staff-access-link").hidden=!STAFF_ACCESS_RELEASED;}
  const {session}=data(await client.auth.getSession());
  if(!session){show("login");clearClock();return;}
  const saved=JSON.parse(sessionStorage.getItem(CLOCK)||"null");
  if(!saved||expired(Date.now(),saved.last,saved.started)){await lock("Session ended. Sign in again.");return;}
  started=saved.started;last=saved.last;active=true;
  await assess();
 }catch{if(client)await lock("Secure sign-in is unavailable. Please try again later.");else say("Secure sign-in is unavailable. Reload in a supported HTTPS browser.");}
}
void init();
