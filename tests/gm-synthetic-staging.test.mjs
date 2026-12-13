import assert from "node:assert/strict";
import {webcrypto} from "node:crypto";
import {mkdtemp,mkdir,writeFile,readFile,rm,readdir} from "node:fs/promises";
import {tmpdir} from "node:os";
import {join} from "node:path";
import {SYNTHETIC_STAGING_RELEASED,runSyntheticStaging,FIXTURE_ID,FIXTURE_PDF,mountSyntheticStaging} from "../admin/gm-synthetic-staging.mjs";
import {recoverStage} from "../scripts/gm-recover-stage.mjs";
assert.equal(SYNTHETIC_STAGING_RELEASED,false);assert.throws(()=>mountSyntheticStaging(null,{}));
const root=await mkdtemp(join(tmpdir(),"hag-synthetic-staging-"));const archive=join(root,"cipher"),dest=join(root,"recovered"),passphrase="synthetic-only offline staging secret";
let checks=0,writes=0,selected=0;
const status=async a=>{assert.deepEqual(a,{p_action:"status",p_data:{}});checks++;return {ok:true,assigned:false,assignmentEnabled:false,taxLibraryEnabled:false,revision:1};};
const opts={allowed:()=>true,status,passphrase,confirmation:passphrase,approved:true,crypto:webcrypto,selectDestination:async()=>{selected++;return {writeNew:async(n,b)=>{writes++;await writeFile(join(archive,n),b,{flag:"wx",mode:0o600});}}}};
try{
 await mkdir(archive);
 await assert.rejects(runSyntheticStaging({...opts,status:async()=>({ok:true,assigned:true,assignmentEnabled:false,taxLibraryEnabled:false,revision:1})}));assert.equal(selected,0);assert.equal(writes,0);
 await assert.rejects(runSyntheticStaging({...opts,allowed:()=>false}));assert.equal(selected,0);
 await assert.rejects(runSyntheticStaging({...opts,confirmation:"mismatch"}));assert.equal(selected,0);
 const r=await runSyntheticStaging(opts);assert.deepEqual(r,{ok:true,documents:1,bytes:FIXTURE_PDF.length,synthetic:true,backupAccepted:false});assert.equal(checks,3);assert.equal(writes,3);
 assert.deepEqual((await readdir(archive)).sort(),[FIXTURE_ID+".enc","complete.enc","header.json"].sort());
 assert(!(await readFile(join(archive,FIXTURE_ID+".enc"))).includes(Buffer.from(FIXTURE_PDF)));
 const recovered=await recoverStage({archive,destination:dest,passphrase,approved:true});assert.equal(recovered.documents,1);assert.equal((await readFile(join(dest,"source",FIXTURE_ID+".pdf"))).toString(),FIXTURE_PDF);
 console.log("PASS: fresh owner status only, isolated synthetic encrypted staging and offline exact recovery, source flag retired");
}finally{await rm(root,{recursive:true,force:true});}
