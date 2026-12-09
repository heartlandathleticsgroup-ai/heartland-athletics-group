// Assemble deterministic locked local bundles only; no deploy, credentials, or network.
import {readFileSync,writeFileSync,mkdirSync,existsSync} from "node:fs";
import {resolve,dirname,relative} from "node:path";
import {createHash} from "node:crypto";
import {fileURLToPath} from "node:url";
const ROOT=resolve(dirname(fileURLToPath(import.meta.url)),"../..");
const core=["contract.mjs","release-flags.mjs","ingress-candidate.mjs","transport-candidate.mjs","notification-worker-candidate.mjs","restricted-executor-candidate.mjs","hosted-runtime-candidate.mjs"].map(s=>"release/inquiries/"+s);
const reuse=["backend.mjs","policy.mjs","authorization.mjs","gmail-campaign-broker-candidate.mjs","communications-mode.mjs"].map(s=>"release/gmail/runtime/"+s);
const hash=x=>createHash("sha256").update(x).digest("hex");
export function assembleInquiryBundle(destination,{mode="locked"}={}){
 if(!["locked","hosted-review"].includes(mode))throw Error("Unknown assembly mode");
 const out=resolve(destination);
 if(out===ROOT||existsSync(out))throw Error("Use a new external output directory");
 mkdirSync(out,{recursive:true,mode:0o700});
 const result={mode,functions:{}};
 for(const slug of ["hag-inquiries","hag-inquiry-worker"]){
  const root=resolve(out,slug),entry="release/inquiries/entrypoints/"+slug+"/index.ts";
  const files=new Map([...core,...reuse,entry].map(path=>[path,readFileSync(resolve(ROOT,path),"utf8")]));
  const switches=[["release/inquiries/release-flags.mjs","INQUIRY_HOSTED_RUNTIME_ENABLED"],["release/gmail/runtime/communications-mode.mjs","COMMUNICATIONS_RUNTIME_RELEASE_UNLOCKED"]];
  for(const [path,flag] of switches){
   const content=files.get(path),literal="export const "+flag+"=false;";
   if(content.split(literal).length!==2)throw Error("Unexpected source lock");
   if(mode==="hosted-review")files.set(path,content.replace(literal,"export const "+flag+"=true;"));
  }
  files.set("index.ts",'import "./'+entry+'";\n');
  files.set("deno.lock",readFileSync(resolve(ROOT,"release/inquiries/deno.lock"),"utf8"));
  files.set("deno.json",JSON.stringify({lock:{path:"deno.lock",frozen:true},nodeModulesDir:"none"},null,2)+"\n");
  const manifest=[];
  for(const [path,content] of files){
   const file=resolve(root,path);if(relative(root,file).startsWith(".."))throw Error("Path outside bundle");
   mkdirSync(dirname(file),{recursive:true});writeFileSync(file,content,{flag:"wx"});
   manifest.push({path,sha256:hash(content)});
  }
  result.functions[slug]={entrypoint:"index.ts",verify_jwt:false,files:manifest.sort((a,b)=>a.path.localeCompare(b.path))};
 }
 writeFileSync(resolve(out,"manifest.json"),JSON.stringify(result,null,2)+"\n",{flag:"wx"});return result;
}
if(process.argv[1]&&resolve(process.argv[1])===fileURLToPath(import.meta.url)){
 if(process.argv.length!==4||!["locked","hosted-review"].includes(process.argv[2]))throw Error("Usage: node release/inquiries/package.mjs locked|hosted-review NEW_OUTPUT_DIR");
 assembleInquiryBundle(process.argv[3],{mode:process.argv[2]});
 console.log("Local inquiry bundles assembled; no deployment performed.");
}
