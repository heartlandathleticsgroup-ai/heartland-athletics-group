# Owner-authorized email continuity renewal — December 1, 2026 (Central)

Supersedes the initial December 8, 2026 17:00 UTC usage cutoff documented in prior release records. New bounded authorization cutoff: **2027-12-01T17:00:00Z (December 1, 2027, 11:00 a.m. Central)**. Owner requested uninterrupted email availability. This is a one-year authorization, not a guarantee of provider uptime, future Free-plan usage or automatic renewal. No paid service, extension installation, backup, or credential change authorized.

## Verified hosted production state
- hag-gmail-worker v22 and hag-subscriptions v20: exact existing packages except the `EMAIL_USAGE_UNTIL` literal; application-level authentication and existing gateway verification settings unchanged. Frozen existing postgres 3.4.9 lock retained.
- hag-campaign-email v19 remains unchanged, JWT verification enabled.
- Four existing database functions updated by literal date replacement only; ownership, grants and SECURITY DEFINER/invoker attributes read back unchanged. No other database function containing the old date remained.
- Both narrowly scoped campaign roles retain their existing LOGIN privilege, with VALID UNTIL extended to the new cutoff. Same generation 1 sender review, Gmail send-only scope and approved postal footer; only review expiry changed.
- Both native jobs remain active and successful, campaign readiness true, welcome readiness true, existing 80/day and 2400/month shared sending limits. SMS remains disabled. Zero pending campaign deliveries; two prior accepted records unchanged at renewal.
- No new campaign authorized or test email deliberately sent. No recipient information or credentials collected. Standard unsubscribe, preferences, consent checks, quota, emergency shutdown and per-request proof expirations unchanged.
- Existing hourly H.A.G. Security Watch updated with current live baseline and warning thresholds at 60, 30, 14, 7, 3 and 1 days before expiry; read-only. No automatic renewal or spending. Actual hosted plan usage/billing dashboard not independently checked by this connector.

## Redeployment safeguard
Historical release files retain their original context. Do not redeploy a historical email-only package with the December 8, 2026 cutoff. Preserve the current effective date across BOTH hosted email-only entry modules, all four SQL functions, both restricted roles and sender-review expiration. Check current readiness, sender generation/scope and quotas first. Review plan usage before future renewal. The following are exact readbacks of the affected hosted sources, not a new activation migration; do not execute the SQL or replace a package solely because it is recorded here. No actual passwords, tokens or proofs are included.

### Shared hosted entry module: email-only-release.mjs

