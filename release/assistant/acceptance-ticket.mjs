// Owner-only public-path acceptance tickets. No account identifier, JWT, or raw prompt.
export const ACCEPT_UNTIL=Date.parse("2026-12-03T03:00:00Z");
const cases=Object.freeze({
 "registration-fees":Object.freeze({primary:"macker-national",optional:["macker-registration"]}),
 "club-costs":Object.freeze({primary:"enforcers-availability",optional:["enforcers"]}),
 "sponsor-facility":Object.freeze({primary:"facilities",optional:["sponsorship"]})
});
const hex=/^[a-f0-9]{64}$/;
const encoder=new TextEncoder();
const bytesToHex=a=>Array.from(new Uint8Array(a),x=>x.toString(16).padStart(2,"0")).join("");
export const challengeDigest=async token=>bytesToHex(await crypto.subtle.digest("SHA-256",encoder.encode(token)));
const key=async secret=>crypto.subtle.importKey("raw",encoder.encode(secret),{name:"HMAC",hash:"SHA-256"},false,["sign","verify"]);
const secretOK=s=>typeof s==="string"&&s.length>=40&&s.length<=256;
export async function issueAcceptanceTicket({caseId,digest,secret,now=Date.now()}){
 if(!Object.hasOwn(cases,caseId)||!hex.test(digest||"")||!secretOK(secret)||now>=ACCEPT_UNTIL)return null;
 const expires=Math.min(now+90000,ACCEPT_UNTIL);
 const body=[caseId,digest,String(expires)].join(".");
 const signature=bytesToHex(await crypto.subtle.sign("HMAC",await key(secret),encoder.encode("hag-public-acceptance-v1."+body)));
 return body+"."+signature;
}
export async function verifyAcceptanceTicket({ticket,digest,primary,optional,secret,now=Date.now()}){
 if(typeof ticket!=="string"||ticket.length>256||!secretOK(secret)||now>=ACCEPT_UNTIL)return false;
 const parts=ticket.split(".");if(parts.length!==4)return false;
 const [id,bound,exp,sig]=parts;const expires=Number(exp);
 if(!Object.hasOwn(cases,id)||!hex.test(bound)||!hex.test(sig)||digest!==bound||!Number.isSafeInteger(expires)||expires<=now||expires>Math.min(now+90000,ACCEPT_UNTIL)||cases[id].primary!==primary||JSON.stringify(cases[id].optional)!==JSON.stringify(optional))return false;
 return crypto.subtle.verify("HMAC",await key(secret),Uint8Array.from(sig.match(/../g),x=>parseInt(x,16)),encoder.encode("hag-public-acceptance-v1."+parts.slice(0,3).join(".")));
}
