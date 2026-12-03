import assert from "node:assert/strict";
import {createProductionProtocol} from "../release/gmail/runtime/protocol.mjs";
const id="00000000-0000-4000-8000-000000000001",destination="subscriber@example.com",manage="a".repeat(64),unsubscribe="b".repeat(64),postalFooter="Fixture & Sons, Example, IL 00000";
let sends=0;
const protocol=createProductionProtocol({mode:"release-candidate",clientId:"fixture.apps.googleusercontent.com",clientSecret:"fixture-secret",postalFooter,network:{oauth:true,send:true},fetchFixture:async(url)=>{assert.equal(url,"https://gmail.googleapis.com/gmail/v1/users/me/messages/send");sends++;return new Response('{"id":"fixture-success"}',{status:200,headers:{"Content-Type":"application/json"}})}});
const payload=protocol.render({id,destination,purpose:"welcome",token:manage+":"+unsubscribe}),raw=Buffer.from(payload.raw,"base64url").toString(),b="hag-welcome-"+id;
assert.match(raw,/Date: [^\r\n]+ \+0000\r\n/);assert.match(raw,/Content-Type: multipart\/alternative/);
const parts=raw.split("--"+b);assert.equal(parts.length,4);
function decode(p){const content=p.split("\r\n\r\n")[1].trim();assert.ok(content.split("\r\n").every(x=>x.length<=76));return Buffer.from(content,"base64").toString();}
assert.match(parts[1],/Content-Type: text\/plain/);assert.match(parts[2],/Content-Type: text\/html/);
const plain=decode(parts[1]),html=decode(parts[2]);
for(const s of [plain,html]){assert.ok(s.includes("No additional confirmation is required"));assert.ok(s.includes("/preferences/#manage:"+manage));assert.ok(s.includes("/preferences/#unsubscribe:"+unsubscribe));assert.ok(s.includes("Compete. Develop. Inspire."));assert.ok(s.includes("info@heartlandathleticsgroup.com"));}
assert.ok(plain.includes(postalFooter));assert.ok(html.includes("Fixture &amp; Sons"));assert.match(html,/src="https:\/\/heartlandathleticsgroup\.com\/assets\/assets\/hag-logo\.png"/);assert.match(html,/>Manage Preferences<\/a>/);assert.match(html,/>Unsubscribe<\/a>/);assert.doesNotMatch(html,/<script|<iframe|<form|https:\/\/(?!heartlandathleticsgroup\.com)/i);
const send=p=>protocol.request({url:"https://gmail.googleapis.com/gmail/v1/users/me/messages/send",method:"POST",headers:{Authorization:"Bearer fixture-access"},body:JSON.stringify(p)});
assert.equal((await send(payload)).status,200);assert.equal(sends,1);
for(const bad of [raw.replace("Reply-To: info@","Reply-To: attacker@"),raw.replace("Content-Type: text/html","Content-Type: text/calendar"),raw.replace("Date: ","X-Date: "),raw+"unexpected",raw.replace(/(Content-Type: text\/html; charset=UTF-8\r\nContent-Transfer-Encoding: base64\r\n\r\n)[A-Za-z0-9+/]/,"$1Z")])await assert.rejects(send({raw:Buffer.from(bad).toString("base64url")}));
assert.equal(sends,1);
for(const purpose of ["manage","unsubscribe"]){const p=protocol.render({id,destination,purpose,token:manage});assert.match(Buffer.from(p.raw,"base64url").toString(),/Content-Type: text\/plain; charset=UTF-8; format=flowed/);assert.equal((await send(p)).status,200);}
assert.throws(()=>protocol.render({id,destination:"bad\r\n@example.com",purpose:"welcome",token:manage+":"+unsubscribe}));assert.throws(()=>protocol.render({id,destination,purpose:"welcome",token:manage}));
console.log("PASS: branded multipart, legal footer, exact links, plain fallback, MIME tamper denial and unchanged access emails; simulated provider only.");
