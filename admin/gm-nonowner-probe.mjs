// Draft-only fixed nonowner probe. Receives an already authenticated native client.
// No sign-in, password, token extraction, account creation, mutation, or raw response output.
const EVENT="20270000-0000-4000-8000-000000000001";
const UUID=/^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$/i;
const checks=[
 ["documentSnapshot","hag_admin_gm_documents",{p_action:"snapshot",p_event:EVENT,p_data:{}}],
 ["staffOwnerSnapshot","hag_staff_owner",{p_action:"snapshot",p_data:{}}],
 ["taxReadiness","hag_admin_gm_tax_test",{p_action:"readiness",p_data:{}}]
];
export async function probeNonowner({client,approvedTestId,expectedMasterId}){
 if(!UUID.test(approvedTestId??"")||!UUID.test(expectedMasterId??"")||approvedTestId.toLowerCase()===expectedMasterId.toLowerCase())throw Error("Distinct approved identity required");
 const assertIdentity=async()=>{const r=await client.auth.getUser();if(r.error||r.data?.user?.id!==approvedTestId||r.data?.user?.is_anonymous!==false||!r.data?.user?.email_confirmed_at)throw Error("Verified test identity required");};
 await assertIdentity();const result={ok:true,identityVerified:true};
 for(const [label,name,args] of checks){await assertIdentity();try{const r=await client.rpc(name,args);result[label]=r.error?.code==="42501"?"denied":r.error?"unverified":"unexpected-access";}catch{result[label]="unverified";}if(result[label]!=="denied"){result.ok=false;break;}}
 await assertIdentity();return result;
}
