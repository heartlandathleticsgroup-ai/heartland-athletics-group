import {STAFF_ACCESS_RELEASED} from "../staff-access-release.mjs?v=1";
import {mountStaffWorkspace} from "../staff-access.mjs?v=1";
const $=id=>document.getElementById(id),say=s=>{$("status").textContent=s;};
const BASE="https://unrqbfngcgvqnytxbtgj.supabase.co",KEY="sb_publishable_JeTzqF2gS0-pEHLs3VLOmg_GmK22bon";
if(STAFF_ACCESS_RELEASED&&window.isSecureContext&&window.supabase?.createClient){
 const client=window.supabase.createClient(BASE,KEY,{auth:{flowType:"pkce",detectSessionInUrl:false,storage:sessionStorage,storageKey:"hag-delegated-staff-v1",persistSession:true,autoRefreshToken:true}});
 let active=false,workspace=null,epoch=0;
 const data=r=>{if(r.error)throw Error("Request unavailable");return r.data;};
 const self=(action,p_data={})=>client.rpc("hag_staff_self",{p_action:action,p_data}).then(data);
 const clear=()=>{epoch++;active=false;workspace?.clear();workspace=null;$("staff-workspace").replaceChildren();$("staff-workspace").hidden=true;};
 const logout=async()=>{clear();try{await client.auth.signOut({scope:"local"});}catch{}$("logout").hidden=true;$("staff-login").hidden=false;say("Signed out.");};
 async function assess(){clear();const n=epoch;try{const r=await self("status");if(n!==epoch)return;$("logout").hidden=false;$("staff-login").hidden=true;
 if(r.state==="active"){active=true;$("staff-workspace").hidden=false;workspace=mountStaffWorkspace($("staff-workspace"),{allowed:()=>active,rpc:args=>client.rpc("hag_staff_workspace",args).then(data)});say("Assigned staff access verified.");}
 else if(r.state==="request"){const host=$("staff-workspace");host.hidden=false;const input=document.createElement("input");input.placeholder="Your name";input.setAttribute("aria-label","Display name");const b=document.createElement("button");b.textContent="Request staff access";b.type="button";b.addEventListener("click",async()=>{try{await self("request",{display_name:input.value});await assess();}catch{say("Request refused or unavailable.");}});host.append(input,b);say("Verified account — request Master Administrator approval.");}
 else if(r.state==="mfa"){say("Authenticator verification required. Staff MFA enrollment integration is not yet released.");}
 else say("Staff access: "+r.state+". Contact the Master Administrator.");}catch{if(n===epoch){say("Staff access unavailable.");$("staff-login").hidden=false;}}}
 $("staff-login").hidden=false;$("signin").addEventListener("submit",async e=>{e.preventDefault();const password=$("password").value;$("password").value="";try{data(await client.auth.signInWithPassword({email:$("email").value.trim(),password}));await assess();}catch{say("Sign-in unavailable.");}});$("logout").addEventListener("click",()=>void logout());
 // Refresh server-side authorization without retaining private records on denial.
 setInterval(async()=>{if(!active)return;try{if((await self("status")).state!=="active"){clear();say("Staff access ended.");}}catch{clear();say("Staff access unavailable.");}},15000);
 client.auth.getSession().then(r=>{if(r.data?.session)void assess();});
}
