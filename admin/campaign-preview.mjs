// Read-only campaign planning. No sending, network calls or persistence of rates.
const GSM=new Set("@£$¥èéùìòÇ\nØø\rÅåΔ_ΦΓΛΩΠΨΣΘΞÆæßÉ !\"#¤%&'()*+,-./0123456789:;<=>?¡ABCDEFGHIJKLMNOPQRSTUVWXYZÄÖÑÜ§¿abcdefghijklmnopqrstuvwxyzäöñüà"), EXT=new Set("\f^{}\\[~]|€");
export const SMS_PREFIX="Heartland Athletics Group: ";
export const SMS_SUFFIX=" Reply STOP to opt out. HELP for help.";
export const BASE_RATE="0.0083";
export function smsPreview(body){
 if(typeof body!=="string"||!body.trim()||body.length>10000)throw Error("Enter announcement text.");
 return SMS_PREFIX+body.trim()+SMS_SUFFIX;
}
export function emailPreview(subject,body){
 if(typeof subject!=="string"||!subject.trim()||subject.length>150||/[\x00-\x1f\x7f]/.test(subject)||typeof body!=="string"||!body.trim()||body.length>10000)throw Error("Enter subject and announcement.");
 return {from:"no-reply@heartlandathleticsgroup.com",subject:subject.trim(),body:body.trim()+"\n\nHeartland Athletics Group\n[Verified business mailing address]\n[Manage preferences] | [Unsubscribe]",previewOnly:true};
}
// US/Canada toll-free SMS: 160/70 single, 152/66 multipart. No Smart Encoding
// substitutions assumed. Count extension escapes and UTF-16 surrogate pairs without
// splitting a character across segments. Provider encoding and billing may differ.
export function smsSegments(message){
 if(typeof message!=="string"||!message.length||message.length>20000)throw Error("Invalid SMS text");
 const chars=Array.from(message);
 const gsm=chars.every(c=>GSM.has(c)||EXT.has(c));
 const units=chars.map(c=>gsm?(EXT.has(c)?2:1):c.length);
 const total=units.reduce((a,b)=>a+b,0),single=gsm?160:70,multi=gsm?152:66;
 let segments=1,used=0;
 if(total>single){for(const n of units){if(used+n>multi){segments++;used=0;}used+=n;}}
 return {encoding:gsm?"GSM-7":"Unicode (UTF-16 units)",units:total,segments,limit:total>single?multi:single};
}
// Parse exact USD rates to integer millionths; no negative or implicit zero.
export function rateMicros(value){
 if(typeof value!=="string"||!/^\d{1,2}(?:\.\d{1,6})?$/.test(value.trim()))throw Error("Enter a valid per-segment rate.");
 const [whole,fraction=""]=value.trim().split(".");
 return Number(whole)*1000000+Number(fraction.padEnd(6,"0"));
}
export function campaignEstimate({message,recipients,baseRate=BASE_RATE,carrierRate=""}){
 if(!Number.isSafeInteger(recipients)||recipients<0||recipients>1000000)throw Error("Invalid audience count.");
 const sms=smsSegments(message),totalSegments=recipients*sms.segments;
 const base=rateMicros(baseRate),carrier=carrierRate.trim()===""?null:rateMicros(carrierRate);
 const baseMicros=totalSegments*base,totalMicros=carrier===null?null:totalSegments*(base+carrier);
 if(!Number.isSafeInteger(baseMicros)||totalMicros!==null&&!Number.isSafeInteger(totalMicros))throw Error("Estimate outside supported range.");
 return {...sms,recipients,totalSegments,baseMicros,totalMicros,carrierIncluded:carrier!==null};
}
export function dollars(micros){
 if(!Number.isSafeInteger(micros)||micros<0)throw Error("Invalid amount");
 return new Intl.NumberFormat("en-US",{style:"currency",currency:"USD"}).format(micros/1000000);
}
