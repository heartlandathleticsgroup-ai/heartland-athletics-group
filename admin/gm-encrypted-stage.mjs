// Browser WebCrypto staging candidate. No default destination or network.
export const ENCRYPTED_STAGING_RELEASED=false;
const enc=new TextEncoder(),MAX=5242880,MAX_MANIFEST=4*1024*1024,UUID=/^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$/;
const hex=b=>Array.from(b,x=>x.toString(16).padStart(2,"0")).join("");
export async function createEncryptedStage({library,passphrase,confirmation,destination,approved,crypto=globalThis.crypto}){
 if(approved!==true||!["business","tax"].includes(library)||typeof passphrase!=="string"||passphrase.length<16||passphrase.length>1024||passphrase!==confirmation||typeof destination?.writeNew!=="function")throw Error("Explicit approved staging required");
 const salt=crypto.getRandomValues(new Uint8Array(32)),capture=crypto.randomUUID();
 const material=await crypto.subtle.importKey("raw",enc.encode(passphrase),"PBKDF2",false,["deriveKey"]);
 const key=await crypto.subtle.deriveKey({name:"PBKDF2",hash:"SHA-256",salt,iterations:600000},material,{name:"AES-GCM",length:256},false,["encrypt"]);
 const seen=new Map();let state="open";
 const seal=async(label,bytes)=>{const iv=crypto.getRandomValues(new Uint8Array(12)),cipher=new Uint8Array(await crypto.subtle.encrypt({name:"AES-GCM",iv,additionalData:enc.encode("hag-stage-v1:"+library+":"+capture+":"+label),tagLength:128},key,bytes));const output=new Uint8Array(iv.length+cipher.length);output.set(iv);output.set(cipher,iv.length);return output;};
 await destination.writeNew("header.json",enc.encode(JSON.stringify({format:"hag-stage-v1",library,capture,salt:hex(salt),iterations:600000})));
 return {
  async stage(name,blob){
   if(state!=="open"||typeof name!=="string"||!name.endsWith(".pdf")||!UUID.test(name.slice(0,-4))||seen.has(name)||seen.size>=(library==="tax"?20:60)||!Number.isSafeInteger(blob?.size)||blob.size<5||blob.size>MAX)throw Error("Invalid stage");
   state="busy";let bytes;
   try{bytes=new Uint8Array(await blob.arrayBuffer());if(bytes.length!==blob.size)throw Error("File changed");if(new TextDecoder().decode(bytes.subarray(0,5))!=="%PDF-")throw Error("Invalid PDF");const digest=hex(new Uint8Array(await crypto.subtle.digest("SHA-256",bytes)));await destination.writeNew(name.slice(0,-4)+".enc",await seal(name,bytes));seen.set(name,{size:bytes.length,sha256:digest});state="open";}catch(e){state="failed";throw e;}finally{bytes?.fill(0);}
  },
  async complete({before,after,source}){
   if(state!=="open"||before?.library!==library||after?.library!==library||source!==after||!Array.isArray(after.documents)||after.documents.length!==seen.size)throw Error("Incomplete stage");
   const ids=new Set();for(const d of after.documents){if(ids.has(d.id)||seen.get(d.id+".pdf")?.size!==d.byte_size)throw Error("Missing or repeated file");ids.add(d.id);}
   state="busy";const bytes=enc.encode(JSON.stringify({before,after,source,files:[...seen].map(([name,v])=>({name,...v}))}));
   try{if(bytes.length>MAX_MANIFEST)throw Error("Manifest too large");await destination.writeNew("complete.enc",await seal("complete",bytes));state="closed";}catch(e){state="failed";throw e;}finally{bytes.fill(0);}
  }
 };
}
// User-selected parent and new random child; no normal downloads or plaintext writes.
// Browser filesystem API lacks atomic exclusive creation: use a private directory,
// never concurrently modify it, and fail on existing names. Actual device acceptance pending.
export async function chooseStageDirectory({picker=globalThis.showDirectoryPicker,crypto=globalThis.crypto,approved}){
 if(approved!==true||typeof picker!=="function")throw Error("Supported local directory picker required");
 const parent=await picker({mode:"readwrite"}),name="HAG-encrypted-stage-"+crypto.randomUUID();
 try{await parent.getDirectoryHandle(name);throw Error("Destination exists");}catch(e){if(e?.name!=="NotFoundError")throw e;}
 const child=await parent.getDirectoryHandle(name,{create:true});if((await child.entries().next()).done!==true)throw Error("Destination not empty");
 return {async writeNew(n,bytes){
  if(!/^(header\.json|complete\.enc|[a-f0-9-]{36}\.enc)$/.test(n))throw Error("Invalid filename");
  try{await child.getFileHandle(n);throw Error("File exists");}catch(e){if(e?.name!=="NotFoundError")throw e;}
  const h=await child.getFileHandle(n,{create:true}),w=await h.createWritable();try{await w.write(bytes);await w.close();}catch(e){try{await w.abort();}catch{}throw e;}
 }};
}
