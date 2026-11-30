// Offline, fixture-only Gmail MIME encoding. No transport or credentials.
import {Buffer} from "node:buffer";
import {oneClickHeaders,oneClickTokenFromBody,oneClickMode} from "./one-click-candidate.mjs";
const safeAddress=x=>typeof x==="string"&&x.length<=254&&/^[A-Za-z0-9.!#$%&'*+\/=?^_`{|}~-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}$/.test(x)&&!x.includes("..");
export function encodeCampaignMime(message,ticket){
 if(message?.fixtureOnly!==true||!safeAddress(message.destination)||typeof message.subject!=="string"||!message.subject.trim()||message.subject.length>150||/[\x00-\x1f\x7f\u0080-\u009f]/u.test(message.subject)||typeof message.body!=="string"||message.body.length>12000||/\x00/.test(message.body)||!/^[a-f0-9-]{36}$/.test(ticket))throw Error("Invalid fixture message");
 // Encode Unicode subject in folded RFC 2047 encoded words. Each word <= 68 bytes.
 const words=[];let chunk="";
 for(const char of message.subject){
  if(Buffer.byteLength(chunk+char,"utf8")>42){words.push(chunk);chunk="";}
  chunk+=char;
 }
 if(chunk)words.push(chunk);
 const subject=words.map(x=>"=?UTF-8?B?"+Buffer.from(x,"utf8").toString("base64")+"?=").join("\r\n ");
 const body=Buffer.from(message.body.replace(/\r\n|\r|\n/g,"\r\n"),"utf8").toString("base64").match(/.{1,76}/g).join("\r\n");
 const native=message.oneClickMode===undefined?[]:oneClickMode(message.oneClickMode)?oneClickHeaders(oneClickTokenFromBody(message.body)):(()=>{throw Error("Native unsubscribe disabled");})();
 const mime=["From: Heartland Athletics Group <no-reply@heartlandathleticsgroup.com>","Reply-To: info@heartlandathleticsgroup.com","To: "+message.destination,"Subject: "+subject,"Message-ID: <"+ticket+"@heartlandathleticsgroup.com>","MIME-Version: 1.0","Content-Type: text/plain; charset=UTF-8","Content-Transfer-Encoding: base64",...native,"",body,""].join("\r\n");
 return Buffer.from(mime,"utf8").toString("base64url");
}
