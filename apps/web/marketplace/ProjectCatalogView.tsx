'use client';

import React, { useEffect, useState } from 'react';
import Link from 'next/link';
import { ArrowRight, FolderOpen, Search, ShieldCheck } from 'lucide-react';
import { egvoxPublicApi } from '@/lib/egvox-api';
import { useAppState } from '@/lib/hooks/useAppState';
import { countryName } from '@/lib/countries';
import { ActivityFilter, CountryFilter } from '@/apps/web/shared/OnboardingFields';

type Project = {
  id: string; slug: string; title: string; summary: string; activity_category: string; activity_subcategory?: string | null;
  target_quantity: number | null; quantity_unit: string; target_duration_days: number | null;
  geography: Record<string, unknown>; deadline: string | null; application_closes_at: string | null;
  vendor_name: string; vendor_country: string; vendor_verified: boolean; applications_open?: boolean;
};

const fieldCls = 'mt-1 w-full rounded-lg border border-[var(--egvox-border-default)] bg-[var(--egvox-bg-canvas)] p-2 text-xs';

export const ProjectCatalogView: React.FC<{ initialQuery?: string; initialCategory?: string }> = ({ initialQuery = '', initialCategory = '' }) => {
  const { locale } = useAppState();
  const isId = locale === 'id';
  const [query, setQuery] = useState(initialQuery);
  const [debounced, setDebounced] = useState(initialQuery);
  const [category, setCategory] = useState(initialCategory);
  const [country, setCountry] = useState('');
  const [openOnly, setOpenOnly] = useState(false);
  const [items, setItems] = useState<Project[]>([]);
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState('');
  const [attempt, setAttempt] = useState(0);
  useEffect(() => {
    const sp = new URLSearchParams(window.location.search);
    const c = sp.get('country');
    Promise.resolve().then(() => { if (c && /^[A-Za-z]{2}$/.test(c)) setCountry(c.toUpperCase()); });
  }, []);
  useEffect(() => { const t = setTimeout(() => setDebounced(query.trim()), 300); return () => clearTimeout(t); }, [query]);
  useEffect(() => {
    let active = true;
    const params = new URLSearchParams();
    if (debounced) params.set('q', debounced);
    if (category) params.set('category', category);
    if (country) params.set('country', country);
    if (openOnly) params.set('open_only', 'true');
    egvoxPublicApi<{ items: Project[] }>('public/projects' + (params.size ? '?' + params.toString() : ''))
      .then(data => { if (active) { setItems(data.items || []); setError(''); } })
      .catch(e => { if (active) setError(e instanceof Error ? e.message : 'Catalog unavailable'); })
      .finally(() => { if (active) setLoading(false); });
    return () => { active = false; };
  }, [debounced, category, country, openOnly, attempt]);
  const filtered = Boolean(debounced || category || country || openOnly);
  const reset = () => { setQuery(''); setCategory(''); setCountry(''); setOpenOnly(false); };
  return (
    <main className="mx-auto max-w-6xl px-4 py-10 sm:px-6 lg:px-8">
      <Link href="/" className="text-sm font-semibold text-[#027F86]">{isId ? '← Kembali ke Beranda' : '← Back to Home'}</Link>
      <div className="mt-6">
        <h1 className="text-2xl font-bold">{isId ? 'Katalog Project Vendor' : 'Vendor Project Catalog'}</h1>
        <p className="mt-2 text-sm text-[var(--egvox-text-secondary)]">{isId ? 'Project publik dari Vendor yang telah lolos verifikasi dan moderasi.' : 'Public projects from verified Vendors that passed platform moderation.'}</p>
      </div>
      <section aria-label={isId ? 'Pencarian dan filter project' : 'Project search and filters'} className="mt-6 space-y-3 rounded-2xl border border-[var(--egvox-border-default)] bg-[var(--egvox-bg-surface)] p-4">
        <label className="relative block"><span className="sr-only">{isId ? 'Cari project' : 'Search projects'}</span><Search className="absolute left-3 top-1/2 h-4 w-4 -translate-y-1/2 text-[var(--egvox-text-muted)]" />
          <input type="search" value={query} onChange={e => setQuery(e.target.value)} maxLength={120} placeholder={isId ? 'Cari judul, deskripsi, atau aktivitas project' : 'Search project title, description or activity'} className="w-full rounded-xl border border-[var(--egvox-border-default)] bg-[var(--egvox-bg-canvas)] py-2.5 pl-9 pr-3 text-sm" /></label>
        <div className="grid grid-cols-2 gap-2 sm:grid-cols-4">
          <CountryFilter locale={locale} value={country} onChange={setCountry} />
          <ActivityFilter locale={locale} value={category} onChange={setCategory} valueKind="label_en" />
          <label className="flex items-end gap-2 pb-2 text-[11px] font-semibold"><input type="checkbox" checked={openOnly} onChange={e => setOpenOnly(e.target.checked)} />{isId ? 'Hanya yang masih menerima pendaftaran' : 'Accepting applications only'}</label>
          {filtered ? <button type="button" onClick={reset} className={fieldCls + ' self-end font-semibold'}>{isId ? 'Reset filter' : 'Reset filters'}</button> : null}
        </div>
      </section>
      <p className="mt-4 text-xs text-[var(--egvox-text-muted)]" aria-live="polite">{loading ? (isId ? 'Memuat…' : 'Loading…') : `${items.length} ${isId ? 'project' : items.length === 1 ? 'project' : 'projects'}`}</p>
      {loading ? <div className="mt-4 grid gap-4 md:grid-cols-2"><div className="h-44 animate-pulse rounded-2xl bg-[var(--egvox-bg-subtle)]" /><div className="h-44 animate-pulse rounded-2xl bg-[var(--egvox-bg-subtle)]" /></div> :
        error ? <div role="alert" className="mt-4 rounded-xl border border-red-300 p-4 text-sm">{error}<button type="button" onClick={() => { setLoading(true); setAttempt(a => a + 1); }} className="ml-3 font-semibold underline">{isId ? 'Coba lagi' : 'Retry'}</button></div> :
        items.length === 0 ? <div className="mt-4 rounded-2xl border border-[var(--egvox-border-default)] bg-[var(--egvox-bg-surface)] p-10 text-center"><FolderOpen className="mx-auto h-8 w-8 text-[var(--egvox-text-muted)]" />
          <h2 className="mt-3 font-semibold">{filtered ? (isId ? 'Tidak ada project untuk pencarian dan filter ini' : 'No projects match this search and these filters') : (isId ? 'Belum ada project publik' : 'No public projects yet')}</h2>
          <p className="mt-2 text-sm text-[var(--egvox-text-secondary)]">{isId ? 'Project hanya muncul setelah KYB Vendor dan moderasi Project disetujui.' : 'Projects appear only after Vendor KYB and project moderation are approved.'}</p></div> :
        <div className="mt-4 grid gap-4 md:grid-cols-2">{items.map(p => <article key={p.id} className="rounded-2xl border border-[var(--egvox-border-default)] bg-[var(--egvox-bg-surface)] p-5">
          <div className="flex flex-wrap items-center justify-between gap-2"><span className="text-xs font-semibold text-[#027F86]">{p.activity_category}{p.activity_subcategory ? ` · ${p.activity_subcategory}` : ''}</span><span className="inline-flex items-center gap-1 text-xs text-emerald-700"><ShieldCheck className="h-4 w-4" />{isId ? 'Vendor Terverifikasi' : 'Verified Vendor'}</span></div>
          <h2 className="mt-3 text-lg font-bold">{p.title}</h2><p className="mt-2 line-clamp-3 text-sm text-[var(--egvox-text-secondary)]">{p.summary}</p>
          <div className="mt-4 flex flex-wrap gap-x-4 gap-y-1 text-xs text-[var(--egvox-text-muted)]"><span>{p.vendor_name} · {countryName(p.vendor_country, locale)}</span>{p.target_quantity ? <span>{p.target_quantity.toLocaleString(isId ? 'id-ID' : 'en-US')} {p.quantity_unit}</span> : null}{p.target_duration_days ? <span>{p.target_duration_days} {isId ? 'hari' : 'days'}</span> : null}{p.applications_open === false ? <span>{isId ? 'Pendaftaran ditutup' : 'Applications closed'}</span> : null}</div>
          <Link href={'/marketplace/projects/' + p.slug} className="mt-5 inline-flex items-center gap-2 text-sm font-semibold text-[#027F86]">{isId ? 'Lihat detail' : 'View details'} <ArrowRight className="h-4 w-4" /></Link>
        </article>)}</div>}
    </main>
  );
};
