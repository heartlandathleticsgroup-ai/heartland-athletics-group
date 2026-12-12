import {createClient} from "npm:@supabase/supabase-js@2.119.2";
import {deliverStaffInvitation} from "./staff-invite-handler.mjs";
const ORIGIN="https://www.heartlandathleticsgroup.com",REDIRECT=ORIGIN+"/admin/staff/";
const headers={"Access-Control-Allow-Origin":ORIGIN,"Access-Control-Allow-Headers":"authorization,apikey,content-type,x-client-info","Access-Control-Allow-Methods":"POST,OPTIONS","Cache-Control":"no-store","Content-Type":"application/json","Vary":"Origin"};
const reply=(status:number,value:unknown)=>new Response(JSON.stringify(value),{status,headers});
Deno.serve(async req=>{
 if(req.headers.get("origin")!==ORIGIN)return reply(403,{ok:false});
 if(req.method==="OPTIONS")return new Response(null,{status:204,headers});
 if(req.method!=="POST"||Deno.env.get("HAG_STAFF_INVITATIONS_RELEASED")!=="true")return reply(503,{ok:false});
 const bearer=req.headers.get("authorization")??"";if(!/^Bearer [A-Za-z0-9_.-]+$/.test(bearer)||bearer.length>8192)return reply(403,{ok:false});
 try{
  const raw=await req.text();if(raw.length>256)return reply(400,{ok:false});const p=JSON.parse(raw);if(!p||Object.keys(p).join(",")!=="id")return reply(400,{ok:false});
  const url=Deno.env.get("SUPABASE_URL"),anon=Deno.env.get("SUPABASE_ANON_KEY"),service=Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");if(!url||!anon||!service)return reply(503,{ok:false});
  const caller=createClient(url,anon,{global:{headers:{Authorization:bearer}},auth:{persistSession:false,autoRefreshToken:false}});
  const ownerRpc=async(action:string,data:unknown)=>{const r=await caller.rpc("hag_staff_owner",{p_action:action,p_data:data});if(r.error)throw Error("Unavailable");return r.data;};
  // Create privileged client only once the adapter has claimed a specific reservation under real owner proof.
  const inviteUser=async(email:string)=>{const admin=createClient(url,service,{auth:{persistSession:false,autoRefreshToken:false}});const r=await admin.auth.admin.inviteUserByEmail(email,{redirectTo:REDIRECT});return {ok:!r.error};};
  return reply(200,await deliverStaffInvitation({id:p.id,ownerRpc,inviteUser,makeId:()=>crypto.randomUUID(),releaseEnabled:true}));
 }catch{return reply(403,{ok:false});}
});
