// Local-only directory preflight. Does not invoke tools, contact servers or prove disk encryption.
import {lstat,realpath,statfs} from "node:fs/promises";import {resolve,dirname} from "node:path";import {pathToFileURL} from "node:url";
export async function localPreflight({workspace,expectedBytes,approvedPrivateEncryptedVolume,approvedIndependentCopy}){
 if(approvedPrivateEncryptedVolume!==true||approvedIndependentCopy!==true||!Number.isSafeInteger(expectedBytes)||expectedBytes<1||expectedBytes>16*1024*1024*1024)throw Error("Owner assertions and bounded capacity estimate required");
 const s=await lstat(workspace);if(!s.isDirectory()||s.isSymbolicLink()||(s.mode&0o077)!==0||typeof process.getuid==="function"&&s.uid!==process.getuid())throw Error("Private owner directory required");
 const p=await realpath(workspace);if(p!==resolve(workspace)||/\/(?:Library\/Mobile Documents|Library\/CloudStorage|Dropbox|OneDrive|Google Drive)(?:\/|$)/i.test(p))throw Error("Use a direct non-synced local path");
 const fs=await statfs(p,{bigint:true});const free=fs.bavail*fs.bsize,needed=BigInt(expectedBytes)*4n;if(free<needed)throw Error("Insufficient capacity for staged source, archive and rehearsal");
 if(Number(process.versions.node.split(".")[0])<20)throw Error("Node 20 or newer required");
 return {ok:true,privateDirectoryMode:true,capacitySufficient:true,ownerAssertionsRecorded:true,physicalEncryptionVerified:false,independentDeviceVerified:false,productionCaptureAuthorized:false};
}
if(process.argv[1]&&pathToFileURL(resolve(process.argv[1])).href===import.meta.url){const [workspace,bytes,ack,copy,...rest]=process.argv.slice(2);if(rest.length)process.exitCode=1;else localPreflight({workspace,expectedBytes:Number(bytes),approvedPrivateEncryptedVolume:ack==="PRIVATE_ENCRYPTED_LOCAL",approvedIndependentCopy:copy==="INDEPENDENT_COPY"}).then(r=>console.log(JSON.stringify(r))).catch(()=>{console.error("Local preflight not confirmed; no changes made.");process.exitCode=1;});}
