'use client';
import React from 'react';
import Link from 'next/link';
import { ArrowLeft, Users } from 'lucide-react';
import { useAppState } from '@/lib/hooks/useAppState';

type RoleFilter = 'Semua' | 'Video Contributor' | 'Data Annotator' | 'QA Specialist';
export const FreelancerCatalogView: React.FC<{ initialRoleFilter?: RoleFilter }> = () => {
  const { locale } = useAppState();
  const isId = locale === 'id';
  return (
    <main className="mx-auto max-w-6xl px-4 py-12 sm:px-6 lg:px-8">
      <Link href="/" className="inline-flex items-center gap-2 text-sm font-semibold text-[#027F86]"><ArrowLeft className="h-4 w-4" />{isId ? 'Kembali ke Beranda' : 'Back to Home'}</Link>
      <section className="mt-6 rounded-2xl border border-[var(--egvox-border-default)] bg-[var(--egvox-bg-surface)] p-8 text-center">
        <Users className="mx-auto h-8 w-8 text-[var(--egvox-text-muted)]" />
        <h1 className="mt-4 text-2xl font-bold">{isId ? 'Layanan Freelancer' : 'Freelancer Services'}</h1>
        <p className="mx-auto mt-3 max-w-2xl text-sm leading-relaxed text-[var(--egvox-text-secondary)]">
          {isId ? 'Katalog layanan Freelancer belum tersedia untuk publik. Profil Contributor, Annotator, dan QA Specialist akan ditampilkan setelah domain katalog dan persetujuan publikasi tersedia. Profil, portfolio, rating, kapasitas, dan availability contoh tidak ditampilkan.' : 'The public Freelancer service catalog is not available yet. Contributor, Annotator and QA Specialist profiles will appear after the catalog domain and publication controls are delivered. Sample profiles, portfolios, ratings, capacity and availability are not displayed.'}
        </p>
        <Link href="/#apa-itu-egvox" className="mt-5 inline-flex rounded-xl border border-[#027F86] px-5 py-2.5 text-sm font-semibold text-[#027F86]">{isId ? 'Pelajari EgvoX' : 'Learn about EgvoX'}</Link>
      </section>
    </main>
  );
};