```js
// Scoped email-only activation package, not the Gmail connection/control entry.
// Existing global HAG_* release flags stay false for the connection-only
// handler; this entry is deployed to the two email endpoints only.
// Initial approved usage lease (UTC), based on December 1 Free-plan evidence.
// Expiration blocks new enrollment, link issuance and provider sends, but
// preserves existing standard unsubscribe and preference redemption.
import {createReleaseRuntime} from "./runtime/runtime.mjs";
export const EMAIL_USAGE_UNTIL="2027-12-01T17:00:00Z";
export const deliveryWindow=(now=Date.now())=>Number.isFinite(now)&&now<Date.parse(EMAIL_USAGE_UNTIL);
const api="https://unrqbfngcgvqnytxbtgj.supabase.co";
const unavailable=()=>new Response('{"ok":false,"disabled":true}',{status:503,headers:{"Content-Type":"application/json","Cache-Control":"no-store","Referrer-Policy":"no-referrer"}});
export function emailReleaseConfig(read,now=Date.now){
 const key=n=>({key:read(n),version:read(n+"_VERSION")});
 const optional=n=>read(n)||read(n+"_VERSION")?key(n):null;
 if(["HAG_GMAIL_SEND_ENABLED","HAG_PREFERENCES_ENABLED","HAG_SPORT_PREFERENCES_ENABLED"].some(n=>read(n)!=="false")||read("HAG_GMAIL_RUNTIME_STATE")!=="approved-runtime"||read("HAG_GMAIL_OAUTH_ENABLED")!=="true")throw Error("Existing connection control configuration must be preserved");
 return {runtime:"approved-runtime",oauth:true,send:true,preferences:true,sportPreferences:true,deliveryWindow:()=>deliveryWindow(now()),controlDb:read("HAG_GMAIL_CONTROL_DATABASE_URL"),dispatchDb:read("HAG_GMAIL_DISPATCH_DATABASE_URL"),gatewayDb:read("HAG_SUBSCRIPTION_DATABASE_URL"),ca:read("HAG_DATABASE_CA_PEM"),clientId:read("HAG_GMAIL_CLIENT_ID"),clientSecret:read("HAG_GMAIL_CLIENT_SECRET"),postalFooter:read("HAG_PRIVATE_POSTAL_FOOTER"),publishableKey:read("HAG_PROJECT_PUBLISHABLE_KEY"),workerKey:read("HAG_GMAIL_WORKER_KEY"),vault:key("HAG_GMAIL_VAULT_KEY"),nextVault:optional("HAG_GMAIL_NEXT_VAULT_KEY"),outbox:key("HAG_EMAIL_OUTBOX_KEY"),priorOutbox:optional("HAG_EMAIL_PRIOR_OUTBOX_KEY")};
}
export function createEmailRelease({kind,postgres,read,fetcher,now=Date.now}){
 if(!["worker","preferences"].includes(kind))throw Error("Email-only endpoint required");
 const slug=kind==="worker"?"hag-gmail-worker":"hag-subscriptions",short="/"+slug,long="/functions/v1/"+slug;
 let runtime;
 return async req=>{
  try{
   const u=new URL(req.url),p=u.pathname,canonical=p===short||kind==="preferences"&&p===short+"/unsubscribe"?"/functions/v1"+p:p===long||kind==="preferences"&&p===long+"/unsubscribe"?p:null;
   if(!canonical||u.search)return unavailable();
   if(req.method==="GET"||kind==="worker"&&req.method==="POST"&&!["x-hag-timestamp","x-hag-nonce","x-hag-signature","x-hag-native-nonce","x-hag-native-proof"].some(n=>req.headers.has(n)))return unavailable();
   if(!runtime)runtime=createReleaseRuntime({config:{...emailReleaseConfig(read,now),nativeWake:kind==="worker",requireNativeScheduler:kind==="preferences"},postgres,fetcher,now});
   const init={method:req.method,headers:req.headers};if(req.body&&req.method!=="GET"&&req.method!=="HEAD"){init.body=req.body;init.duplex="half";}
   return await runtime[kind](new Request(api+canonical,init));
  }catch{return unavailable();}
 };
}

```

### Current hosted cutoff function definitions

