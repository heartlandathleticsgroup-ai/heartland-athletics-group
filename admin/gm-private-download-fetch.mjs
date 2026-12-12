// Scope cache avoidance to authenticated private PDF reads. The existing SDK
// supplies Authorization/apikey; do not extract, log, or manufacture credentials.
const OBJECT=/^\/storage\/v1\/object\/(?:authenticated\/)?(?:hag-gm-documents-private|hag-gm-tax-private)\/[0-9a-f-]{36}\/[0-9a-f-]{36}\.pdf$/i;
export function privateDownloadFetch(base,{transport=globalThis.fetch.bind(globalThis),nonce=()=>globalThis.crypto.randomUUID()}={}){
 const origin=new URL(base).origin;
 return async(input,init)=>{
  const url=new URL(input instanceof Request?input.url:String(input),origin);
  const method=String(init?.method??(input instanceof Request?input.method:"GET")).toUpperCase();
  if(url.origin!==origin||!OBJECT.test(url.pathname)||!["GET","HEAD"].includes(method))return transport(input,init);
  const request=new Request(input,init),headers=new Headers(request.headers);
  for(const h of ["if-none-match","if-modified-since","if-match","if-unmodified-since","if-range"])headers.delete(h);
  url.searchParams.set("cacheNonce",nonce());
  const response=await transport(url.href,{method,headers,cache:"no-store",redirect:"error",credentials:request.credentials,mode:request.mode,signal:request.signal,referrerPolicy:"no-referrer"});
  if(response.status===304)throw Error("Private download authorization unverified: conditional response");
  return response;
 };
}
