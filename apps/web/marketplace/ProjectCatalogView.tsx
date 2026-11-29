'use client';

import React, { useEffect, useState } from 'react';
import Link from 'next/link';
import { ArrowRight, FolderOpen, Search, ShieldCheck } from 'lucide-react';
import { egvoxPublicApi } from '@/lib/egvox-api';
import { useAppState } from '@/lib/hooks/useAppState';

type Project = {
  id: string; slug: string; title: string; summary: string; activity_category: string;
  target_quantity: number | null; quantity_unit: string; target_duration_days: number | null;
  geography: Record<string, unknown>; deadline: string | null; application_closes_at: string | null;
  vendor_name: string; vendor_country: string; vendor_verified:boolean;
};

export const ProjectCatalogView: React.FC<{ initialQuery?: string; initialCategory?: string }> = ({ initialQuery = '' }) => {
  const { locale } = useAppState();
  const isId = locale === 'id';
  const [query, setQuery] = useState(initialQuery);
  const [items, setItems] = useState<Project[]>([]);
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState('');
  useEffect(() => {
    let active = true;
    setLoading(true);
    egvoxPublicApi<{items:Project[]}>('public/projects' + (query.trim() ? '?q=' + encodeURIComponent(query.trim()) : ''))
      .then(data => { if (active) { setItems(data.items || []); setError(''); } })
      .catch(e => { if (active) setError(e instanceof Error ? e.message : 'Catalog unavailable'); })
      .finally(() => { if (active) setLoading(false); });
    return () => { active = false; };
  }, [query]);
  return (
    <main className="mx-auto max-w-6xl px-4 py-10 sm:px-6 lg:px-8">
      <Link href="/" className="text-sm font-semibold text-[#027F86]">{isId ? '← Kembali ke Beranda' : '← Back to Home'}</Link>
      <div className="mt-6 flex flex-wrap items-end justify-between gap-4">
        <div><h1 className="text-2xl font-bold">{isId ? 'Katalog Project Vendor' : 'Vendor Project Catalog'}</h1>
          <p className="mt-2 text-sm text-[var(--egvox-text-secondary)]">{isId ? 'Project publik dari Vendor yang telah lolos verifikasi dan moderasi.' : 'Public projects from verified Vendors that passed platform moderation.'}</p></div>
        <div className="relative w-full max-w-sm"><Search className="absolute left-3 top-1/2 h-4 w-4 -translate-y-1/2 text-[var(--egvox-text-muted)]" />
          <input value={query} onChange={e=>setQuery(e.target.value)} placeholder={isId?'Cari project atau kategori':'Search projects or category'} className="w-full rounded-xl border border-[var(--egvox-border-default)] bg-[var(--egvox-bg-surface)] py-2.5 pl-9 pr-3 text-sm" /></div>
      </div>
      {loading ? <div className="mt-8 grid gap-4 md:grid-cols-2"><div className="h-44 animate-pulse rounded-2xl bg-[var(--egvox-bg-subtle)]"/><div className="h-44 animate-pulse rounded-2xl bg-[var(--egvox-bg-subtle)]"/></div> :
       error ? <div role="alert" className="mt-8 rounded-xl border border-red-300 p-4 text-sm">{error}</div> :
       items.length === 0 ? <div className="mt-8 rounded-2xl border border-[var(--egvox-border-default)] bg-[var(--egvox-bg-surface)] p-10 text-center"><FolderOpen className="mx-auto h-8 w-8 text-[var(--egvox-text-muted)]"/><h2 className="mt-3 font-semibold">{isId?'Belum ada project publik':'No public projects yet'}</h2><p className="mt-2 text-sm text-[var(--egvox-text-secondary)]">{isId?'Project hanya muncul setelah KYB Vendor dan moderasi Project disetujui.':'Projects appear only after Vendor KYB and project moderation are approved.'}</p></div> :
       <div className="mt-8 grid gap-4 md:grid-cols-2">{items.map(p=><article key={p.id} className="rounded-2xl border border-[var(--egvox-border-default)] bg-[var(--egvox-bg-surface)] p-5">
         <div className="flex flex-wrap items-center justify-between gap-2"><span className="text-xs font-semibold text-[#027F86]">{p.activity_category}</span><span className="inline-flex items-center gap-1 text-xs text-emerald-700"><ShieldCheck className="h-4 w-4"/>{isId?'Vendor Terverifikasi':'Verified Vendor'}</span></div>
         <h2 className="mt-3 text-lg font-bold">{p.title}</h2><p className="mt-2 line-clamp-3 text-sm text-[var(--egvox-text-secondary)]">{p.summary}</p>
         <div className="mt-4 flex flex-wrap gap-x-4 gap-y-1 text-xs text-[var(--egvox-text-muted)]"><span>{p.vendor_name} · {p.vendor_country} {p.vendor_verified?'· Verified Vendor':''}</span>{p.target_quantity && <span>{p.target_quantity.toLocaleString()} {p.quantity_unit}</span>}{p.target_duration_days && <span>{p.target_duration_days} {isId?'hari':'days'}</span>}</div>
         <Link href={'/marketplace/projects/'+p.slug} className="mt-5 inline-flex items-center gap-2 text-sm font-semibold text-[#027F86]">{isId?'Lihat detail':'View details'} <ArrowRight className="h-4 w-4"/></Link>
       </article>)}</div>}
    </main>
  );
};
