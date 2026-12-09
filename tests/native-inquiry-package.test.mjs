import assert from "node:assert/strict";
import {mkdtempSync,readFileSync,rmSync} from "node:fs";
import {tmpdir} from "node:os";
import {join} from "node:path";
import {createHash} from "node:crypto";
import {assembleInquiryBundle} from "../release/inquiries/package.mjs";
import {attachInquirySite} from "../release/inquiries/site-mount.mjs";
import {INQUIRY_PILOT_ENABLED} from "../release/inquiries/pilot.mjs";
const dir=mkdtempSync(join(tmpdir(),"hag-inquiry-bundle-"));
try{
 for(const mode of ["locked","hosted-review"]){
  const out=join(dir,mode),m=assembleInquiryBundle(out,{mode});
  assert.deepEqual(Object.keys(m.functions),["hag-inquiries","hag-inquiry-worker"]);
  for(const [name,f] of Object.entries(m.functions)){
   assert.equal(f.verify_jwt,false);assert.equal(f.entrypoint,"index.ts");
   for(const entry of f.files){const data=readFileSync(join(out,name,entry.path));assert.equal(createHash("sha256").update(data).digest("hex"),entry.sha256);}
   assert.match(readFileSync(join(out,name,"release/inquiries/release-flags.mjs"),"utf8"),new RegExp("INQUIRY_HOSTED_RUNTIME_ENABLED="+(mode==="hosted-review")));
   assert.match(readFileSync(join(out,name,"release/gmail/runtime/communications-mode.mjs"),"utf8"),new RegExp("COMMUNICATIONS_RUNTIME_RELEASE_UNLOCKED="+(mode==="hosted-review")));
   assert.equal(readFileSync(join(out,name,"deno.lock"),"utf8"),readFileSync("release/gmail/deno.lock","utf8"));
  }
  assert.throws(()=>assembleInquiryBundle(out,{mode}));
 }
 assert.match(readFileSync("release/inquiries/release-flags.mjs","utf8"),/INQUIRY_HOSTED_RUNTIME_ENABLED=false/);
 assert.match(readFileSync("release/gmail/runtime/communications-mode.mjs","utf8"),/COMMUNICATIONS_RUNTIME_RELEASE_UNLOCKED=false/);
 assert.equal(INQUIRY_PILOT_ENABLED,false);
 assert.equal(await attachInquirySite({getElementById(){throw Error("disabled mount touched page")}}, {}, {enabled:false}),false);
 const html=readFileSync("contact/index.html","utf8");
 assert.match(html,/action="\/contact\/" data-native-cutover="true"/);assert.match(html,/fieldset class="native-inquiry-fields" disabled/);assert.match(html,/site-mount\.mjs/);
 console.log("Locked package, frozen lock, manifest, source flags and dormant browser mount passed");
}finally{rmSync(dir,{recursive:true,force:true});}
