'use client';

import React, { useEffect, useState } from 'react';
import Link from 'next/link';
import { ArrowLeft, ShieldCheck } from 'lucide-react';
import { egvoxApi, egvoxPublicApi } from '@/lib/egvox-api';
import { useAppState } from '@/lib/hooks/useAppState';

type Project = {
  id:string; slug:string; title:string; summary:string; description:string; activity_category:string; activity_subcategory:string|null; collection_requirements:Record<string,unknown>;
  target_quantity:number|null; quantity_unit:string; target_duration_days:number|null; geography:Record<string,unknown>;
  location_constraints:Record<string,unknown>; capture_specification:Record<string,unknown>;
  privacy_consent_requirements:Record<string,unknown>; annotation_qa_requirements:Record<string,unknown>;
  acceptance_criteria:string[]; device_requirements:Record<string,unknown>; deadline:string|null;
  application_closes_at:string|null; vendor_name:string; vendor_country:string; vendor_verified:boolean;
};

export const ProjectDetailView: React.FC<{slug:string}> = ({slug}) => {
  const {locale}=useAppState(); const isId=locale==='id';
  const [project,setProject]=useState<Project|null>(null); const [loading,setLoading]=useState(true);
  const [error,setError]=useState(''); const [capability,setCapability]=useState(''); const [availability,setAvailability]=useState('');
  const [submitting,setSubmitting]=useState(false); const [submitted,setSubmitted]=useState(false);
  useEffect(()=>{let active=true;egvoxPublicApi<Project>('public/projects/'+encodeURIComponent(slug)).then(p=>{if(active){setProject(p);setError('');}}).catch(e=>{if(active)setError(e instanceof Error?e.message:'Project not found');}).finally(()=>{if(active)setLoading(false);});return()=>{active=false;};},[slug]);
  const apply=async(e:React.FormEvent)=>{e.preventDefault();if(!project)return;setSubmitting(true);setError('');try{await egvoxApi('projects/'+project.id+'/express-interest',{method:'POST',body:JSON.stringify({capability_summary:capability,availability:availability?{summary:availability}:{},location:{},equipment:{},experience_summary:'',screening_answers:{}})});setSubmitted(true);}catch(err){setError(err instanceof Error?err.message:'Application failed');}finally{setSubmitting(false);}};
  if(loading)return <main className="mx-auto max-w-5xl px-4 py-12"><div className="h-64 animate-pulse rounded-2xl bg-[var(--egvox-bg-subtle)]"/></main>;
  if(!project)return <main className="mx-auto max-w-4xl px-4 py-12"><Link href="/marketplace/projects" className="text-sm text-[#027F86]">← {isId?'Katalog Project':'Project catalog'}</Link><div className="mt-6 rounded-2xl border p-8 text-center"><h1 className="text-xl font-bold">{isId?'Project tidak ditemukan atau tidak lagi tersedia':'Project not found or no longer available'}</h1><p className="mt-2 text-sm text-[var(--egvox-text-secondary)]">{error}</p></div></main>;
  const closes=project.application_closes_at?new Date(project.application_closes_at):null;
  const deadline=project.deadline?new Date(project.deadline):null;
  const expired=!!deadline && deadline.getTime()<Date.now();
  const closed=expired || (!!closes && closes.getTime()<Date.now());
  return <main className="mx-auto max-w-5xl px-4 py-8 sm:px-6 lg:px-8">
    <Link href="/marketplace/projects" className="inline-flex items-center gap-2 text-sm font-semibold text-[#027F86]"><ArrowLeft className="h-4 w-4"/>{isId?'Kembali ke Katalog':'Back to catalog'}</Link>
    <div className="mt-6 rounded-2xl border border-[var(--egvox-border-default)] bg-[var(--egvox-bg-surface)] p-6 sm:p-8">
      <div className="flex flex-wrap items-center justify-between gap-3"><span className="text-xs font-semibold text-[#027F86]">{project.activity_category}{project.activity_subcategory?' · '+project.activity_subcategory:''}</span><span className="inline-flex items-center gap-1 text-xs font-semibold text-emerald-700"><ShieldCheck className="h-4 w-4"/>{project.vendor_verified?(isId?'Vendor KYB Terverifikasi':'KYB Verified Vendor'):(isId?'Status verifikasi tidak tersedia':'Verification status unavailable')}</span></div>
      <h1 className="mt-3 text-2xl font-bold sm:text-3xl">{project.title}</h1><p className="mt-2 text-sm text-[var(--egvox-text-secondary)]">{project.summary}</p>
      <div className="mt-4 text-xs text-[var(--egvox-text-muted)]">{project.vendor_name} · {project.vendor_country}</div>
      <section className="mt-8 grid gap-6 md:grid-cols-2">
        <div><h2 className="font-bold">{isId?'Deskripsi Project':'Project description'}</h2><p className="mt-2 whitespace-pre-wrap text-sm leading-6 text-[var(--egvox-text-secondary)]">{project.description}</p>
          <h3 className="mt-6 font-bold">{isId?'Cakupan & Lokasi':'Scope & geography'}</h3><pre className="mt-2 overflow-auto rounded-xl bg-[var(--egvox-bg-canvas)] p-3 text-xs">{JSON.stringify({geography:project.geography,location_constraints:project.location_constraints},null,2)}</pre>
          <h3 className="mt-6 font-bold">{isId?'Cakupan Pengumpulan':'Collection scope'}</h3><pre className="mt-2 overflow-auto rounded-xl bg-[var(--egvox-bg-canvas)] p-3 text-xs">{JSON.stringify(project.collection_requirements,null,2)}</pre><h3 className="mt-6 font-bold">{isId?'Persyaratan Anotasi & QA':'Annotation & QA requirements'}</h3><pre className="mt-2 overflow-auto rounded-xl bg-[var(--egvox-bg-canvas)] p-3 text-xs">{JSON.stringify(project.annotation_qa_requirements,null,2)}</pre>
        </div>
        <div><h2 className="font-bold">{isId?'Spesifikasi Capture':'Capture specification'}</h2><pre className="mt-2 overflow-auto rounded-xl bg-[var(--egvox-bg-canvas)] p-3 text-xs">{JSON.stringify({capture:project.capture_specification,devices:project.device_requirements,privacy:project.privacy_consent_requirements},null,2)}</pre>
          <h3 className="mt-6 font-bold">{isId?'Kriteria Penerimaan':'Acceptance criteria'}</h3><ul className="mt-2 list-disc space-y-1 pl-5 text-sm">{project.acceptance_criteria.map((x,i)=><li key={i}>{x}</li>)}</ul>
          <div className="mt-6 rounded-xl border border-[var(--egvox-border-default)] p-4 text-sm"><p>{isId?'Target':'Target'}: <strong>{project.target_quantity??'—'} {project.quantity_unit}</strong></p><p className="mt-1">{isId?'Batas waktu':'Deadline'}: <strong>{project.deadline?new Date(project.deadline).toLocaleDateString(): '—'}</strong></p><p className="mt-1">{isId?'Penutupan aplikasi':'Application closes'}: <strong>{closes?closes.toLocaleDateString():'—'}</strong></p></div>
        </div>
      </section>
      <section className="mt-8 border-t border-[var(--egvox-border-default)] pt-6">
        <h2 className="font-bold">{isId?'Ajukan Minat':'Express interest'}</h2>
        {submitted?<p className="mt-3 rounded-xl bg-emerald-50 p-4 text-sm text-emerald-800">{isId?'Aplikasi Anda berhasil dikirim.':'Your application was submitted.'}</p>:closed?<p className="mt-3 text-sm text-[var(--egvox-text-secondary)]">{expired?(isId?'Project telah melewati deadline.':'This project has expired.'):(isId?'Periode aplikasi telah ditutup.':'The application period is closed.')}</p>:<form onSubmit={apply} className="mt-3 grid gap-3 md:grid-cols-2">
          <label className="text-sm md:col-span-2">{isId?'Ringkasan kapabilitas':'Capability summary'}<textarea required minLength={10} maxLength={3000} value={capability} onChange={e=>setCapability(e.target.value)} className="mt-1 min-h-24 w-full rounded-xl border border-[var(--egvox-border-default)] bg-[var(--egvox-bg-canvas)] p-3"/></label>
          <label className="text-sm">{isId?'Ketersediaan':'Availability'}<input value={availability} onChange={e=>setAvailability(e.target.value)} className="mt-1 w-full rounded-xl border border-[var(--egvox-border-default)] bg-[var(--egvox-bg-canvas)] p-2.5"/></label>
          <div className="flex items-end"><button disabled={submitting} className="rounded-xl bg-[#027F86] px-5 py-3 text-sm font-semibold text-white disabled:opacity-50">{submitting?(isId?'Mengirim…':'Submitting…'):(isId?'Kirim Aplikasi':'Submit application')}</button></div>
        </form>}
        {error&&<p role="alert" className="mt-3 text-sm text-red-600">{error} {error.toLowerCase().includes('authentication')||error.includes('401')?<Link href="/login" className="underline">{isId?'Masuk':'Sign in'}</Link>:null}</p>}
      </section>
    </div>
  </main>;
};
