// Fixed QR version 4-M, byte mode, mask 0. No external QR service.
function multiply(a,b){
 let r=0;
 for(;b;b>>=1){
  if(b&1)r^=a;
  a=(a<<1)^((a&128)?0x11d:0);
 }
 return r;
}
function parity(data){
 let poly=[1],root=1;
 for(let i=0;i<18;i++){
  const next=[...poly,0];
  poly.forEach((x,j)=>next[j+1]^=multiply(x,root));
  poly=next;root=multiply(root,2);
 }
 const work=[...data,...Array(18).fill(0)];
 for(let i=0;i<data.length;i++){
  const factor=work[i];
  poly.forEach((x,j)=>work[i+j]^=multiply(x,factor));
 }
 return work.slice(-18);
}
export function matrix(text){
 const bytes=new TextEncoder().encode(text);
 if(bytes.length>62)throw RangeError("QR data too long");
 const bits=[],put=(v,n)=>{for(let i=n-1;i>=0;i--)bits.push((v>>i)&1);};
 put(4,4);put(bytes.length,8);
 for(const b of bytes)put(b,8);
 put(0,4);
 for(let i=0;bits.length<512;i++)put(i%2?17:236,8);
 const data=Array.from({length:64},(_,i)=>bits.slice(i*8,i*8+8).reduce((v,b)=>v*2+b,0));
 bits.length=0;
 const a=data.slice(0,32),b=data.slice(32);
 for(const [left,right] of [[a,b],[parity(a),parity(b)]]){
  left.forEach((x,i)=>{put(x,8);put(right[i],8);});
 }
 const m=Array.from({length:33},()=>Array(33).fill(null));
 for(let i=0;i<33;i++)m[6][i]=m[i][6]=1-i%2;
 for(const [x,y] of [[3,3],[29,3],[3,29],[26,26]]){
  const align=x===26,r=align?2:4;
  for(let j=-r;j<=r;j++)for(let i=-r;i<=r;i++){
   const d=Math.max(Math.abs(i),Math.abs(j));
   if(m[y+j]&&x+i>=0&&x+i<33)m[y+j][x+i]=Number(align?d!==1:d!==2&&d!==4);
  }
 }
 for(let i=0;i<15;i++){
  const v=(0x5412>>i)&1;
  if(i<8)m[i<6?i:i+1][8]=m[8][32-i]=v;
  else m[8][i===8?7:14-i]=m[i+18][8]=v;
 }
 m[25][8]=1;
 let k=0,up=true;
 for(let right=32;right>0;right-=2){
  if(right===6)right--;
  for(let row=0;row<33;row++){
   const y=up?32-row:row;
   for(const x of [right,right-1])if(m[y][x]===null)m[y][x]=(bits[k++]??0)^Number((x+y)%2===0);
  }
  up=!up;
 }
 return m;
}
export function shortcuts(c,apple=false){
 if(c?.number!=="+18339470815"||c.expiresMinutes!==15||typeof c.command!=="string"||!/^JOIN [0-9a-f]{24}$/.test(c.command))throw Error("Invalid confirmation");
 return {href:"sms:"+c.number+(apple?"&":"?")+"body="+encodeURIComponent(c.command),qr:"SMSTO:"+c.number+":"+c.command};
}

export function present(doc,c,deadline){
 const win=doc.defaultView,nav=win.navigator;
 const apple=/iPhone|iPad|iPod/.test(nav.userAgent)||(nav.platform==="MacIntel"&&nav.maxTouchPoints>1);
 const {href,qr}=shortcuts(c,apple);
 const el=id=>doc.getElementById(id);
 const panel=el("join-panel"),link=el("join-open"),canvas=el("join-image"),copy=el("join-copy");
 const ctx=canvas.getContext("2d");
 if(ctx){
  ctx.fillStyle="#fff";ctx.fillRect(0,0,246,246);ctx.fillStyle="#000";
  matrix(qr).forEach((row,y)=>row.forEach((bit,x)=>{if(bit)ctx.fillRect((x+4)*6,(y+4)*6,6,6);}));
 }else el("join-scan").hidden=true;
 link.href=href;
 el("join-message").textContent=c.command;
 copy.onclick=async()=>{
  try{await nav.clipboard.writeText(c.command);copy.textContent="Copied";}
  catch{copy.textContent="Select and copy the text above";}
 };
 const status=el("release-status");
 function expire(){
  if(Date.now()<deadline)return;
  link.removeAttribute("href");copy.onclick=null;
  el("join-message").textContent="";
  ctx?.clearRect(0,0,246,246);
  panel.hidden=true;status.hidden=false;
  status.textContent="This confirmation window has ended. If you haven’t confirmed, start a new signup.";
  doc.removeEventListener("visibilitychange",expire);
 }
 link.onclick=e=>{if(Date.now()>=deadline){e.preventDefault();expire();}};
 status.textContent="";status.hidden=true;
 el("subscriber-form").hidden=true;
 panel.hidden=false;el("join-heading").focus();
 doc.addEventListener("visibilitychange",expire);
 win.setTimeout(expire,Math.max(0,deadline-Date.now()+50));
 expire();
}
