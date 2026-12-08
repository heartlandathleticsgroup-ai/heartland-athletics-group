// Locked deployment entrypoint composition; no environment read or network on default path.
// Future source-level approval must separately replace isolated constructors with reviewed hosted ones.
import {createSmsBackendFixture} from "./webhook-candidate.mjs";
import {createIsolatedRoleQuery} from "./role-query-candidate.mjs";
export const SMS_HOSTED_ENTRYPOINT_UNLOCKED=false;
const locked=()=>new Response(null,{status:503,headers:{"Cache-Control":"no-store","X-Content-Type-Options":"nosniff"}});
export function createLockedHostedHandler(lane){
 if(!["inbound","receipts"].includes(lane))throw Error("Invalid webhook lane");
 return async _request=>locked();
}
// Compose the actual signature and restricted-role boundaries using isolated injected transactions.
export function createIntegratedWebhookFixture({mode,lane,config,inboundTransaction,receiptTransaction}){
 if(mode!=="isolated-acceptance"||!["inbound","receipts"].includes(lane)||typeof inboundTransaction!=="function"||typeof receiptTransaction!=="function"||inboundTransaction===receiptTransaction)throw Error("Hosted runtime locked");
 const inboundQuery=createIsolatedRoleQuery({mode,lane:"inbound",transaction:inboundTransaction});
 const receiptQuery=createIsolatedRoleQuery({mode,lane:"receipts",transaction:receiptTransaction});
 const h=createSmsBackendFixture({...config,mode,inboundQuery,receiptQuery});
 return lane==="inbound"?h.inbound:h.status;
}
