'use client';
import React,{useRef,useState} from 'react';
import {useRouter} from 'next/navigation';
import {egvoxApi} from '@/lib/egvox-api';
import {useAppState} from '@/lib/hooks/useAppState';
import {EgvoXLogo} from '@/packages/design-system';
import {addressLabel,countryName,useConfiguredCountries,useCountryConfig,useLegalDocument,type AddressField,type CountryConfig} from '@/lib/global-config';
// Phase 19: country pickers, address fields, registration identifier labels, onboarding availability and the organization terms
// version all come from the FastAPI country configuration and published legal documents; the server re-validates everything.
const LEGACY_TERMS_VERSION='2026-11-26';
function Frame({title,description,children}:{title:string;description:string;children:React.ReactNode}){return <div className="mx-auto max-w-2xl px-4 py-10"><div className="space-y-6 rounded-2xl border border-[var(--egvox-border-default)] bg-[var(--egvox-bg-surface)] p-6 sm:p-8"><div className="flex items-center gap-3"><EgvoXLogo width={105}/><div><h1 className="text-xl font-bold">{title}</h1><p className="text-xs text-[var(--egvox-text-muted)]">{description}</p></div></div>{children}</div></div>;}
function Field({label,value,onChange,required=true}:{label:string;value:string;onChange:(v:string)=>void;required?:boolean}){return <label className="block text-xs font-semibold">{label}<input required={required} value={value} onChange={e=>onChange(e.target.value)} className="mt-1 w-full rounded-xl border border-[var(--egvox-border-default)] bg-[var(--egvox-bg-canvas)] px-3 py-2.5 text-sm"/></label>;}
const selectCls="mt-1 w-full rounded-xl border border-[var(--egvox-border-default)] bg-[var(--egvox-bg-canvas)] px-3 py-2.5 text-sm";

/** Configured countries plus "another country" (ISO code) — every other country follows the platform default configuration. */
function CountryPicker({value,onChange,locale}:{value:string;onChange:(v:string)=>void;locale:string}){
 const id=locale==='id';const {items,error}=useConfiguredCountries();const [other,setOther]=useState(false);
 const known=(items||[]).some(c=>c.country_code===value);
 const showOther=other||(items!==null&&!known&&value!=='');
 return <div className="space-y-2"><label className="block text-xs font-semibold">{id?'Negara':'Country'}
  <select value={showOther?'__other':value} onChange={e=>{if(e.target.value==='__other'){setOther(true);onChange('');}else{setOther(false);onChange(e.target.value);}}} className={selectCls}>
   {(items||[]).map(c=><option key={c.country_code} value={c.country_code}>{countryName(c,locale)}</option>)}
   <option value="__other">{id?'Negara lain (kode ISO)':'Another country (ISO code)'}</option>
  </select></label>
  {showOther?<Field label={id?'Kode negara ISO 3166 (2 huruf)':'ISO 3166 country code (2 letters)'} value={value} onChange={v=>onChange(v.replace(/[^a-zA-Z]/g,'').slice(0,2).toUpperCase())}/>:null}
  {error?<p role="alert" className="text-xs text-red-600">{id?'Daftar negara tidak dapat dimuat: ':'Countries could not be loaded: '}{error}</p>:null}
 </div>;
}
function ClosedNotice({cfg,locale}:{cfg:CountryConfig|null;locale:string}){
 if(!cfg||cfg.onboarding_status==='open')return null;const id=locale==='id';
 return <p role="status" className="rounded-xl border border-amber-300 bg-amber-50 p-3 text-xs text-amber-900 dark:border-amber-700 dark:bg-amber-950/40 dark:text-amber-200">{id?'Pendaftaran untuk negara ini belum dibuka. Silakan hubungi tim EgvoX.':'Onboarding for this country is not open yet. Please contact the EgvoX team.'}</p>;
}

