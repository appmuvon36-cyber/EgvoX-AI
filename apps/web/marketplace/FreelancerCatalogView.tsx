'use client';
import React,{useCallback,useEffect,useState} from 'react';
import Link from 'next/link';
import {ArrowLeft,Briefcase,Search,ShieldCheck} from 'lucide-react';
import {useAppState} from '@/lib/hooks/useAppState';
import {egvoxPublicApi} from '@/lib/egvox-api';
import type {PublicFreelancerCapabilityDTO} from '@/packages/api-contracts';
import {ActivityFilter,CountryFilter,OptionFilter} from '@/apps/web/shared/OnboardingFields';
import {ANNOTATION_TOOLS,DEVICE_TYPES,MOUNTS} from '@/lib/onboarding-options';
import {countryName} from '@/lib/countries';

type RoleFilter='Semua'|'Video Contributor'|'Data Annotator'|'QA Specialist';
type Service=PublicFreelancerCapabilityDTO;
const ROLE_API:Record<string,string>={'Video Contributor':'freelancer_contributor','Data Annotator':'freelancer_annotator','QA Specialist':'freelancer_qa_specialist'};
const ROLE_LABEL:Record<string,string>={freelancer_contributor:'Video Contributor',freelancer_annotator:'Data Annotator',freelancer_qa_specialist:'QA Specialist'};
export const FreelancerCatalogView:React.FC<{initialRoleFilter?:RoleFilter}>=({initialRoleFilter})=>{
 const {locale}=useAppState();const id=locale==='id';
 const [role,setRole]=useState(initialRoleFilter&&initialRoleFilter!=='Semua'?ROLE_API[initialRoleFilter]||'':'');
 const [query,setQuery]=useState('');const [items,setItems]=useState<Service[]>([]);
 const [country,setCountry]=useState('');const [availability,setAvailability]=useState('');const [verified,setVerified]=useState(false);const [resolution,setResolution]=useState('');const [fps,setFps]=useState('');const [activity,setActivity]=useState('');const [device,setDevice]=useState('');const [mounting,setMounting]=useState('');const [tool,setTool]=useState('');
 const [loading,setLoading]=useState(true);const [error,setError]=useState('');
 useEffect(()=>{const sp=new URLSearchParams(window.location.search);const c=sp.get('country');const a=sp.get('activity');const q=sp.get('q');
   Promise.resolve().then(()=>{if(c&&/^[A-Za-z]{2}$/.test(c))setCountry(c.toUpperCase());if(a&&/^[a-z0-9-]{2,100}$/.test(a))setActivity(a);if(q)setQuery(q.slice(0,120));});},[]);
 const active=[country,activity,device,mounting,tool,resolution,fps,availability].filter(Boolean).length+(verified?1:0);
 const reset=()=>{setCountry('');setActivity('');setDevice('');setMounting('');setTool('');setResolution('');setFps('');setAvailability('');setVerified(false);setQuery('');};
 const load=useCallback(async()=>{
   setError('');const params=new URLSearchParams();if(role)params.set('role',role);if(query.trim())params.set('q',query.trim());if(/^[A-Za-z]{2}$/.test(country.trim()))params.set('country',country.trim().toUpperCase());if(availability)params.set('availability',availability);if(verified)params.set('verified','true');if(resolution)params.set('resolution',resolution);if(fps)params.set('fps',fps);if(activity)params.set('activity_domain',activity);if(device)params.set('device',device);if(mounting)params.set('mounting',mounting);if(tool)params.set('tool',tool);
   const result=await egvoxPublicApi<{items:Service[]}>('public/services'+(params.size?'?'+params.toString():''));
   setItems(result.items);
 },[role,query,country,availability,verified,resolution,fps,activity,device,mounting,tool]);
 useEffect(()=>{let active=true;Promise.resolve().then(()=>load()).catch(e=>{if(active)setError(e instanceof Error?e.message:'Unable to load service catalog');}).finally(()=>{if(active)setLoading(false);});return()=>{active=false;};},[load]);
 const filters=[['','Semua','All'],['freelancer_contributor','Video Contributor','Video Contributor'],['freelancer_annotator','Data Annotator','Data Annotator'],['freelancer_qa_specialist','QA Specialist','QA Specialist']];
 return <main className="mx-auto max-w-6xl px-4 py-10 sm:px-6 lg:px-8">
  <Link href="/" className="inline-flex items-center gap-2 text-sm font-semibold text-[#027F86]"><ArrowLeft className="h-4 w-4"/>{id?'Kembali ke Beranda':'Back to Home'}</Link>
  <header className="mt-6"><p className="text-xs font-bold uppercase tracking-wider text-[#027F86]">EgvoX Freelancer Network</p><h1 className="mt-2 text-2xl font-bold sm:text-3xl">{id?'Katalog Kapabilitas Freelancer':'Freelancer Capability Catalog'}</h1><p className="mt-2 max-w-3xl text-sm text-[var(--egvox-text-secondary)]">{id?'Temukan Video Contributor, Data Annotator, dan QA Specialist berdasarkan kompetensi, perangkat, cakupan, kapasitas, dan SLA. Ketentuan komersial dibahas secara privat.':'Discover Video Contributors, Data Annotators and QA Specialists by capability, equipment, coverage, capacity and SLA. Commercial terms remain private.'}</p></header>
  <section className="mt-6 flex flex-col flex-wrap gap-3 rounded-2xl border border-[var(--egvox-border-default)] bg-[var(--egvox-bg-surface)] p-4 sm:flex-row sm:items-center">
   <label className="relative flex-1"><Search className="absolute left-3 top-1/2 h-4 w-4 -translate-y-1/2 text-[var(--egvox-text-muted)]"/><input value={query} onChange={e=>setQuery(e.target.value)} placeholder={id?'Cari kapabilitas atau spesialisasi':'Search capabilities or specialties'} className="w-full rounded-xl border border-[var(--egvox-border-default)] bg-[var(--egvox-bg-canvas)] py-2.5 pl-9 pr-3 text-sm"/></label>
   <div className="flex flex-wrap gap-2">{filters.map(([value,labelId,labelEn])=><button key={value} type="button" onClick={()=>setRole(value)} className={'rounded-lg px-3 py-2 text-xs font-semibold '+(role===value?'bg-[#027F86] text-white':'border border-[var(--egvox-border-default)]')}>{id?labelId:labelEn}</button>)}</div>
   <div className="grid w-full grid-cols-2 gap-2 sm:grid-cols-3 lg:grid-cols-5">
    <CountryFilter locale={locale} value={country} onChange={setCountry}/>
    <ActivityFilter locale={locale} value={activity} onChange={setActivity}/>
    <OptionFilter locale={locale} title={id?'Perangkat':'Device'} options={DEVICE_TYPES} value={device} onChange={setDevice}/>
    <OptionFilter locale={locale} title={id?'Dudukan kamera':'Mounting'} options={MOUNTS} value={mounting} onChange={setMounting}/>
    <OptionFilter locale={locale} title={id?'Tools anotasi':'Annotation tool'} options={ANNOTATION_TOOLS} value={tool} onChange={setTool}/>
    <label className="text-[11px] font-semibold">{id?'Ketersediaan':'Availability'}<select value={availability} onChange={e=>setAvailability(e.target.value)} className="mt-1 w-full rounded-lg border border-[var(--egvox-border-default)] bg-[var(--egvox-bg-canvas)] p-2 text-xs"><option value="">{id?'Semua':'Any'}</option><option value="available">{id?'Tersedia':'Available'}</option><option value="limited">{id?'Terbatas':'Limited'}</option></select></label>
    <label className="text-[11px] font-semibold">{id?'Resolusi':'Resolution'}<select value={resolution} onChange={e=>setResolution(e.target.value)} className="mt-1 w-full rounded-lg border border-[var(--egvox-border-default)] bg-[var(--egvox-bg-canvas)] p-2 text-xs"><option value="">{id?'Semua':'Any'}</option>{['720p','1080p','1440p','4k'].map(v=><option key={v} value={v}>{v}</option>)}</select></label>
    <label className="text-[11px] font-semibold">FPS<select value={fps} onChange={e=>setFps(e.target.value)} className="mt-1 w-full rounded-lg border border-[var(--egvox-border-default)] bg-[var(--egvox-bg-canvas)] p-2 text-xs"><option value="">{id?'Semua':'Any'}</option>{['24','30','60','120'].map(v=><option key={v} value={v}>{v}</option>)}</select></label>
    <label className="flex items-end gap-2 pb-2 text-[11px] font-semibold"><input type="checkbox" checked={verified} onChange={e=>setVerified(e.target.checked)}/>{id?'Kualifikasi terverifikasi':'Verified qualifications'}</label>
    {active||query?<button type="button" onClick={reset} className="self-end rounded-lg border border-[var(--egvox-border-default)] p-2 text-xs font-semibold">{id?`Reset filter (${active})`:`Reset filters (${active})`}</button>:null}
   </div>
  </section>
  <div className="mt-5 flex items-center justify-between text-xs text-[var(--egvox-text-muted)]"><span>{loading?(id?'Memuat…':'Loading…'):String(items.length)+' '+(id?'kapabilitas':'capabilities')}</span><span className="inline-flex items-center gap-1"><ShieldCheck className="h-4 w-4 text-[#16835D]"/>{id?'Hanya listing yang dipublikasikan':'Published listings only'}</span></div>
  {error?<div role="alert" className="mt-4 rounded-xl border border-[#C43D3D]/30 p-4 text-sm text-[#C43D3D]">{error}<button type="button" onClick={()=>{setLoading(true);load().catch(e=>setError(e instanceof Error?e.message:'Retry failed')).finally(()=>setLoading(false));}} className="ml-3 font-semibold underline">{id?'Coba lagi':'Retry'}</button></div>:null}
  {!loading&&!error&&items.length===0?<div className="mt-5 rounded-2xl border border-dashed border-[var(--egvox-border-default)] bg-[var(--egvox-bg-surface)] p-10 text-center"><Briefcase className="mx-auto h-8 w-8 text-[var(--egvox-text-muted)]"/><h2 className="mt-3 font-semibold">{active||query?(id?'Tidak ada hasil untuk pencarian dan filter ini':'No results for this search and these filters'):(id?'Belum ada capability listing yang dipublikasikan':'No published capability listings yet')}</h2><p className="mx-auto mt-2 max-w-xl text-sm text-[var(--egvox-text-secondary)]">{id?'Listing nyata akan muncul setelah profil dan kapabilitas freelancer disetujui moderator.':'Real listings will appear after freelancer profiles and capabilities pass moderation.'}</p></div>:null}
  <div className="mt-5 grid gap-4 md:grid-cols-2 lg:grid-cols-3">{items.map(item=><article key={item.id} className="flex flex-col rounded-2xl border border-[var(--egvox-border-default)] bg-[var(--egvox-bg-surface)] p-5"><div className="flex items-start justify-between gap-2"><span className="rounded-md bg-[#027F86]/10 px-2 py-1 text-[11px] font-bold text-[#027F86]">{ROLE_LABEL[item.role_id]||item.role_id}</span><span className="text-[10px] font-semibold text-[#16835D]">{item.availability_status}</span></div><h2 className="mt-3 text-base font-bold">{item.title}</h2><p className="mt-1 text-xs font-semibold text-[var(--egvox-text-secondary)]">{item.headline}</p><p className="mt-3 flex-1 text-sm leading-relaxed text-[var(--egvox-text-secondary)]">{item.summary}</p><div className="mt-4 space-y-1 text-xs text-[var(--egvox-text-muted)]"><p>{item.city}, {countryName(item.country_code,locale)}</p><p>{item.capacity_units} / {item.capacity_period} · SLA {item.sla_response_hours}h</p><p>{item.qualification_status==='verified'?(id?'Kualifikasi terverifikasi':'Qualifications verified'):(id?'Kualifikasi belum diverifikasi':'Qualifications not yet verified')}</p><p className="line-clamp-1">{(item.capability_tags||[]).join(' · ')}</p></div><div className="mt-4 flex gap-2 border-t border-[var(--egvox-border-default)] pt-4"><Link href={'/services/'+item.slug} className="flex-1 rounded-lg border border-[var(--egvox-border-default)] px-3 py-2 text-center text-xs font-semibold">{id?'Lihat kapabilitas':'View capability'}</Link><Link href={'/login?next='+encodeURIComponent('/vendor/discovery?listing='+item.slug)} className="flex-1 rounded-lg bg-[#027F86] px-3 py-2 text-center text-xs font-semibold text-white">Recruit Freelancer</Link></div></article>)}</div>
 </main>;
};
