// Real-time Chrome DevTools pipe, no external driver, dependency, or network debugger.
// Keep the same offline fixture and exact pass marker; fail closed on crash or timeout.
import {spawn} from "node:child_process";
const [browser,profile,url]=process.argv.slice(2);
if(!browser||!profile||url!=="http://127.0.0.1:18765/tests/staff-access-browser.html")throw Error("Invalid fixture invocation");
const chrome=spawn(browser,["--headless","--no-sandbox","--disable-gpu","--disable-dev-shm-usage","--disable-background-networking","--disable-component-update","--disable-sync","--no-first-run","--no-default-browser-check","--no-proxy-server","--host-resolver-rules=MAP * ~NOTFOUND, EXCLUDE 127.0.0.1, EXCLUDE localhost","--user-data-dir="+profile,"--remote-debugging-pipe","about:blank"],{stdio:["ignore","ignore","ignore","pipe","pipe"]});
const input=chrome.stdio[3],output=chrome.stdio[4];
let seq=0,buffer="",closed=false;const pending=new Map();
const fail=error=>{closed=true;for(const {reject,timer} of pending.values()){clearTimeout(timer);reject(error);}pending.clear();};
chrome.on("error",fail);chrome.on("exit",(code,signal)=>fail(Error("Browser exited: "+(code??signal))));input.on("error",fail);output.on("error",fail);
output.setEncoding("utf8");output.on("data",chunk=>{buffer+=chunk;let end;while((end=buffer.indexOf("\0"))!==-1){const raw=buffer.slice(0,end);buffer=buffer.slice(end+1);let m;try{m=JSON.parse(raw);}catch{fail(Error("Invalid browser response"));return;}const p=pending.get(m.id);if(!p)continue;pending.delete(m.id);clearTimeout(p.timer);if(m.error)p.reject(Error("Browser command failed: "+p.method));else p.resolve(m.result);}});
function send(method,params={},sessionId){if(closed)return Promise.reject(Error("Browser closed"));return new Promise((resolve,reject)=>{const id=++seq;const timer=setTimeout(()=>{pending.delete(id);reject(Error("Browser command timed out: "+method));},15000);pending.set(id,{resolve,reject,timer,method});input.write(JSON.stringify({id,method,params,...(sessionId?{sessionId}:{})})+"\0");});}
try{
 const {targetId}=await send("Target.createTarget",{url:"about:blank"});
 const {sessionId}=await send("Target.attachToTarget",{targetId,flatten:true});
 await send("Page.enable",{},sessionId);
 const nav=await send("Page.navigate",{url},sessionId);if(nav.errorText)throw Error("Fixture navigation failed: "+nav.errorText);
 const until=Date.now()+60000;
 while(Date.now()<until){
  const r=await send("Runtime.evaluate",{expression:"document.querySelector('#result')?.textContent ?? ''",returnByValue:true},sessionId);
  const value=r.result?.value;
  if(value==="PASS_STAFF_BROWSER"){console.log(value);break;}
  if(typeof value==="string"&&value.startsWith("FAIL "))throw Error(value);
  await new Promise(resolve=>setTimeout(resolve,100));
  if(Date.now()>=until)throw Error("Browser fixture did not report completion");
 }
 // Avoid accepting a loop that exited without the exact positive marker.
 const final=await send("Runtime.evaluate",{expression:"document.querySelector('#result')?.textContent ?? ''",returnByValue:true},sessionId);
 if(final.result?.value!=="PASS_STAFF_BROWSER")throw Error("Missing exact browser pass marker");
}finally{chrome.kill("SIGKILL");fail(Error("Browser finished"));}