```sql
CREATE OR REPLACE FUNCTION hag_private.email_campaign_admin_readiness()
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
 select jsonb_build_object(
 'ready',coalesce(g.enabled,false) and hag_private.campaign_channel_ready('email') is true and hag_private.gmail_native_ready() is true
 and coalesce(s.approved and s.expires_at>statement_timestamp() and s.reviewed_scope='https://www.googleapis.com/auth/gmail.send' and s.generation=c.generation and c.enabled and c.credential is not null,false)
 and (select count(*)=2 from pg_catalog.pg_roles where rolname in ('hag_campaign_email_login','hag_campaign_broker_login') and rolcanlogin and not (rolsuper or rolbypassrls or rolcreaterole or rolcreatedb or rolinherit or rolreplication) and (rolvaliduntil is null or rolvaliduntil>statement_timestamp()))
 and exists(select 1 from cron.job where jobname='hag-email-campaign-native' and active and command='select hag_private.email_campaign_native_tick();')
 and exists(select 1 from hag_private.email_campaign_native_wake w where w.singleton and hag_private.email_campaign_gateway_jwt_valid(w.gateway_anon_jwt))
 and statement_timestamp()<'2027-12-01T17:00:00Z'::timestamptz,
 'releaseEnabled',coalesce(g.enabled,false),
 'channelEnabled',coalesce(k.enabled,false),
 'dailyLimit',least(coalesce(k.daily_units,0),coalesce(l.daily,0)),
 'monthlyLimit',least(coalesce(k.monthly_units,0),coalesce(l.monthly,0)),
 'expiresAt',case when s.approved then least(s.expires_at,'2027-12-01T17:00:00Z'::timestamptz) else null end)
 from hag_private.email_campaign_execution_gate g
 left join hag_private.campaign_channel_gate k on k.channel='email'
 left join hag_private.subscription_email_limits l on l.singleton
 left join hag_private.campaign_email_sender_review s on s.singleton
 left join hag_private.gmail_connection c on c.singleton
 where g.singleton
$function$;

CREATE OR REPLACE FUNCTION hag_private.gmail_native_ready()
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
 select coalesce((select enabled and last_status in (200,409) and last_completed_at>statement_timestamp()-interval '3 minutes' and last_completed_at<=statement_timestamp() from hag_private.gmail_native_schedule where singleton),false)
 and statement_timestamp()<'2027-12-01T17:00:00Z'::timestamptz
 and exists(select 1 from hag_private.gmail_scheduler_state where singleton and enabled)
 and exists(select 1 from hag_private.gmail_connection where singleton and enabled and credential is not null)
$function$;

CREATE OR REPLACE FUNCTION hag_private.gmail_native_redeem(p_nonce uuid, p_proof text)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
 if p_nonce is null or p_proof is null or p_proof !~ '^[a-f0-9]{64}$' then return false;end if;
 update hag_private.gmail_native_schedule set proof_hash=null,last_verified_at=clock_timestamp(),verification_count=verification_count+1
 where singleton and enabled and nonce=p_nonce and expires_at>clock_timestamp() and proof_hash=extensions.digest(p_proof,'sha256')
 and clock_timestamp()<'2027-12-01T17:00:00Z'::timestamptz
 and exists(select 1 from hag_private.gmail_scheduler_state where singleton and enabled);
 return found;
end $function$;

CREATE OR REPLACE FUNCTION hag_private.gmail_native_tick()
 RETURNS text
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare s hag_private.gmail_native_schedule; n uuid; proof text; t timestamptz:=clock_timestamp(); rid bigint;
begin
 select * into s from hag_private.gmail_native_schedule where singleton for update skip locked;
 if not found or not s.enabled or t>='2027-12-01T17:00:00Z'::timestamptz then return 'disabled';end if;
 if not exists(select 1 from hag_private.gmail_scheduler_state where singleton and enabled)
 or not exists(select 1 from hag_private.gmail_connection where singleton and enabled and credential is not null) then return 'disabled';end if;
 if s.last_issued_at>t-interval '55 seconds' then return 'throttled';end if;
 n:=gen_random_uuid();proof:=encode(extensions.gen_random_bytes(32),'hex');
 update hag_private.gmail_native_schedule set nonce=n,proof_hash=extensions.digest(proof,'sha256'),expires_at=t+interval '45 seconds',last_issued_at=t,tick_count=tick_count+1 where singleton;
 select net.http_post(url:='https://unrqbfngcgvqnytxbtgj.supabase.co/functions/v1/hag-gmail-worker',body:='{}'::jsonb,
 headers:=jsonb_build_object('Content-Type','application/json','x-hag-native-nonce',n::text,'x-hag-native-proof',proof),timeout_milliseconds:=15000) into rid;
 if rid is null or rid<=0 then raise exception 'Native scheduler request unavailable';end if;
 update hag_private.gmail_native_schedule set request_id=rid where singleton;
 return 'enqueued';
end $function$;
```
