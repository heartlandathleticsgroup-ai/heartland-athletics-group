// Testable server-only adapter. Use only behind a hosted verified-JWT function with origin restriction.
// The provider call cannot run before the caller's owner RPC atomically claims an invitation.
const ID=/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;
export async function deliverStaffInvitation({id,ownerRpc,inviteUser,makeId,releaseEnabled=false}){
 if(releaseEnabled!==true||!ID.test(id))throw Error("Invitations unavailable");
 const attempt=makeId();if(!ID.test(attempt))throw Error("Invalid attempt");
 const r=await ownerRpc("claim-invite-delivery",{id,attempt,confirm:true});const x=r?.record;
 if(r?.ok!==true||x?.id!==id||x?.delivery_attempt!==attempt||x?.delivery_state!=="claimed"||typeof x.email!=="string"||x.email.length>254)throw Error("Invitation unavailable");
 let state="uncertain";
 try{const result=await inviteUser(x.email);if(result?.ok===true)state="sent";}catch{}
 // Never retry after an unknown provider response. A claimed attempt remains blocked even if finish fails.
 // A provider acknowledgment alone is not proof of a persisted receipt.
 let recorded=false;
 try{const finish=await ownerRpc("finish-invite-delivery",{id,attempt,delivery_state:state,confirm:true});const receipt=finish?.record;recorded=finish?.ok===true&&receipt?.id===id&&receipt?.delivery_attempt===attempt&&receipt?.delivery_state===state;}catch{}
 // Unknown persistence is always uncertain; the claim is never automatically retried.
 return {ok:recorded,state:recorded?state:"uncertain",deliveryRecorded:recorded};
}