export const FreelancerIdentityOnboarding:React.FC=()=>{
 const router=useRouter();const verificationKey=useRef<string|undefined>(undefined);const {locale}=useAppState();const id=locale==='id';const [roles,setRoles]=useState<string[]>(['freelancer_contributor']);const [country,setCountry]=useState('ID');const [city,setCity]=useState('');const [bio,setBio]=useState('');const [error,setError]=useState('');const [busy,setBusy]=useState(false);
 const {cfg}=useCountryConfig(country);
 const toggle=(v:string)=>{verificationKey.current=undefined;setRoles(old=>old.includes(v)?old.filter(x=>x!==v):[...old,v]);};
 const submit=async(e:React.FormEvent)=>{e.preventDefault();setBusy(true);setError('');try{await egvoxApi('/onboarding/freelancer',{method:'POST',body:JSON.stringify({persona_roles:roles,country_code:country,city,bio})});await egvoxApi('/verification/submissions',{method:'POST',headers:{'Idempotency-Key':verificationKey.current||(verificationKey.current=crypto.randomUUID())},body:JSON.stringify({subject_type:'freelancer',case_type:'identity_and_capability',notes:bio})});router.replace('/workspace');}catch(e){setError(e instanceof Error?e.message:'Onboarding failed');}finally{setBusy(false);}};
 const closed=cfg?.onboarding_status==='closed';
 return <Frame title={id?'Onboarding Freelancer':'Freelancer onboarding'} description={id?'Pilih persona. Verifikasi tetap menunggu review.':'Choose your persona. Verification remains pending review.'}><form onSubmit={submit} className="space-y-4"><div className="space-y-2 text-sm">{[['freelancer_contributor','Video Contributor'],['freelancer_annotator','Data Annotator'],['freelancer_qa_specialist','QA Specialist']].map(([v,l])=><label key={v} className="flex items-center gap-2"><input type="checkbox" checked={roles.includes(v)} onChange={()=>toggle(v)}/>{l}</label>)}</div><CountryPicker locale={locale} value={country} onChange={v=>{verificationKey.current=undefined;setCountry(v);}}/><ClosedNotice cfg={cfg} locale={locale}/><Field label={id?'Kota':'City'} value={city} onChange={v=>{verificationKey.current=undefined;setCity(v);}}/><label className="block text-xs font-semibold">{id?'Ringkasan profil':'Profile summary'}<textarea value={bio} onChange={e=>{verificationKey.current=undefined;setBio(e.target.value);}} maxLength={2000} rows={4} className="mt-1 w-full rounded-xl border border-[var(--egvox-border-default)] bg-[var(--egvox-bg-canvas)] p-3 text-sm"/></label>{error&&<p role="alert" className="text-xs text-red-600">{error}</p>}<button disabled={busy||roles.length===0||closed||country.length!==2} className="h-11 w-full rounded-xl bg-[#027F86] text-sm font-semibold text-white disabled:opacity-50">{busy?'...':id?'Simpan & ajukan verifikasi':'Save and submit verification'}</button></form></Frame>;
};

