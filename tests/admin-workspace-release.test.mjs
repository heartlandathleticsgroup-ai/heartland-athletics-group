import assert from "node:assert/strict";
import {readFileSync} from "node:fs";
import {createHash} from "node:crypto";
const manifest=JSON.parse(readFileSync("release/admin-workspace-release-manifest.json","utf8"));
assert.equal(manifest.status,"UNPUBLISHED_REVIEW_ONLY");
assert.equal(manifest.version,1);
assert.equal(manifest.admission_default,false);
assert.equal(manifest.frontend_flags_default,false);
assert.match(manifest.production_base,/^[0-9a-f]{40}$/);
assert.match(manifest.source_review_head,/^[0-9a-f]{40}$/);
assert.equal(manifest.prior_passing_workflow_runs.length,5);
const expected=["release/admin-workspace-candidate.sql","release/admin-workspace-queue-candidate.sql","release/admin-workspace-governance-candidate.sql","admin/workspace.mjs","admin/workspace-queue.mjs","admin/workspace-governance.mjs","admin/auth.js","admin/dashboard.css"];
assert.deepEqual(manifest.files.map(f=>f.path),expected);
for(const f of manifest.files){
 const bytes=readFileSync(f.path);
 const digest=createHash("sha1").update("blob "+bytes.length+"\0").update(bytes).digest("hex");
 assert.equal(digest,f.git_blob_sha1,"Release candidate changed: "+f.path);
}
const sql=expected.slice(0,3).map(p=>readFileSync(p,"utf8"));
assert.match(sql[0],/insert into hag_private\.admin_workspace_admission\(singleton,enabled\) values\(true,false\)/);
assert.deepEqual(sql.map(s=>(s.match(/perform hag_private\.workspace_assert_admission\(\)/g)||[]).length),[2,3,4]);
for(const [path,flag] of [["admin/workspace.mjs","WORKSPACE_RELEASE_ENABLED"],["admin/workspace-queue.mjs","QUEUE_RELEASE_ENABLED"],["admin/workspace-governance.mjs","GOVERNANCE_RELEASE_ENABLED"]]){
 assert.ok(readFileSync(path,"utf8").includes("export const "+flag+"=false;"));
}
console.log("PASS: pinned candidate file bytes, installation order, default false release flags and all nine server admission calls");
