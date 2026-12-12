import {STAFF_ACCESS_RELEASED,STAFF_ENROLLMENT_RELEASED,STAFF_CAPTCHA_SITE_KEY} from "../staff-access-release.mjs?v=3";
import {mountStaffWorkspace} from "../staff-access.mjs?v=4";
const $=id=>document.getElementById(id),say=s=>{$("status").textContent=s;};
const BASE="https://unrqbfngcgvqnytxbtgj.supabase.co",KEY="sb_publishable_JeTzqF2gS0-pEHLs3VLOmg_GmK22bon",RETURN="https://www.heartlandathleticsgroup.com/admin/staff/";
if(STAFF_ACCESS_RELEASED&&window.isSecureContext&&window.supabase?.createClient){
 const client=window.supabase.createClient(BASE,KEY,{auth:{flowType:"pkce",detectSessionInUrl:false,storage:sessionStorage,storageKey:"hag-delegated-staff-v1",persistSession:true,autoRefreshToken:true}});
 let controlRevision=null,active=false,workspace=null,epoch=0,busy=false,setup=false,captchaToken=null,widget=null;
 const data=r=>{if(r.error)throw Error("Request unavailable");return r.data;};
 const self=(action,p_data={})=>client.rpc("hag_staff_self",{p_action:action,p_data}).then(data);
 const clear=()=>{epoch++;active=false;workspace?.clear();workspace=null;$("staff-workspace").replaceChildren();$("staff-workspace").hidden=true;$("staff-mfa").hidden=true;$("mfa-setup").replaceChildren();$("mfa-code").value="";$("password-setup").hidden=true;$("new-password").value="";setup=false;};
 const login=()=>{$("logout").hidden=true;$("staff-login").hidden=false;};
 const logout=async()=>{clear();try{
   const {error}=await client.auth.signOut({scope:"local"});
   if(error)throw Error();
  }catch{
   $("logout").hidden=false;
   $("staff-login").hidden=true;
   throw new Error("Local sign-out unconfirmed",{cause:"logout"});
  }
  login();say("Signed out.");};
 const run=async fn=>{if(busy)return;busy=true;try{await fn();}catch(error){say(error?.cause==="logout"?"Sign-out unconfirmed. Retry sign-out before leaving this device.":"Unable to complete this security step. Retry or contact the Master Administrator.");}finally{busy=false;}};
 async function showMfa(n){const list=data(await client.auth.mfa.listFactors());if(n!==epoch)return;let factors=(list.totp||[]).filter(x=>x.status==="verified");
 if(!factors.length){const box=$("mfa-setup");const btn=document.createElement("button");btn.type="button";btn.textContent="Set up authenticator";btn.addEventListener("click",()=>void run(async()=>{if(n!==epoch)return;btn.disabled=true;try{const f=data(await client.auth.mfa.enroll({factorType:"totp",friendlyName:"H.A.G. staff authenticator"}));if(n!==epoch)return;if(!f.id||!f.totp?.secret||!f.totp?.qr_code?.startsWith("data:image/svg+xml"))throw Error();const img=document.createElement("img");img.src=f.totp.qr_code;img.alt="Authenticator setup QR code";img.width=192;img.height=192;const code=document.createElement("code");code.textContent=f.totp.secret;box.replaceChildren(img,code);setFactors([{id:f.id,friendly_name:"New authenticator"}]);}catch{btn.disabled=false;throw Error();}}));box.append(btn);}
 setFactors(factors);$("staff-mfa").hidden=false;say("Complete authenticator verification.");}
 function setFactors(factors){$("mfa-factor").replaceChildren(...factors.map(f=>{const o=document.createElement("option");o.value=f.id;o.textContent=f.friendly_name||"Authenticator";return o;}));}
 async function assess(){clear();const n=epoch;try{const r=await self("status");if(n!==epoch)return;$("logout").hidden=false;$("staff-login").hidden=true;
 if(r.state==="active"){controlRevision=r.controlRevision;active=true;$("staff-workspace").hidden=false;workspace=mountStaffWorkspace($("staff-workspace"),{allowed:()=>active&&n===epoch,rpc:args=>client.rpc("hag_staff_workspace",args).then(data)});say("Assigned staff access verified.");}
 else if(r.state==="request"){const host=$("staff-workspace");host.hidden=false;const input=document.createElement("input");input.placeholder="Your name";input.setAttribute("aria-label","Display name");const b=document.createElement("button");b.textContent="Request staff access";b.type="button";b.addEventListener("click",()=>void run(async()=>{if(n!==epoch)return;await self("request",{display_name:input.value});if(n===epoch)await assess();}));host.append(input,b);say("Verified account — request Master Administrator approval.");}
 else if(r.state==="mfa"){const level=data(await client.auth.mfa.getAuthenticatorAssuranceLevel());if(n!==epoch)return;if(level.currentLevel==="aal2"){await logout();say("Sign in using your new password before accessing staff records.");}else await showMfa(n);}
 else say("Staff access: "+r.state+". If approved or reinstated, sign out and sign in again.");
 }catch{if(n===epoch){clear();login();say("Staff access unavailable.");}}}
 $("staff-login").hidden=false;
 $("signin").addEventListener("submit",e=>{e.preventDefault();void run(async()=>{const password=$("password").value;$("password").value="";data(await client.auth.signInWithPassword({email:$("email").value.trim(),password}));await assess();});});
 $("logout").addEventListener("click",()=>void run(logout));
 $("mfa-form").addEventListener("submit",e=>{e.preventDefault();void run(async()=>{const factorId=$("mfa-factor").value,code=$("mfa-code").value;$("mfa-code").value="";if(!factorId||!/^\d{6}$/.test(code))throw Error();const challenge=data(await client.auth.mfa.challenge({factorId}));data(await client.auth.mfa.verify({factorId,challengeId:challenge.id,code}));await assess();});});
 $("password-setup").addEventListener("submit",e=>{e.preventDefault();void run(async()=>{if(!setup)throw Error();const password=$("new-password").value;$("new-password").value="";if(password.length<12)throw Error();await self("password-setup",{flow:setup});data(await client.auth.updateUser({password}));await logout();say("Password saved. Sign in with your new password.");});});
 $("recovery-open").addEventListener("click",()=>{$("recovery").hidden=!$("recovery").hidden;});
 $("recovery").addEventListener("submit",e=>{e.preventDefault();say("For account recovery, contact the Master Administrator. Self-service recovery is not enabled.");$("recovery").hidden=true;});
 // Both the public UI and provider-side CAPTCHA/signup configuration must be separately accepted.
 if(STAFF_ENROLLMENT_RELEASED&&STAFF_CAPTCHA_SITE_KEY){
 $("signup-open").hidden=false;$("signup-open").addEventListener("click",()=>{$("signup").hidden=false;if(widget!==null)return;const script=document.createElement("script");script.src="https://challenges.cloudflare.com/turnstile/v0/api.js?render=explicit";script.async=true;script.onload=()=>{widget=window.turnstile.render($("captcha"),{sitekey:STAFF_CAPTCHA_SITE_KEY,callback:t=>{captchaToken=t;},"expired-callback":()=>{captchaToken=null;},"error-callback":()=>{captchaToken=null;}});};document.head.append(script);});
 $("signup").addEventListener("submit",e=>{e.preventDefault();void run(async()=>{const password=$("signup-password").value;$("signup-password").value="";if(!captchaToken||password.length<12)throw Error();try{data(await client.auth.signUp({email:$("signup-email").value.trim(),password,options:{emailRedirectTo:RETURN,captchaToken}}));say("Check your email to verify the account. No staff access is granted until approval.");$("signup").hidden=true;}finally{captchaToken=null;window.turnstile?.reset(widget);}});});}
 // Fixed callback only, no arbitrary redirect or bearer tokens in URLs. Provider templates must be verified before release.
 async function start(){const url=new URL(location.href),fragment=new URLSearchParams(url.hash.slice(1)),token=fragment.get("token_hash"),type=fragment.get("type"),code=url.searchParams.get("code");if(url.search||url.hash)history.replaceState(null,"",location.pathname);
 if(token&&["invite","recovery","email","signup"].includes(type)&&token.length<=1024){data(await client.auth.verifyOtp({token_hash:token,type}));if(type==="invite"||type==="recovery"){await self("password-setup",{flow:type});clear();setup=type;$("staff-login").hidden=true;$("password-setup").hidden=false;$("logout").hidden=false;say("Choose your private password before accessing staff functions.");return;}}
 else if(code&&code.length<=1024){data(await client.auth.exchangeCodeForSession(code));await logout();say("Email verification completed. Sign in using your password. For recovery use the approved one-time recovery link.");return;}
 const r=data(await client.auth.getSession());if(r.session)await assess();}
 async function recheck(){
  if(!active)return;
  const n=epoch;
  try{
   const r=await self("status");
   if(n!==epoch)return;
   if(r.state!=="active"){clear();say("Staff access ended.");}
   else if(r.controlRevision!==controlRevision)await assess();
  }catch{if(n===epoch){clear();say("Staff access unavailable.");}}
 }
 setInterval(recheck,15000);
 document.addEventListener("visibilitychange",()=>{if(document.visibilityState==="visible")void recheck();});
 void run(start);
}
