// Review-only runtime driver. No environment lookup, default credentials, or network
// activity on import. The locked entrypoints never call this factory.
import {SMS_POOLER_HOST,verifyExistingCa} from './existing-config-candidate.mjs';
export const SMS_POSTGRES_RUNTIME_UNLOCKED=false;
const roles=Object.freeze({inbound:"hag_sms_inbound",receipts:"hag_sms_receipts"});
const project="unrqbfngcgvqnytxbtgj";
export function postgresOptions({mode,lane,host,password,ca}){
 const role=Object.hasOwn(roles,lane)?roles[lane]:null;
 if(!role||typeof password!=="string"||password.length<16||password.length>512)throw Error("Invalid SMS database configuration");
 const common={database:"postgres",password,max:1,prepare:false,fetch_types:false,connect_timeout:3,idle_timeout:2};
 if(mode==="hosted-review"){
  if(host!==SMS_POOLER_HOST||/[\x00-\x1f\x7f]/.test(password))throw Error('Invalid verified pooler configuration');
  verifyExistingCa(ca);
  return {...common,host,port:6543,username:role+"_login."+project,ssl:{ca,rejectUnauthorized:true,servername:host}};
 }
 // Synthetic CI lane, never a production host or real credential.
 if(mode==="isolated-acceptance"&&host==="127.0.0.1"&&password==="fixture-only-not-production")return {...common,host,port:5432,database:"hag_sms_readiness",username:role+"_login",ssl:false};
 throw Error("SMS database runtime locked");
}
export function createPostgresTransaction({driver,...config}){
 if(typeof driver!=="function")throw Error("Invalid PostgreSQL driver");
 const options=postgresOptions(config);
 return async callback=>{
  if(typeof callback!=="function")throw Error("Invalid transaction callback");
  const sql=driver(options);let timer,active=true,busy=false,ended=false;
  const close=async()=>{if(!ended){ended=true;await sql.end({timeout:0});}};
  const timeout=new Promise((_,reject)=>{timer=setTimeout(()=>{active=false;void close().catch(()=>{});reject(Error("Database deadline"));},6000);});
  try{
   const work=sql.begin(async tx=>{
    const query=async(statement,args)=>{
     if(!active||busy||typeof statement!=="string"||!Array.isArray(args))throw Error("Invalid transaction query");
     busy=true;
     try{return {rows:Array.from(await tx.unsafe(statement,args,{prepare:false}))};}
     finally{busy=false;}
    };
    try{return await callback(query);}
    finally{active=false;}
   });
   return await Promise.race([work,timeout]);
  }catch{throw Error("SMS database transaction failed or outcome uncertain");}
  finally{clearTimeout(timer);active=false;await close();}
 };
}