export const OrganizationIdentityOnboarding:React.FC<{kind:'vendor'|'enterprise'}>=({kind})=>{
 const router=useRouter();const verificationKey=useRef<string|undefined>(undefined);const {locale}=useAppState();const id=locale==='id';const [v,setV]=useState({legal_name:'',trading_name:'',country_code:'ID',registration_identifier:'',website:'',business_email:'',industry:'',contact_person:'',authorized_representative:'',business_purpose:''});
 const [address,setAddress]=useState<Partial<Record<AddressField,string>>>({});
 const [error,setError]=useState('');const [busy,setBusy]=useState(false);const [termsAccepted,setTermsAccepted]=useState(false);const set=(k:keyof typeof v,value:string)=>{verificationKey.current=undefined;setV(old=>({...old,[k]:value}));};
 const {cfg,error:cfgError}=useCountryConfig(v.country_code);
 const terms=useLegalDocument('organization_terms',v.country_code,locale);
 const termsVersion=terms?terms.version:LEGACY_TERMS_VERSION;
 const regLabel=cfg?(id?cfg.registration_label_id:cfg.registration_label_en):(id?'Nomor registrasi / pajak':'Registration / tax identifier');
 const fields:[keyof typeof v,string][]=[['legal_name',id?'Nama legal perusahaan':'Legal company name'],['trading_name',id?'Nama dagang':'Trading name'],['registration_identifier',regLabel],['website','Website'],['business_email',id?'Email bisnis':'Business email'],['industry',id?'Industri':'Industry'],['contact_person',id?'Contact person':'Contact person'],['authorized_representative',id?'Perwakilan berwenang':'Authorized representative']];
 const addressPayload=()=>{const out:Record<string,string>={};for(const f of cfg?.address_format.fields||[]){const val=(address[f]||'').trim();if(val)out[f]=val;}return out;};
 const submit=async(e:React.FormEvent)=>{e.preventDefault();setBusy(true);setError('');try{const result=await egvoxApi<{id:string}>('/onboarding/organizations',{method:'POST',body:JSON.stringify({...v,trading_name:v.trading_name.trim()||null,website:v.website.trim()||null,address:addressPayload(),kind,terms_accepted:termsAccepted,terms_version:termsVersion})});await egvoxApi('/organizations/'+result.id+'/context',{method:'POST'});await egvoxApi('/verification/submissions',{method:'POST',headers:{'Idempotency-Key':verificationKey.current||(verificationKey.current=crypto.randomUUID())},body:JSON.stringify({subject_type:'organization',subject_id:result.id,case_type:'organization_legal_identity',notes:v.business_purpose})});router.replace('/account/organizations');}catch(e){setError(e instanceof Error?e.message:'Organization onboarding failed');}finally{setBusy(false);}};
 const closed=cfg?.onboarding_status==='closed';
 return <Frame title={kind==='vendor'?(id?'Onboarding Vendor':'Vendor onboarding'):(id?'Onboarding Enterprise':'Enterprise onboarding')} description={id?'Pengajuan organisasi belum berarti terverifikasi atau boleh mempublikasikan katalog.':'Submission does not mean verified status or public catalog publishing access.'}><form onSubmit={submit} className="grid gap-4 sm:grid-cols-2">
  <div className="sm:col-span-2"><CountryPicker locale={locale} value={v.country_code} onChange={x=>{set('country_code',x);setAddress({});}}/></div>
  <div className="sm:col-span-2"><ClosedNotice cfg={cfg} locale={locale}/>{cfgError?<p role="alert" className="text-xs text-red-600">{cfgError}</p>:null}</div>
  {fields.map(([k,label])=><Field key={k} label={label} value={v[k]} onChange={x=>set(k,x)} required={k!=='trading_name'&&k!=='website'}/>)}
  {cfg?<fieldset className="sm:col-span-2 grid gap-4 sm:grid-cols-2"><legend className="mb-2 text-xs font-semibold">{id?'Alamat bisnis':'Business address'}</legend>{cfg.address_format.fields.map(f=><div key={f} className={f==='line1'||f==='line2'?'sm:col-span-2':''}><Field label={addressLabel(cfg,f,locale)} value={address[f]||''} required={cfg.address_format.required.includes(f)} onChange={x=>{verificationKey.current=undefined;setAddress(old=>({...old,[f]:x}));}}/></div>)}</fieldset>:null}
  <label className="sm:col-span-2 block text-xs font-semibold">{id?'Tujuan bisnis':'Business purpose'}<textarea required minLength={10} value={v.business_purpose} onChange={e=>set('business_purpose',e.target.value)} rows={4} className="mt-1 w-full rounded-xl border border-[var(--egvox-border-default)] bg-[var(--egvox-bg-canvas)] p-3 text-sm"/></label>
  {terms?<details className="sm:col-span-2 rounded-xl border border-[var(--egvox-border-default)] p-3 text-xs"><summary className="cursor-pointer font-semibold">{terms.title} · {id?'versi':'version'} {terms.version}</summary><div className="mt-2 max-h-64 overflow-y-auto whitespace-pre-wrap text-[var(--egvox-text-secondary)]" dir="auto">{terms.body}</div></details>:null}
  <label className="sm:col-span-2 flex items-start gap-2 text-xs"><input type="checkbox" required checked={termsAccepted} onChange={e=>{verificationKey.current=undefined;setTermsAccepted(e.target.checked);}} className="mt-0.5"/><span>{terms?(id?`Saya menyetujui ${terms.title} (versi ${terms.version}) dan menyatakan informasi yang diberikan benar.`:`I accept the ${terms.title} (version ${terms.version}) and confirm the information provided is accurate.`):(id?'Saya menyetujui ketentuan organisasi EgvoX dan menyatakan informasi yang diberikan benar.':'I accept the EgvoX organization terms and confirm the information provided is accurate.')}</span></label>
  {error&&<p role="alert" className="sm:col-span-2 text-xs text-red-600">{error}</p>}
  <button disabled={busy||closed||!cfg||terms===undefined} className="sm:col-span-2 h-11 rounded-xl bg-[#027F86] text-sm font-semibold text-white disabled:opacity-50">{busy?'...':id?'Kirim pengajuan organisasi':'Submit organization application'}</button></form></Frame>;
};
