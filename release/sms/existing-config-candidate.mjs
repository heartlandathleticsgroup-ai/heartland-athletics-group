// Owner-verified non-secret connection metadata, captured 2026-12-08.
// No secret reads on import; no credential values, connections or provider calls.
import {createHash} from "node:crypto";
import {Buffer} from "node:buffer";
export const SMS_POOLER_HOST="aws-1-us-east-2.pooler.supabase.com";
export const SMS_POOLER_PORT=6543;
export const SMS_DATABASE="postgres";
export const SMS_PROJECT_REF="unrqbfngcgvqnytxbtgj";
export const SMS_CA_PEM_SHA256="700723581420dd1ac98fd7e9ac529f0ef210eadcaf87fc868a3ad7d114c2f3b7";
export const SMS_CA_DER_SHA256="807025ad50d4ed219d2c9c7d299c004f824eb00cf7f65afef607d07b72e6cafa";
export const SMS_CA_SECRET="HAG_DATABASE_CA_PEM";
export const SMS_DATABASE_SECRETS=Object.freeze({inbound:"HAG_SMS_INBOUND_DATABASE_URL",receipts:"HAG_SMS_RECEIPTS_DATABASE_URL",intake:"HAG_SMS_INTAKE_DATABASE_URL",dispatch:"HAG_SMS_DISPATCH_DATABASE_URL",campaign:"HAG_CAMPAIGN_SMS_DATABASE_URL"});
const rejected=()=>Error("Existing SMS database configuration rejected");
export function verifyExistingCa(ca){
 try{
  if(typeof ca!=="string"||ca.length>16384||!/^-----BEGIN CERTIFICATE-----\r?\n[A-Za-z0-9+/=\r\n]+-----END CERTIFICATE-----\r?\n?$/.test(ca))throw rejected();
  if(createHash("sha256").update(ca,"utf8").digest("hex")!==SMS_CA_PEM_SHA256)throw rejected();
  // The exact certificate was independently inspected and self-signature
  // verified offline; matching both byte pins proves this is that certificate.
  // Avoid Node X509 methods not consistently implemented in pinned Deno.
  const der=Buffer.from(ca.replace("-----BEGIN CERTIFICATE-----","").replace("-----END CERTIFICATE-----","").replace(/\s/g,""),"base64");
  if(createHash("sha256").update(der).digest("hex")!==SMS_CA_DER_SHA256||Date.now()<Date.parse("2021-04-28T10:56:53Z")||Date.now()>=Date.parse("2031-04-26T10:56:53Z"))throw rejected();
  return true;
 }catch{throw rejected();}
}
// Accept only a single exact-role URI; never forward an untrusted URL or its
// options to the driver. Decode the password exactly once. No fallback.
export function parseExistingSmsUrl(lane,url){
 try{
  if(!Object.hasOwn(SMS_DATABASE_SECRETS,lane)||typeof url!=="string"||url.length>4096||/[\s\\\x00-\x1f\x7f]/.test(url))throw rejected();
  const login=(lane==="campaign"?"hag_campaign_sms":"hag_sms_"+lane)+"_login."+SMS_PROJECT_REF;
  const m=/^(postgres(?:ql)?):\/\/([^:@/?#]+):([^@/?#]+)@([^/?#]+)(\/postgres)$/.exec(url);
  if(!m||m[2]!==login||m[4]!==SMS_POOLER_HOST+":"+SMS_POOLER_PORT)throw rejected();
  // RFC 3986 userinfo: colon or sub-delims may be literal, delimiters must
  // be encoded. Reject ambiguous escapes and invalid UTF-8, including controls.
  if(!/^(?:[A-Za-z0-9._~!$&'()*+,;=:-]|%[0-9A-Fa-f]{2})+$/.test(m[3]))throw rejected();
  const password=decodeURIComponent(m[3]);
  if(password.length<16||password.length>512||/[\x00-\x1f\x7f]/.test(password))throw rejected();
  const u=new URL(url);
  if(u.hostname!==SMS_POOLER_HOST||u.port!==String(SMS_POOLER_PORT)||u.pathname!=="/postgres"||u.search||u.hash||u.username!==login||decodeURIComponent(u.password)!==password)throw rejected();
  return {host:SMS_POOLER_HOST,password};
 }catch{throw rejected();}
}
// This is a pure parser/validator. Only a separately authorized locked
// caller may supply the selected existing secret through its own loader.
export function existingSmsConfig({lane,url,ca}={}){
 const parsed=parseExistingSmsUrl(lane,url);
 verifyExistingCa(ca);
 return {...parsed,ca};
}
export function loadExistingSmsConfig(lane,readSecret){
 if(!Object.hasOwn(SMS_DATABASE_SECRETS,lane)||typeof readSecret!=="function")throw rejected();
 try{return existingSmsConfig({lane,url:readSecret(SMS_DATABASE_SECRETS[lane]),ca:readSecret(SMS_CA_SECRET)});}
 catch{throw rejected();}
}
