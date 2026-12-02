'use client';
import React,{useRef,useState} from 'react';
import {useRouter} from 'next/navigation';
import {egvoxApi} from '@/lib/egvox-api';
import {useAppState} from '@/lib/hooks/useAppState';
import {EgvoXLogo} from '@/packages/design-system';
import {addressLabel,useCountryConfig,useLegalDocument,type AddressField,type CountryConfig} from '@/lib/global-config';
import {ActivityPicker,ChipGroup,CountrySelect,SingleSelect} from '@/apps/web/shared/OnboardingFields';
import * as O from '@/lib/onboarding-options';
// Phase 19: country pickers, address fields, registration identifier labels, onboarding availability and the organization terms
// version all come from the FastAPI country configuration and published legal documents; the server re-validates everything.
const LEGACY_TERMS_VERSION='2026-11-26';
function Frame({title,description,children}:{title:string;description:string;children:React.ReactNode}){return <div className="mx-auto max-w-2xl px-4 py-10"><div className="space-y-6 rounded-2xl border border-[var(--egvox-border-default)] bg-[var(--egvox-bg-surface)] p-6 sm:p-8"><div className="flex items-center gap-3"><EgvoXLogo width={105}/><div><h1 className="text-xl font-bold">{title}</h1><p className="text-xs text-[var(--egvox-text-muted)]">{description}</p></div></div>{children}</div></div>;}
function Field({label,value,onChange,required=true}:{label:string;value:string;onChange:(v:string)=>void;required?:boolean}){return <label className="block text-xs font-semibold">{label}<input required={required} value={value} onChange={e=>onChange(e.target.value)} className="mt-1 w-full rounded-xl border border-[var(--egvox-border-default)] bg-[var(--egvox-bg-canvas)] px-3 py-2.5 text-sm"/></label>;}

function ClosedNotice({cfg,locale}:{cfg:CountryConfig|null;locale:string}){
 if(!cfg||cfg.onboarding_status==='open')return null;const id=locale==='id';
 return <p role="status" className="rounded-xl border border-amber-300 bg-amber-50 p-3 text-xs text-amber-900 dark:border-amber-700 dark:bg-amber-950/40 dark:text-amber-200">{id?'Pendaftaran untuk negara ini belum dibuka. Silakan hubungi tim EgvoX.':'Onboarding for this country is not open yet. Please contact the EgvoX team.'}</p>;
}

function Section({title,children}:{title:string;children:React.ReactNode}){return <section className="space-y-3 rounded-xl border border-[var(--egvox-border-default)] p-4"><h2 className="text-sm font-bold">{title}</h2>{children}</section>;}
const intOrNull=(v:string)=>{const n=parseInt(v,10);return Number.isFinite(n)?n:null;};
const PERSONAS:[string,string,string][]=[['freelancer_contributor','Egocentric Video Contributor','Kontributor Video Egosentris'],['freelancer_annotator','Data Annotator','Data Annotator'],['freelancer_qa_specialist','QA Specialist','QA Specialist']];

