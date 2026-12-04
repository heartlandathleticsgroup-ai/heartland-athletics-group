import assert from "node:assert/strict";
import {readFileSync,existsSync} from "node:fs";
const pages=["index.html","about/index.html","programs/index.html","events/index.html","gus-macker/index.html","enforcers/index.html"];
const assets=new Set();
for(const path of pages){
 const html=readFileSync(path,"utf8");
 assert.match(html,/photo-stories\.css\?v=1/);
 for(const m of html.matchAll(/<img\b[^>]*src="\/assets\/photos\/[^"]+"[^>]*>/g)){
  assert.match(m[0],/alt="[^"]+"/);assert.match(m[0],/width="\d+"/);assert.match(m[0],/height="\d+"/);assert.match(m[0],/loading="lazy"/);
  for(const p of m[0].matchAll(/\/assets\/photos\/[a-z0-9-]+\.webp/g))assets.add(p[0].slice(1));
 }
}
assert.equal(assets.size,28,"14 photos with two widths");
const missing=[...assets].filter(p=>!existsSync(p));
assert.equal(missing.length,0,"Photo publication blocked until all approved assets are uploaded: "+missing.join(", "));
for(const p of assets){
 const b=readFileSync(p);
 assert.equal(b.toString("ascii",0,4),"RIFF");assert.equal(b.toString("ascii",8,12),"WEBP");
 assert.ok(b.length<350000,"Photo exceeds budget: "+p);
 for(let i=12;i+8<=b.length;){
  const tag=b.toString("ascii",i,i+4),len=b.readUInt32LE(i+4);
  assert.ok(!["EXIF","XMP ","ICCP"].includes(tag),"Unexpected metadata: "+p);
  assert.ok(i+8+len<=b.length,"Invalid chunk");
  i+=8+len+(len%2);
 }
}
const enforcers=readFileSync("enforcers/index.html","utf8");
assert.match(enforcers,/Once an Enforcer, Always an Enforcer/);
assert.match(enforcers,/These teams are separate from H\.A\.G\. and the Enforcers/);
assert.match(readFileSync("gus-macker/index.html","utf8"),/Historical photo; not the 2027 tournament venue/);
console.log("PASS: responsive photo references, accessibility, size and metadata budget, historical context");
