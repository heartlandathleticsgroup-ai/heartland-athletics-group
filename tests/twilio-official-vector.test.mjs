import assert from "node:assert/strict";
import {validateExactForm} from "../release/gmail/runtime/twilio-signature.mjs";
// Public synthetic known-answer example: https://www.twilio.com/docs/usage/security
const url="https://example.com/myapp.php?foo=1&bar=2";
const authToken="12345",signature="L/OH5YylLD5NRKLltdqwSvS0BnU=";
const params=new URLSearchParams({Digits:"1234",To:"+18005551212",From:"+14158675310",Caller:"+14158675310",CallSid:"CA1234567890ABCDE"});
const v={url,authToken,signature,params};
assert.equal(validateExactForm(v),true);
assert.equal(validateExactForm({...v,params:new URLSearchParams([...params].reverse())}),true);
assert.equal(validateExactForm({...v,url:url+"&x=1"}),false);
assert.equal(validateExactForm({...v,authToken:"12346"}),false);
const changed=new URLSearchParams(params);changed.set("Digits","1235");
assert.equal(validateExactForm({...v,params:changed}),false);
changed.set("Digits","1234");changed.append("Digits","1234");
assert.equal(validateExactForm({...v,params:changed}),false);
assert.equal(validateExactForm({...v,signature:signature.slice(0,-2)+"X="}),false);
console.log("PASS: official Twilio form HMAC known-answer vector, order independence, tamper and duplicate rejection");
