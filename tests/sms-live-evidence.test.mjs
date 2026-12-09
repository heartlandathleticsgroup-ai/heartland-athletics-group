import assert from "node:assert/strict";
import {mkdtempSync,mkdirSync,writeFileSync,readFileSync,rmSync} from "node:fs";
import {tmpdir} from "node:os";
import {join,dirname} from "node:path";
import {fileURLToPath} from "node:url";
import {spawnSync} from "node:child_process";
const here=dirname(fileURLToPath(import.meta.url));
const routes={"subscribe/sms/":"subscribe/sms/index.html","subscribe/":"subscribe/index.html","privacy/":"privacy/index.html","sms-terms/":"sms-terms/index.html","subscribe/email/":"subscribe/email/index.html","assets/assets/hag-logo.png":"assets/assets/hag-logo.png"};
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
process.stdout.write(behavior==="redirect"?"302":behavior==="unavailable"?"503":"200");
`;
function scenario(name,rules,ok,rounds,missing){
 const root=mkdtempSync(join(tmpdir(),"hag-evidence-"));
 try{
  const bin=join(root,"bin"),state=join(root,"state");mkdirSync(bin);mkdirSync(state);
  for(const [route,file] of Object.entries(routes)){if(route===missing)continue;const p=join(root,file);mkdirSync(dirname(p),{recursive:true});writeFileSync(p,Buffer.from([0,255,...Buffer.from(route)]));}
  writeFileSync(join(bin,"curl"),fake,{mode:0o755});writeFileSync(join(bin,"sleep"),"#!/bin/sh\nexit 0\n",{mode:0o755});
  const r=spawnSync("bash",[join(here,"sms-live-evidence.sh")],{cwd:root,encoding:"utf8",env:{...process.env,PATH:bin+":"+process.env.PATH,MOCK_FILES:JSON.stringify(routes),MOCK_RULES:JSON.stringify(rules),MOCK_STATE:state},timeout:30000});
  assert.equal(r.error,undefined,name+": "+r.error);assert.equal(r.status,ok?0:1,name+": "+r.stdout+r.stderr);
  if(rounds){for(const route of Object.keys(routes))assert.equal(Number(readFileSync(join(state,encodeURIComponent(route)),"utf8")),rounds,name+": "+route);}

  if(ok)assert.match(r.stdout,/PASS: all public assets match exact expected bytes/);
  else assert.doesNotMatch(r.stdout,/PASS: all public assets/);
  if(missing)assert.match(r.stderr,/missing expected source/);
  console.log("PASS: "+name);
 }finally{rmSync(root,{recursive:true,force:true});}
}
scenario("each asset checked immediately",{},true,1);
scenario("independent page and binary propagation; recheck earlier matches",{"subscribe/sms/":["stale"],"subscribe/":["match","stale"],"privacy/":["stale","stale","stale"],"sms-terms/":["fetch-error","match","match","match","stale"],"subscribe/email/":["unavailable"],"assets/assets/hag-logo.png":["redirect","stale","stale","stale","stale"]},true,6);
scenario("persistent privacy mismatch fails after exact bound",{"privacy/":Array(12).fill("stale")},false,12);
scenario("matching bytes with non-200 response still fail",{"subscribe/email/":Array(12).fill("redirect")},false,12);
scenario("persistent fetch failure cannot pass",{"assets/assets/hag-logo.png":Array(12).fill("fetch-error")},false,12);
scenario("missing local expected file fails before network",{},false,0,"sms-terms/");
