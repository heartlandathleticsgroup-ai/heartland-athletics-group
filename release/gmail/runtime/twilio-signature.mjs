// Shared exact-form signature primitive, tested against Twilio's documented vector.
// https://www.twilio.com/docs/usage/security#explore-the-algorithm-yourself
// Duplicate keys rejected deliberately; production route wrappers bind exact canonical URLs.
import {createHmac,timingSafeEqual} from "node:crypto";
import {Buffer} from "node:buffer";
export function validateExactForm({url,params,authToken,signature}){
 if(typeof url!=="string"||typeof authToken!=="string"||!authToken||typeof signature!=="string"||!/^[A-Za-z0-9+/]{27}=$/.test(signature)||!(params instanceof URLSearchParams))return false;
 const keys=[...params.keys()];if(new Set(keys).size!==keys.length)return false;
 const expected=createHmac("sha1",authToken).update(url+keys.sort().map(k=>k+params.get(k)).join(""),"utf8").digest();
 const actual=Buffer.from(signature,"base64");
 return actual.length===expected.length&&actual.toString("base64")===signature&&timingSafeEqual(actual,expected);
}
