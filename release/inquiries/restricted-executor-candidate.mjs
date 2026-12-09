// Isolated fixed SQL capability map; never accepts arbitrary SQL or browser identity.
const statements=Object.freeze({ingress:Object.freeze({admit:["select hag_private.inquiry_runtime_admit($1::uuid,$2,$3,$4,$5,$6,$7) as value",7]}),worker:Object.freeze({claim:["select hag_private.inquiry_runtime_claim() as value",0],authorize:["select hag_private.inquiry_runtime_authorize($1::uuid,$2::bigint) as value",2],finish:["select hag_private.inquiry_runtime_finish($1::uuid,$2) as value",2]}),broker:Object.freeze({broker:["select hag_private.inquiry_runtime_broker($1::uuid,$2::bigint) as value",2]})});
export function restrictedStatement(kind,operation,args){
 if(!Object.hasOwn(statements,kind)||!Object.hasOwn(statements[kind],operation)||!Array.isArray(args)||args.length!==statements[kind][operation][1])throw Error("Inquiry capability denied");
 return {sql:statements[kind][operation][0],args:[...args]};
}
export function createRestrictedInquiryExecutor({mode,kind,query}){
 if(mode!=="isolated"||typeof query!=="function"||!Object.hasOwn(statements,kind))throw Error("Inquiry executor locked");
 return async(operation,args)=>{
  const s=restrictedStatement(kind,operation,args);
  const result=await query(s.sql,s.args);
  if(result?.rows?.length!==1||!Object.hasOwn(result.rows[0],"value"))throw Error("Inquiry database unavailable");
  return result.rows[0].value;
 };
}

// Historical disposable SQL fixture only. Direct hosted DB connections prohibited.
export function createHostedRestrictedInquiryExecutor(){throw Error('Direct inquiry database login prohibited');}