export const FreelancerIdentityOnboarding:React.FC=()=>{
 const router=useRouter();const [verificationKey,setVerificationKey]=useState<string|undefined>(undefined);const {locale}=useAppState();const id=locale==='id';const [roles,setRoles]=useState<string[]>(['freelancer_contributor']);const [country,setCountry]=useState('');const [city,setCity]=useState('');const [bio,setBio]=useState('');const [error,setError]=useState('');const [busy,setBusy]=useState(false);
 const [activities,setActivities]=useState<string[]>([]);const [languages,setLanguages]=useState<string[]>([]);const [hours,setHours]=useState('');
 const [devices,setDevices]=useState<string[]>([]);const [models,setModels]=useState('');const [phone,setPhone]=useState('');const [mounts,setMounts]=useState<string[]>([]);const [res,setRes]=useState('');const [fps,setFps]=useState('');const [features,setFeatures]=useState<string[]>([]);const [envs,setEnvs]=useState<string[]>([]);
 const [annTypes,setAnnTypes]=useState<string[]>([]);const [tools,setTools]=useState<string[]>([]);const [annYears,setAnnYears]=useState('');
 const [qaTypes,setQaTypes]=useState<string[]>([]);const [qaYears,setQaYears]=useState('');
 const {cfg}=useCountryConfig(country);
 const reset=()=>setVerificationKey(undefined);
 const ch=<T,>(f:(v:T)=>void)=>(v:T)=>{reset();f(v);};
 const toggle=(v:string)=>{reset();setRoles(old=>old.includes(v)?old.filter(x=>x!==v):[...old,v]);};
 const isC=roles.includes('freelancer_contributor'),isA=roles.includes('freelancer_annotator'),isQ=roles.includes('freelancer_qa_specialist');
 const capabilities=()=>({activity_slugs:activities,languages,weekly_hours:intOrNull(hours),
  capture:isC?{device_types:devices,device_models:models.split(',').map(m=>m.trim()).filter(Boolean).slice(0,6),phone_platform:devices.includes('smartphone')&&phone?phone:null,mounts,max_resolution:res||null,max_frame_rate:fps||null,features,environments:envs}:{},
  annotation:isA?{annotation_types:annTypes,tools,experience_years:intOrNull(annYears)}:{},
  qa:isQ?{review_types:qaTypes,experience_years:intOrNull(qaYears)}:{}});
 const submit=async(e:React.FormEvent)=>{e.preventDefault();setBusy(true);setError('');const key=verificationKey||crypto.randomUUID();setVerificationKey(key);try{await egvoxApi('/onboarding/freelancer',{method:'POST',body:JSON.stringify({persona_roles:roles,country_code:country,city,bio,capabilities:capabilities()})});await egvoxApi('/verification/submissions',{method:'POST',headers:{'Idempotency-Key':key},body:JSON.stringify({subject_type:'freelancer',case_type:'identity_and_capability',notes:bio})});router.replace('/workspace');}catch(e){setError(e instanceof Error?e.message:'Onboarding failed');}finally{setBusy(false);}};
 const closed=cfg?.onboarding_status==='closed';
 const numCls="mt-1 w-full rounded-xl border border-[var(--egvox-border-default)] bg-[var(--egvox-bg-canvas)] px-3 py-2.5 text-sm";
 return <Frame title={id?'Onboarding Freelancer':'Freelancer onboarding'} description={id?'Pilih persona dan lengkapi kapabilitas Anda. Verifikasi tetap menunggu review.':'Choose your persona and describe your capabilities. Verification remains pending review.'}><form onSubmit={submit} className="space-y-4">
  <Section title={id?'Persona':'Persona'}><div className="space-y-2 text-sm">{PERSONAS.map(([v,en,idl])=><label key={v} className="flex items-center gap-2"><input type="checkbox" checked={roles.includes(v)} onChange={()=>toggle(v)}/>{id?idl:en}</label>)}</div></Section>
  <Section title={id?'Lokasi & profil':'Location & profile'}>
   <CountrySelect locale={locale} label={id?'Negara':'Country'} value={country} onChange={ch(setCountry)}/><ClosedNotice cfg={cfg} locale={locale}/>
   <Field label={id?'Kota':'City'} value={city} onChange={ch(setCity)}/>
   <ChipGroup locale={locale} title={id?'Bahasa yang dikuasai':'Languages you work in'} options={O.LANGUAGES} value={languages} onChange={ch(setLanguages)}/>
   <label className="block text-xs font-semibold">{id?'Ketersediaan per minggu (jam, opsional)':'Weekly availability (hours, optional)'}<input type="number" min={1} max={80} value={hours} onChange={e=>{reset();setHours(e.target.value);}} className={numCls}/></label>
   <label className="block text-xs font-semibold">{id?'Ringkasan profil':'Profile summary'}<textarea value={bio} onChange={e=>{reset();setBio(e.target.value);}} maxLength={2000} rows={4} className="mt-1 w-full rounded-xl border border-[var(--egvox-border-default)] bg-[var(--egvox-bg-canvas)] p-3 text-sm"/></label>
  </Section>
  <Section title={id?'Kategori aktivitas':'Activity categories'}><ActivityPicker locale={locale} title={id?'Aktivitas yang dapat Anda rekam, anotasi, atau review':'Activities you can capture, annotate or review'} value={activities} onChange={ch(setActivities)}/></Section>
  {isC?<Section title={id?'Perangkat & perekaman (Kontributor Video)':'Devices & capture (Video Contributor)'}>
   <ChipGroup locale={locale} title={id?'Jenis perangkat':'Device types'} options={O.DEVICE_TYPES} value={devices} onChange={ch(setDevices)}/>
   {devices.includes('smartphone')?<SingleSelect locale={locale} title={id?'Platform smartphone':'Smartphone platform'} options={O.PHONE_PLATFORMS} value={phone} onChange={ch(setPhone)} placeholder={id?'Pilih platform':'Select platform'}/>:null}
   <label className="block text-xs font-semibold">{id?'Model perangkat (pisahkan dengan koma, maks. 6)':'Device models (comma-separated, max 6)'}<input value={models} maxLength={500} onChange={e=>{reset();setModels(e.target.value);}} placeholder={id?'mis. iPhone 15 Pro, GoPro HERO12':'e.g. iPhone 15 Pro, GoPro HERO12'} className={numCls}/></label>
   <ChipGroup locale={locale} title={id?'Dudukan / pemasangan kamera':'Mounts'} options={O.MOUNTS} value={mounts} onChange={ch(setMounts)}/>
   <div className="grid gap-3 sm:grid-cols-2"><SingleSelect locale={locale} title={id?'Resolusi maksimum':'Maximum resolution'} options={O.RESOLUTIONS} value={res} onChange={ch(setRes)} placeholder={id?'Pilih':'Select'}/><SingleSelect locale={locale} title={id?'Frame rate maksimum':'Maximum frame rate'} options={O.FRAME_RATES} value={fps} onChange={ch(setFps)} placeholder={id?'Pilih':'Select'}/></div>
   <ChipGroup locale={locale} title={id?'Fitur perekaman':'Capture features'} options={O.CAPTURE_FEATURES} value={features} onChange={ch(setFeatures)}/>
   <ChipGroup locale={locale} title={id?'Lingkungan yang dapat diakses':'Environments you can access'} options={O.ENVIRONMENTS} value={envs} onChange={ch(setEnvs)}/>
  </Section>:null}
  {isA?<Section title={id?'Keahlian anotasi (Data Annotator)':'Annotation skills (Data Annotator)'}>
   <ChipGroup locale={locale} title={id?'Jenis anotasi':'Annotation types'} options={O.ANNOTATION_TYPES} value={annTypes} onChange={ch(setAnnTypes)}/>
   <ChipGroup locale={locale} title={id?'Tools anotasi yang dikuasai':'Annotation tools'} options={O.ANNOTATION_TOOLS} value={tools} onChange={ch(setTools)}/>
   <label className="block text-xs font-semibold">{id?'Pengalaman anotasi (tahun)':'Annotation experience (years)'}<input type="number" min={0} max={40} value={annYears} onChange={e=>{reset();setAnnYears(e.target.value);}} className={numCls}/></label>
  </Section>:null}
  {isQ?<Section title={id?'Keahlian QA (QA Specialist)':'QA skills (QA Specialist)'}>
   <ChipGroup locale={locale} title={id?'Jenis review QA':'QA review types'} options={O.QA_TYPES} value={qaTypes} onChange={ch(setQaTypes)}/>
   <label className="block text-xs font-semibold">{id?'Pengalaman QA (tahun)':'QA experience (years)'}<input type="number" min={0} max={40} value={qaYears} onChange={e=>{reset();setQaYears(e.target.value);}} className={numCls}/></label>
  </Section>:null}
  {error&&<p role="alert" className="text-xs text-red-600">{error}</p>}<button disabled={busy||roles.length===0||closed||country.length!==2} className="h-11 w-full rounded-xl bg-[#027F86] text-sm font-semibold text-white disabled:opacity-50">{busy?'...':id?'Simpan & ajukan verifikasi':'Save and submit verification'}</button></form></Frame>;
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
  <div className="sm:col-span-2"><CountrySelect locale={locale} label={id?'Negara':'Country'} value={v.country_code} onChange={x=>{set('country_code',x);setAddress({});}}/></div>
  <div className="sm:col-span-2"><ClosedNotice cfg={cfg} locale={locale}/>{cfgError?<p role="alert" className="text-xs text-red-600">{cfgError}</p>:null}</div>
  {fields.map(([k,label])=><Field key={k} label={label} value={v[k]} onChange={x=>set(k,x)} required={k!=='trading_name'&&k!=='website'}/>)}
  {cfg?<fieldset className="sm:col-span-2 grid gap-4 sm:grid-cols-2"><legend className="mb-2 text-xs font-semibold">{id?'Alamat bisnis':'Business address'}</legend>{cfg.address_format.fields.map(f=><div key={f} className={f==='line1'||f==='line2'?'sm:col-span-2':''}><Field label={addressLabel(cfg,f,locale)} value={address[f]||''} required={cfg.address_format.required.includes(f)} onChange={x=>{verificationKey.current=undefined;setAddress(old=>({...old,[f]:x}));}}/></div>)}</fieldset>:null}
  <label className="sm:col-span-2 block text-xs font-semibold">{id?'Tujuan bisnis':'Business purpose'}<textarea required minLength={10} value={v.business_purpose} onChange={e=>set('business_purpose',e.target.value)} rows={4} className="mt-1 w-full rounded-xl border border-[var(--egvox-border-default)] bg-[var(--egvox-bg-canvas)] p-3 text-sm"/></label>
  {terms?<details className="sm:col-span-2 rounded-xl border border-[var(--egvox-border-default)] p-3 text-xs"><summary className="cursor-pointer font-semibold">{terms.title} · {id?'versi':'version'} {terms.version}</summary><div className="mt-2 max-h-64 overflow-y-auto whitespace-pre-wrap text-[var(--egvox-text-secondary)]" dir="auto">{terms.body}</div></details>:null}
  <label className="sm:col-span-2 flex items-start gap-2 text-xs"><input type="checkbox" required checked={termsAccepted} onChange={e=>{verificationKey.current=undefined;setTermsAccepted(e.target.checked);}} className="mt-0.5"/><span>{terms?(id?`Saya menyetujui ${terms.title} (versi ${terms.version}) dan menyatakan informasi yang diberikan benar.`:`I accept the ${terms.title} (version ${terms.version}) and confirm the information provided is accurate.`):(id?'Saya menyetujui ketentuan organisasi EgvoX dan menyatakan informasi yang diberikan benar.':'I accept the EgvoX organization terms and confirm the information provided is accurate.')}</span></label>
  {error&&<p role="alert" className="sm:col-span-2 text-xs text-red-600">{error}</p>}
  <button disabled={busy||closed||!cfg||terms===undefined} className="sm:col-span-2 h-11 rounded-xl bg-[#027F86] text-sm font-semibold text-white disabled:opacity-50">{busy?'...':id?'Kirim pengajuan organisasi':'Submit organization application'}</button></form></Frame>;
};
