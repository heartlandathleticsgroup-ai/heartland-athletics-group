import assert from "node:assert/strict";
import {deliverStaffInvitation} from "../release/staff-invite-handler.mjs";
const id="11111111-1111-4111-8111-111111111111",attempt="22222222-2222-4222-8222-222222222222";
function fixture({finish="match",provider="ok"}={}){
 let claimed=false,providerCalls=0,finishCalls=0;
 const ownerRpc=async(action,p)=>{
  if(action==="claim-invite-delivery"){if(claimed)throw Error("already claimed");claimed=true;return {ok:true,record:{id,delivery_attempt:attempt,delivery_state:"claimed",email:"synthetic@example.invalid"}};}
  assert.equal(action,"finish-invite-delivery");finishCalls++;
  if(finish==="throw")throw Error("synthetic persistence failure");
  if(finish==="missing")return {ok:true};
  if(finish==="wrong")return {ok:true,record:{id,delivery_attempt:id,delivery_state:p.delivery_state}};
  if(finish==="wrong-state")return {ok:true,record:{id,delivery_attempt:attempt,delivery_state:p.delivery_state==="sent"?"uncertain":"sent"}};
  return {ok:true,record:{id,delivery_attempt:attempt,delivery_state:p.delivery_state}};
 };
 const args={id,ownerRpc,inviteUser:async()=>{providerCalls++;if(provider==="throw")throw Error("unknown provider outcome");return {ok:provider==="ok"};},makeId:()=>attempt,releaseEnabled:true};
 return {args,counts:()=>({providerCalls,finishCalls})};
}
for(const finish of ["throw","missing","wrong","wrong-state"]){
 const f=fixture({finish});assert.deepEqual(await deliverStaffInvitation(f.args),{ok:false,state:"uncertain",deliveryRecorded:false});await assert.rejects(deliverStaffInvitation(f.args));assert.deepEqual(f.counts(),{providerCalls:1,finishCalls:1});
}
for(const provider of ["throw","reject"]){
 const f=fixture({provider});assert.deepEqual(await deliverStaffInvitation(f.args),{ok:true,state:"uncertain",deliveryRecorded:true});await assert.rejects(deliverStaffInvitation(f.args));assert.deepEqual(f.counts(),{providerCalls:1,finishCalls:1});
}
const f=fixture();assert.deepEqual(await deliverStaffInvitation(f.args),{ok:true,state:"sent",deliveryRecorded:true});await assert.rejects(deliverStaffInvitation(f.args));assert.deepEqual(f.counts(),{providerCalls:1,finishCalls:1});
console.log("PASS: invitation delivery receipt correlation, unknown-result containment and no retry (seven synthetic scenarios)");
