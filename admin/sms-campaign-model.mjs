// Planning only. No provider requests, work queue, recipient identifiers or dispatch.
import {smsSegments, SMS_PREFIX, SMS_SUFFIX} from "./campaign-preview.mjs";
import {validTarget} from "../subscribe/sport-contract.mjs";
export const caps = Object.freeze({
 dayMicros:5_000_000, monthMicros:150_000_000, reservedMicros:50_000,
 unitsPerRecipient:10, maxReviewUnits:3000
});
const integer=v=>Number.isSafeInteger(v)&&v>=0&&v<=100_000_000;
const date=v=>typeof v==="string"&&/^\d{4}-\d\d-\d\dT.*(Z|[+-]\d\d:\d\d)$/.test(v)&&Number.isFinite(Date.parse(v));
const fail=()=>{throw Error("Campaign snapshot unavailable.");};
export function renderAlert(value){
 if(typeof value!=="string"||/[\u0000-\u0008\u000e-\u001f\u007f]|\p{Surrogate}/u.test(value))throw Error("Remove unsupported characters.");
 // Match database btrim characters, including CR/LF. Do not silently strip NBSP.
 const body=value.replace(/^[\x09-\x0d ]+|[\x09-\x0d ]+$/g,"");
 if(!body.trim())throw Error("Enter an alert.");
 const message=SMS_PREFIX+body+SMS_SUFFIX;
 const bytes=new TextEncoder().encode(message).length;
 const sms=smsSegments(message);
 if(bytes>650||sms.segments>caps.unitsPerRecipient)throw Error("Shorten the alert. The complete text must fit 650 UTF-8 bytes and 10 segments.");
 return {message,body,bytes,...sms};
}
export function targetsFor(rules,codes){
 if(!Array.isArray(rules)||!rules.length||rules.length>30)throw Error("Choose at least one audience.");
 const targets=rules.map(({sport,update})=>{
  if(!validTarget({channel:"sms",sport,update},codes))throw Error("Invalid SMS audience.");
  return {sport,update};
 });
 if(new Set(targets.map(t=>JSON.stringify(t))).size!==targets.length)throw Error("Duplicate audience.");
 return targets;
}
export function readSnapshot(v,at=null,now=Date.now()){
 if(v?.ok!==true||v.sendAuthorized!==false||!date(v.at)||
    (at!==null?Date.parse(v.at)!==Date.parse(at):Math.abs(Date.parse(v.at)-now)>120000)||
    ![v.matched,v.confirmed,v.inWindow,v.usedDay,v.usedMonth,v.remaining].every(integer)||
    v.inWindow>v.confirmed||v.confirmed>v.matched||v.usedDay>v.usedMonth||
    !Array.isArray(v.history)||v.history.length>10)fail();
 const history=v.history.map(r=>{
  if(!r||!date(r.at)||![r.delivered,r.attention,r.awaiting,r.total].every(integer)||
     r.total<1||r.delivered+r.attention+r.awaiting>r.total)fail();
  return {at:r.at,total:r.total,delivered:r.delivered,attention:r.attention,awaiting:r.awaiting};
 });
 return {matched:v.matched,confirmed:v.confirmed,inWindow:v.inWindow,at:v.at,usedDay:v.usedDay,
  usedMonth:v.usedMonth,remaining:v.remaining,history};
}
export function budget({inWindow,usedDay,usedMonth,remaining},segments){
 if(![inWindow,usedDay,usedMonth,remaining,segments].every(integer)||usedDay>usedMonth||
    segments<1||segments>caps.unitsPerRecipient)fail();
 const reservedUnits=inWindow*caps.unitsPerRecipient;
 const dayLeft=Math.max(0,Math.floor(caps.dayMicros/caps.reservedMicros)-usedDay);
 const monthLeft=Math.max(0,Math.floor(caps.monthMicros/caps.reservedMicros)-usedMonth);
 const plannedLimit=Math.min(dayLeft,monthLeft,caps.maxReviewUnits);
 return {segments:segments*inWindow,projectedMicros:segments*inWindow*caps.reservedMicros,
  reservedUnits,reservedMicros:reservedUnits*caps.reservedMicros,dayLeft,monthLeft,
  plannedCapacity:Math.floor(plannedLimit/caps.unitsPerRecipient),
  configuredCapacity:Math.floor(Math.min(remaining,plannedLimit)/caps.unitsPerRecipient),
  withinPlan:inWindow>0&&reservedUnits<=plannedLimit,sendAuthorized:false};
}
