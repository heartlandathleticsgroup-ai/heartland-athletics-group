import assert from "node:assert/strict";
import {readFile} from "node:fs/promises";
import {createHash} from "node:crypto";
import {SMS_DATABASE_SECRETS,SMS_CA_SECRET,SMS_POOLER_HOST,SMS_PROJECT_REF,SMS_CA_PEM_SHA256,verifyExistingCa,parseExistingSmsUrl,existingSmsConfig,loadExistingSmsConfig} from "../release/sms/existing-config-candidate.mjs";
import {postgresOptions} from "../release/sms/postgres-driver-candidate.mjs";
const ca=await readFile(new URL("./sms-supabase-public-ca.crt",import.meta.url),"utf8");
assert.equal(createHash("sha256").update(ca).digest("hex"),SMS_CA_PEM_SHA256);
assert.equal(verifyExistingCa(ca),true);
const synthetic="fixture-only!@:/?#%+credentials";
const uri=(lane,pw=encodeURIComponent(synthetic))=>"postgresql://"+(lane==="campaign"?"hag_campaign_sms":"hag_sms_"+lane)+"_login."+SMS_PROJECT_REF+":"+pw+"@"+SMS_POOLER_HOST+":6543/postgres";
for(const lane of Object.keys(SMS_DATABASE_SECRETS)){
 const reads=[];
 const config=loadExistingSmsConfig(lane,name=>{reads.push(name);return name===SMS_CA_SECRET?ca:uri(lane);});
 assert.deepEqual(reads,[SMS_DATABASE_SECRETS[lane],SMS_CA_SECRET]);
 assert.equal(config.password,synthetic);assert.equal(config.host,SMS_POOLER_HOST);assert.equal(config.ca,ca);
 assert.equal(parseExistingSmsUrl(lane,uri(lane,encodeURIComponent("fixture-only-%40-literal"))).password,"fixture-only-%40-literal");
 for(const other of Object.keys(SMS_DATABASE_SECRETS).filter(x=>x!==lane))assert.throws(()=>parseExistingSmsUrl(lane,uri(other)),/configuration rejected/);
}
const u=uri("inbound");
for(const bad of [
 u.replace(SMS_POOLER_HOST,"aws-0-us-east-2.pooler.supabase.com"),
 u.replace(SMS_POOLER_HOST,SMS_POOLER_HOST+".invalid.example"),
 u.replace(":6543",":5432"),u.replace(":6543",""),u.replace("/postgres","/other"),
 u+"/",u+"?sslmode=disable",u+"?sslmode=verify-full",u+"#fragment",u+"?",
 u.replace(SMS_PROJECT_REF,"wrong-project"),u.replace("hag_sms_inbound_login","postgres"),
 u.replace("hag_sms_inbound_login","hag_campaign_sms_login"),
 u.replace("hag_sms_inbound_login","%68ag_sms_inbound_login"),
 u.replace("postgresql:","https:"),u.replace("@","@@"),
 uri("inbound","fixture-only-password%ZZ"),uri("inbound","fixture-only-password%00"),
 uri("inbound","fixture-only-password%FF"),uri("inbound","short"),
 uri("inbound","fixture-only-password%0a")," "+u,u+"\n",
 u.replace("/postgres","/x/../postgres")
])assert.throws(()=>parseExistingSmsUrl("inbound",bad),e=>e.message==="Existing SMS database configuration rejected");
for(const bad of [undefined,"",ca+"\n",ca+ca,ca.replace("MIID","AAAA"),"-----BEGIN PRIVATE KEY-----\nfixture\n-----END PRIVATE KEY-----"])assert.throws(()=>verifyExistingCa(bad),/configuration rejected/);
let calls=0;assert.throws(()=>loadExistingSmsConfig("__proto__",()=>{calls++;}),/configuration rejected/);assert.equal(calls,0);
assert.throws(()=>loadExistingSmsConfig("inbound",()=>{throw Error("sensitive fixture error");}),e=>e.message==="Existing SMS database configuration rejected");
const opts=postgresOptions({mode:"hosted-review",lane:"inbound",...existingSmsConfig({lane:"inbound",url:u,ca})});
assert.equal(opts.username,"hag_sms_inbound_login."+SMS_PROJECT_REF);
assert.equal(opts.ssl.rejectUnauthorized,true);assert.equal(opts.ssl.servername,SMS_POOLER_HOST);
assert.equal(opts.prepare,false);assert.equal(opts.port,6543);assert.equal(opts.database,"postgres");
assert.throws(()=>postgresOptions({mode:"hosted-review",lane:"inbound",host:SMS_POOLER_HOST,password:synthetic,ca:ca+"\n"}));
console.log("PASS: all five existing secret names, exact pooler/project/role URL parsing, single decode, public CA pins, TLS options and sanitized rejection; no network");
