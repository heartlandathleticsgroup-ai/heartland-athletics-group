// Separate temporary diagnostic entrypoint candidate. Never included in
// existing Gmail/control/worker/subscription/Twilio deployment packages.
import postgres from "npm:postgres@3.4.9";
import {createDiagnosticFixture,disabledDiagnostic} from "./core.mjs";
export const DISPATCH_DIAGNOSTIC_UNLOCKED=false;
// A future owner-approved temporary release may embed a bounded validity
// window and SHA-256 digest of a privately held random challenge. Not its value.
const APPROVAL=null;
export function createHostedDispatchDiagnostic(){
 if(!DISPATCH_DIAGNOSTIC_UNLOCKED||!APPROVAL)return disabledDiagnostic;
 return createDiagnosticFixture({mode:"isolated-acceptance",approval:APPROVAL,read:name=>Deno.env.get(name),postgres});
}
if(import.meta.main)Deno.serve(createHostedDispatchDiagnostic());
