// Offline packaging only. No network, deployment, secret reads, or provider changes.
import {readFileSync,mkdirSync,writeFileSync} from "node:fs";
import {createHash} from "node:crypto";
import {basename,join,resolve} from "node:path";
import {pathToFileURL} from "node:url";
const GROUPS=Object.freeze({
 worker:["release/assistant/worker.mjs","release/assistant/acceptance-ticket.mjs","release/assistant/model-core.mjs","release/assistant/composition-core.mjs","assets/js/assistant-engine.mjs","assets/js/assistant-knowledge.mjs","assets/js/assistant-cms.mjs","assets/js/cms-render.mjs","release/assistant/wrangler.jsonc"],
 relay:["release/assistant-admin/index.ts","release/assistant-admin/relay-core.mjs","admin/assistant-cases.mjs"],
 browser:["admin/index.html","admin/auth.js","admin/assistant-admin.mjs","admin/assistant-cases.mjs"]
});
const gitHash=bytes=>createHash("sha1").update("blob "+bytes.length+"\0").update(bytes).digest("hex");
const sha256=bytes=>createHash("sha256").update(bytes).digest("hex");
const requireThat=(ok,message)=>{if(!ok)throw Error(message)};
const edits=Object.freeze({
 "release/assistant/worker.mjs":[["../../assets/js/assistant-cms.mjs","./assistant-cms.mjs"]],
 "release/assistant/model-core.mjs":[["../../assets/js/assistant-knowledge.mjs","./assistant-knowledge.mjs"],["../../assets/js/assistant-engine.mjs","./assistant-engine.mjs"],["../../assets/js/assistant-cms.mjs","./assistant-cms.mjs"]],
 "release/assistant/composition-core.mjs":[["../../assets/js/assistant-knowledge.mjs","./assistant-knowledge.mjs"],["../../assets/js/assistant-engine.mjs","./assistant-engine.mjs"],["../../assets/js/assistant-cms.mjs","./assistant-cms.mjs"]],
 "assets/js/assistant-cms.mjs":[["./cms-render.mjs?v=3","./cms-render.mjs"]],
 "release/assistant-admin/relay-core.mjs":[["../../admin/assistant-cases.mjs","./assistant-cases.mjs"]]
});
export function buildPrivatePackages(root=process.cwd()){
 const manifest=JSON.parse(readFileSync(join(root,"release/assistant/private-package-manifest.json"),"utf8"));
 requireThat(manifest.version===1&&manifest.status==="PRIVATE_CANDIDATE_NOT_AUTHORIZED_FOR_DEPLOYMENT"&&manifest.public_launch===false&&manifest.private_inference_default===false,"Manifest release gate changed");
 requireThat(Object.keys(manifest.groups).sort().join(",")==="browser,relay,worker","Unexpected package groups");
 const sources=new Map(),packages={worker:new Map(),relay:new Map()};
 for(const [group,paths] of Object.entries(GROUPS)){
  const entries=manifest.groups[group];
  requireThat(Array.isArray(entries)&&entries.map(x=>x.path).join("|")===paths.join("|"),"Unexpected "+group+" paths");
  for(const {path,git_blob_sha1} of entries){
   const bytes=readFileSync(join(root,path));
   requireThat(gitHash(bytes)===git_blob_sha1,"Source hash mismatch: "+path);
   sources.set(path,bytes.toString("utf8"));
   if(group==="browser")continue;
   let content=bytes.toString("utf8");
   for(const [old,next] of edits[path]||[]){
    const needle='from "'+old+'"';
    requireThat(content.split(needle).length===2,"Unexpected import rewrite count: "+path);
    content=content.replace(needle,'from "'+next+'"');
   }
   const name=basename(path);
   requireThat(!packages[group].has(name),"Duplicate package module");
   packages[group].set(name,content);
  }
 }
 const config=JSON.parse(packages.worker.get("wrangler.jsonc"));
 requireThat(config.name==="hag-assistant-pilot"&&config.main==="worker.mjs"&&config.workers_dev===false&&config.preview_urls===false&&config.vars.HAG_AI_ENABLED==="false"&&config.vars.HAG_AI_FREE_PLAN_VERIFIED==="false"&&config.observability.enabled===false,"Unsafe Worker defaults");
 requireThat(config.durable_objects.bindings.length===1&&config.durable_objects.bindings[0].name==="BUDGET"&&config.durable_objects.bindings[0].class_name==="AssistantBudget"&&config.ai.binding==="AI","Unexpected Worker bindings");
 for(const [group,modules] of Object.entries(packages)){
  for(const [name,content] of modules){
   for(const m of content.matchAll(/^import\s+.*?\s+from\s+"([^"]+)";/gm)){
    requireThat(m[1].startsWith("./")&&modules.has(m[1].slice(2)),"Unresolved or external import: "+group+"/"+name);
   }
  }
 }
 requireThat(!/public-admission|admission-store|\/public\/ask/.test(packages.worker.get("worker.mjs")),"Public admission must stay unmounted");
 requireThat(packages.relay.get("index.ts").includes('Deno.env.get("HAG_AI_PILOT_SECRET")'),"Missing server-only credential lookup");
 requireThat(sources.get("admin/index.html").includes("admin-workspace-release1-ai4")&&sources.get("admin/auth.js").includes("assistant-admin.mjs?v=4")&&sources.get("admin/assistant-admin.mjs").includes("assistant-cases.mjs?v=4"),"Incomplete browser cache chain");
 const workspace=JSON.parse(readFileSync(join(root,"release/admin-workspace-release-manifest.json"),"utf8"));
 for(const row of workspace.files)requireThat(gitHash(readFileSync(join(root,row.path)))===row.git_blob_sha1,"Existing workspace manifest mismatch: "+row.path);
 const report={status:manifest.status,public_launch:false,private_inference_default:false,files:Object.fromEntries(Object.entries(packages).map(([group,modules])=>[group,[...modules].map(([name,content])=>({name,sha256:sha256(content)}))]))};
 return {packages,report};
}
export function writePrivatePackages(root,out){
 const {packages,report}=buildPrivatePackages(root);
 mkdirSync(out,{recursive:false,mode:0o700});
 for(const [group,modules] of Object.entries(packages)){
  const dest=join(out,group);mkdirSync(dest,{mode:0o700});
  for(const [name,content] of modules)writeFileSync(join(dest,name),content,{flag:"wx",mode:0o600});
 }
 writeFileSync(join(out,"package-report.json"),JSON.stringify(report,null,2)+"\n",{flag:"wx",mode:0o600});
 return report;
}
if(process.argv[1]&&import.meta.url===pathToFileURL(resolve(process.argv[1])).href){
 requireThat(process.argv.length===3,"Usage: node release/assistant/package-private.mjs NEW_OUTPUT_DIRECTORY");
 const report=writePrivatePackages(process.cwd(),resolve(process.argv[2]));
 console.log(JSON.stringify(report,null,2));
}
