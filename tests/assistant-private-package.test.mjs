import assert from "node:assert/strict";
import {mkdtempSync,readFileSync,writeFileSync,mkdirSync,rmSync,readdirSync} from "node:fs";
import {join,dirname} from "node:path";
import {tmpdir} from "node:os";
import {pathToFileURL} from "node:url";
import {buildPrivatePackages,writePrivatePackages} from "../release/assistant/package-private.mjs";
const root=process.cwd();
const {packages,report}=buildPrivatePackages(root);
assert.deepEqual([...packages.worker.keys()].sort(),["acceptance-ticket.mjs","assistant-cms.mjs","assistant-engine.mjs","assistant-knowledge.mjs","cms-render.mjs","composition-core.mjs","model-core.mjs","worker.mjs","wrangler.jsonc"]);
assert.deepEqual([...packages.relay.keys()].sort(),["assistant-cases.mjs","index.ts","relay-core.mjs"]);
assert.equal(report.public_launch,false);assert.equal(report.private_inference_default,false);
assert.deepEqual(buildPrivatePackages(root).report,report);
const scratch=mkdtempSync(join(tmpdir(),"hag-assistant-package-"));
try{
 const out=join(scratch,"out");assert.deepEqual(writePrivatePackages(root,out),report);
 assert.throws(()=>writePrivatePackages(root,out));
 assert.deepEqual(readdirSync(out).sort(),["package-report.json","relay","worker"]);
 const worker=(await import(pathToFileURL(join(out,"worker","worker.mjs")).href)).default;
 assert.equal((await worker.fetch(new Request("https://example.invalid/public/ask",{method:"POST"}),{})).status,404);
 assert.equal((await worker.fetch(new Request("https://example.invalid/pilot/ask",{method:"POST"}),{})).status,503);
 const {createRelay}=await import(pathToFileURL(join(out,"relay","relay-core.mjs")).href);
 const response=await createRelay()(new Request("https://example.invalid/relay",{method:"POST",headers:{origin:"https://www.heartlandathleticsgroup.com"}}));
 assert.equal(response.status,503);
 const copy=join(scratch,"copy");
 const manifestPath="release/assistant/private-package-manifest.json",workspacePath="release/admin-workspace-release-manifest.json";
 const manifest=JSON.parse(readFileSync(manifestPath,"utf8")),workspace=JSON.parse(readFileSync(workspacePath,"utf8"));
 const paths=new Set([manifestPath,workspacePath,...Object.values(manifest.groups).flat().map(x=>x.path),...workspace.files.map(x=>x.path)]);
 for(const path of paths){const dest=join(copy,path);mkdirSync(dirname(dest),{recursive:true});writeFileSync(dest,readFileSync(path));}
 const changed=join(copy,"release/assistant/worker.mjs");writeFileSync(changed,readFileSync(changed,"utf8")+"\n// modified");
 assert.throws(()=>buildPrivatePackages(copy),/Source hash mismatch/);
 writeFileSync(changed,readFileSync("release/assistant/worker.mjs"));
 manifest.public_launch=true;writeFileSync(join(copy,manifestPath),JSON.stringify(manifest));
 assert.throws(()=>buildPrivatePackages(copy),/Manifest release gate changed/);
}finally{rmSync(scratch,{recursive:true,force:true})}
console.log("PASS: exact source hashes, deterministic bundles, imports, workspace manifest, browser cache chain, disabled public path, tamper rejection");
