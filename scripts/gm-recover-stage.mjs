// Offline reader for browser-encrypted staging; never connects to production.
import {webcrypto,createHash} from "node:crypto";
import {readFile,lstat,readdir,realpath,mkdir,writeFile} from "node:fs/promises";
import {resolve,join,dirname} from "node:path";
import {reconcileCapture,secret} from "./gm-document-backup.mjs";
import {pathToFileURL} from "node:url";
const enc=new TextEncoder(),UUID=/^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$/;
const fail=()=>{throw Error("Stage validation failed");};
async function file(root,name,max){const p=join(root,name),s=await lstat(p);if(!s.isFile()||s.isSymbolicLink()||s.size>max||dirname(await realpath(p))!==root)fail();return readFile(p);}
export async function recoverStage({archive,destination,passphrase,approved}){
 if(approved!==true||typeof passphrase!=="string"||passphrase.length<16||passphrase.length>1024)fail();
 const st=await lstat(archive);if(!st.isDirectory()||st.isSymbolicLink())fail();
 const root=await realpath(archive),dest=resolve(destination);if(dest===root||dest.startsWith(root+"/"))fail();
 const h=JSON.parse(await file(root,"header.json",1024));if(h.format!=="hag-stage-v1"||!["business","tax"].includes(h.library)||!UUID.test(h.capture)||!/^[a-f0-9]{64}$/.test(h.salt)||h.iterations!==600000)fail();
 const sub=webcrypto.subtle,material=await sub.importKey("raw",enc.encode(passphrase),"PBKDF2",false,["deriveKey"]),key=await sub.deriveKey({name:"PBKDF2",hash:"SHA-256",salt:Buffer.from(h.salt,"hex"),iterations:600000},material,{name:"AES-GCM",length:256},false,["decrypt"]);
 const open=async(label,name,max)=>{const b=await file(root,name,max+28);if(b.length<28)fail();return Buffer.from(await sub.decrypt({name:"AES-GCM",iv:b.subarray(0,12),additionalData:enc.encode("hag-stage-v1:"+h.library+":"+h.capture+":"+label),tagLength:128},key,b.subarray(12)));};
 const raw=await open("complete","complete.enc",4*1024*1024);let m;try{m=JSON.parse(raw.toString("utf8"));}finally{raw.fill(0);}
 if(m.before?.library!==h.library||m.after?.library!==h.library||m.source?.library!==h.library||!Array.isArray(m.files)||m.files.length>(h.library==="tax"?20:60)||!Array.isArray(m.source.documents)||m.source.documents.length!==m.files.length)fail();
 const names=new Set();for(const x of m.files){if(typeof x.name!=="string"||!x.name.endsWith(".pdf")||!UUID.test(x.name.slice(0,-4))||names.has(x.name)||!Number.isSafeInteger(x.size)||x.size<5||x.size>5242880||!/^[a-f0-9]{64}$/.test(x.sha256))fail();names.add(x.name);}
 const expected=["header.json","complete.enc",...[...names].map(n=>n.slice(0,-4)+".enc")].sort();if(JSON.stringify((await readdir(root)).sort())!==JSON.stringify(expected))fail();
 const read=async x=>{const b=await open(x.name,x.name.slice(0,-4)+".enc",5242880);if(b.length!==x.size||b.subarray(0,5).toString()!=="%PDF-"||createHash("sha256").update(b).digest("hex")!==x.sha256){b.fill(0);fail();}return b;};
 // Authenticate all files before creating any plaintext output.
 for(const x of m.files){const b=await read(x);b.fill(0);}
 await mkdir(dest,{mode:0o700});for(const n of ["source","before","after"])await mkdir(join(dest,n),{mode:0o700});
 for(const x of m.files){const b=await read(x);try{await writeFile(join(dest,"source",x.name),b,{flag:"wx",mode:0o600});}finally{b.fill(0);}}
 for(const n of ["source","before","after"])await writeFile(join(dest,n,"manifest.json"),JSON.stringify(m[n]),{flag:"wx",mode:0o600});
 return reconcileCapture(join(dest,"source"),join(dest,"before"),join(dest,"after"));
}

async function cli(){const args=process.argv.slice(2);if(args.length!==2)throw Error("Usage: ARCHIVE NEW_ENCRYPTED_LOCAL_DIRECTORY");const approved=await secret("Recovery writes plaintext to the selected encrypted local volume. Type RESTORE to confirm: ")==="RESTORE";if(!approved)throw Error("Cancelled");const passphrase=await secret("Staging passphrase (not echoed): ");console.log(JSON.stringify(await recoverStage({archive:args[0],destination:args[1],passphrase,approved})));}
if(process.argv[1]&&pathToFileURL(resolve(process.argv[1])).href===import.meta.url)cli().catch(()=>{console.error("Recovery not confirmed. Preserve the archive and any incomplete output; do not overwrite.");process.exitCode=1;});
