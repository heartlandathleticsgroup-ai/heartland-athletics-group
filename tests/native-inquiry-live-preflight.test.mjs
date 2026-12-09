import assert from "node:assert/strict";
import {mkdtempSync,mkdirSync,writeFileSync,readFileSync,readdirSync,rmSync} from "node:fs";
import {tmpdir} from "node:os";
import {join,dirname} from "node:path";
import {fileURLToPath} from "node:url";
import {spawnSync} from "node:child_process";
const here=dirname(fileURLToPath(import.meta.url));
const common={"admin/record-operations.mjs?v=2":"admin/record-operations.mjs","admin/native-inquiry-lookup.mjs?v=6e-release1":"admin/native-inquiry-lookup.mjs","subscribe/sms/":"subscribe/sms/index.html","subscribe/":"subscribe/index.html","sms-terms/":"sms-terms/index.html","subscribe/email/":"subscribe/email/index.html","assets/assets/hag-logo.png":"assets/assets/hag-logo.png"};
const release={"release/inquiries/site-mount.mjs?v=6e-public2":"release/inquiries/site-mount.mjs","release/inquiries/site-config.mjs?v=6e-public2":"release/inquiries/site-config.mjs","release/inquiries/site-candidate.css?v=6e-public2":"release/inquiries/site-candidate.css","release/inquiries/browser-transport-candidate.mjs?v=6e2":"release/inquiries/browser-transport-candidate.mjs"};
const oldContact="original Formspree contact bytes",oldPrivacy="original privacy bytes";
const fake=String.raw`#!/usr/bin/env node
const fs=require("node:fs"),path=require("node:path");
const a=process.argv.slice(2),origin="https://heartlandathleticsgroup.com/";
const url=a.at(-1),route=url.startsWith(origin)?url.slice(origin.length):null;
const files=JSON.parse(process.env.MOCK_FILES),rules=JSON.parse(process.env.MOCK_RULES);
if(!route||!Object.hasOwn(files,route)||JSON.stringify(a.slice(0,8))!==JSON.stringify(["--disable","--fail","--silent","--show-error","--proto","=https","--max-time","10"])||a[8]!=="--output"||a[10]!=="--write-out"||a[11]!=="%{http_code}"||a.length!==13)process.exit(90);
const counter=path.join(process.env.MOCK_STATE,encodeURIComponent(route));
const n=fs.existsSync(counter)?Number(fs.readFileSync(counter))+1:1;
fs.writeFileSync(counter,String(n));
const behavior=(rules[route]||[])[n-1]||"match";
if(behavior==="fetch-error")process.exit(28);
const bytes=fs.readFileSync(files[route]);
fs.writeFileSync(a[9],behavior==="stale"?Buffer.concat([bytes,Buffer.from([0])]):bytes);
process.stdout.write(behavior==="redirect"?"302":"200");
`;
function scenario(name,mode,rules,ok,rounds,{wrongBaseline=false}={}){
 const root=mkdtempSync(join(tmpdir(),"hag-cutover-readback-"));
 try{
  const bin=join(root,"bin"),state=join(root,"state");mkdirSync(bin);mkdirSync(state);
  const put=(file,data)=>{const p=join(root,file);mkdirSync(dirname(p),{recursive:true});writeFileSync(p,data);};
  put("contact/index.html","new native form bytes");put("privacy/index.html","new privacy bytes");
  put("tests/native-inquiry-formspree-baseline.json",JSON.stringify({original:{html:oldContact},privacy:oldPrivacy}));
  put("mock-old-contact",oldContact);put("mock-old-privacy",oldPrivacy);
  for(const [route,file] of Object.entries({...common,...release}))put(file,Buffer.from([0,255,...Buffer.from(route)]));
  const routes={...common,"contact/":mode==="preflight"&&!wrongBaseline?"mock-old-contact":"contact/index.html","privacy/":mode==="preflight"&&!wrongBaseline?"mock-old-privacy":"privacy/index.html",...(mode==="postflight"?release:{})};
  put("bin/curl",fake);put("bin/sleep","#!/bin/sh\nexit 0\n"); 
  // chmod only fixture executables; no production HTTP.
  for(const name of ["curl","sleep"])assert.equal(spawnSync("chmod",["+x",join(bin,name)]).status,0);
  const r=spawnSync("bash",[join(here,"native-inquiry-live-preflight.sh"),mode],{cwd:root,encoding:"utf8",env:{...process.env,PATH:bin+":"+process.env.PATH,MOCK_FILES:JSON.stringify(routes),MOCK_RULES:JSON.stringify(rules),MOCK_STATE:state},timeout:30000});
  assert.equal(r.error,undefined,name+": "+r.error);assert.equal(r.status,ok?0:1,name+": "+r.stdout+r.stderr);
  if(rounds){assert.equal(readdirSync(state).length,Object.keys(routes).length);for(const route of Object.keys(routes))assert.equal(Number(readFileSync(join(state,encodeURIComponent(route)),"utf8")),rounds,name+": "+route);}
  else assert.equal(readdirSync(state).length,0);
  if(ok)assert.match(r.stdout,/PASS: all public assets match exact expected bytes/);
  else assert.doesNotMatch(r.stdout,/PASS: all public assets/);
  console.log("PASS: "+name);
 }finally{rmSync(root,{recursive:true,force:true});}
}
scenario("preflight requires exact Formspree and original privacy bytes","preflight",{},true,1);
scenario("postflight waits for independently published privacy, admin and native CSS","postflight",{"privacy/":["stale","stale"],"admin/native-inquiry-lookup.mjs?v=6e-release1":["fetch-error"],"release/inquiries/site-candidate.css?v=6e-public2":["match","match","stale","stale"]},true,5);
scenario("wrong published baseline fails closed","preflight",{},false,12,{wrongBaseline:true});
scenario("persistent native asset mismatch fails at the bound","postflight",{"release/inquiries/site-config.mjs?v=6e-public2":Array(12).fill("stale")},false,12);
scenario("invalid mode makes no requests","invalid",{},false,0);
