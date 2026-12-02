import {createRelay} from "./relay-core.mjs";
// The owner approved a free-plan synthetic pilot. Never expose this credential to clients.
const RELEASE_ENABLED=true;
const FREE_PLAN_VERIFIED=true;
const pilotSecret=Deno.env.get("HAG_AI_PILOT_SECRET");
const publishableKey=Deno.env.get("SUPABASE_ANON_KEY");
Deno.serve(createRelay({enabled:RELEASE_ENABLED,freePlanVerified:FREE_PLAN_VERIFIED,pilotSecret,publishableKey}));
