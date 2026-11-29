'use client';
import React from 'react';
import Link from 'next/link';
import { ArrowLeft, FolderOpen } from 'lucide-react';
import { useAppState } from '@/lib/hooks/useAppState';
import type { ActivityCategorySlug } from '@/packages/shared-types';

export const ProjectCatalogView: React.FC<{ initialQuery?: string; initialCategory?: ActivityCategorySlug }> = () => {
  const { locale } = useAppState();
  const isId = locale === 'id';
  return (
    <main className="mx-auto max-w-6xl px-4 py-12 sm:px-6 lg:px-8">
      <Link href="/" className="inline-flex items-center gap-2 text-sm font-semibold text-[#027F86]"><ArrowLeft className="h-4 w-4" />{isId ? 'Kembali ke Beranda' : 'Back to Home'}</Link>
      <section className="mt-6 rounded-2xl border border-[var(--egvox-border-default)] bg-[var(--egvox-bg-surface)] p-8 text-center">
        <FolderOpen className="mx-auto h-8 w-8 text-[var(--egvox-text-muted)]" />
        <h1 className="mt-4 text-2xl font-bold">{isId ? 'Katalog Project Vendor' : 'Vendor Project Catalog'}</h1>
        <p className="mx-auto mt-3 max-w-2xl text-sm leading-relaxed text-[var(--egvox-text-secondary)]">
          {isId ? 'Katalog project Vendor belum tersedia untuk publik. Listing nyata hanya akan ditampilkan setelah domain katalog dan kontrol publikasi diaktifkan. EgvoX tidak menampilkan project contoh, budget, volume, rating, atau ketersediaan sintetis.' : 'The public Vendor project catalog is not available yet. Real listings will appear after the catalog domain and publication controls are enabled. EgvoX does not display sample projects or synthetic budgets, volumes, ratings or availability.'}
        </p>
        <Link href="/enterprise/partnership" className="mt-5 inline-flex rounded-xl bg-[#027F86] px-5 py-2.5 text-sm font-semibold text-white">{isId ? 'Hubungi Partnership' : 'Contact Partnership'}</Link>
      </section>
    </main>
  );
};
