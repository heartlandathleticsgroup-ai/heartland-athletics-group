import assert from "node:assert/strict";
import {privateDownloadFetch} from "../admin/gm-private-download-fetch.mjs";
import {probeClosedTaxDownload,B,P} from "../admin/gm-tax-test.mjs";
const base="https://example.invalid",path="/storage/v1/object/"+B+"/"+P,headers={authorization:"Bearer SYNTHETIC_ONLY",apikey:"SYNTHETIC_ONLY","If-None-Match":"test","If-Modified-Since":"test"};let calls=[],count=0,status=200;
const transport=async(i,o)=>{calls.push({i,o});return new Response(null,{status});};
const fetch=privateDownloadFetch(base,{transport,nonce:()=>String(++count)});
await fetch(base+path,{headers});await fetch(base+path,{headers});
assert.notEqual(calls[0].i,calls[1].i);
for(const c of calls){assert.equal(c.o.cache,"no-store");assert.equal(c.o.redirect,"error");assert.equal(c.o.headers.get("authorization"),headers.authorization);assert.equal(c.o.headers.get("if-none-match"),null);assert.equal(c.o.headers.get("if-modified-since"),null);}
const unchanged={method:"POST",headers};await fetch(base+path,unchanged);assert.equal(calls.at(-1).o,unchanged);
await fetch(base+"/rest/v1/rpc/example",{headers});assert.equal(calls.at(-1).i,base+"/rest/v1/rpc/example");
await fetch("https://other.invalid"+path,{headers});assert.equal(calls.at(-1).i,"https://other.invalid"+path);
status=304;await assert.rejects(fetch(base+path,{headers}));
let controls=[],downloads=0;
const opts={allowed:()=>true,control:async a=>{controls.push(a.p_action);return {ok:true,librariesClosed:true,taxTestStarted:true,taxTestClosed:true};},download:async(b,p)=>{downloads++;assert.equal(b,B);assert.equal(p,P);throw {statusCode:"403"};}};
assert.deepEqual(await probeClosedTaxDownload(opts),{ok:true,refused:true});assert.deepEqual(controls,["readiness"]);assert.equal(downloads,1);
await assert.rejects(probeClosedTaxDownload({...opts,download:async()=>new Blob(["unexpected"])}));await assert.rejects(probeClosedTaxDownload({...opts,download:async()=>{throw Error("network");}}));await assert.rejects(probeClosedTaxDownload({...opts,control:async()=>({ok:true,librariesClosed:true,taxTestStarted:true,taxTestClosed:false})}));
console.log("PASS: scoped no-store unique private requests, no conditional success, unrelated requests unchanged, closed-state read-only probe");
