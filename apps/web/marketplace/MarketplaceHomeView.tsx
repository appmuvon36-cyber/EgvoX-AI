'use client';
import React from 'react';
import Link from 'next/link';
import { FolderOpen, Users, ArrowRight } from 'lucide-react';
import { useAppState } from '@/lib/hooks/useAppState';

export const MarketplaceHomeView: React.FC = () => {
  const { locale } = useAppState();
  const isId = locale === 'id';
  return (
    <main className="bg-[var(--egvox-bg-canvas)]">
      <section className="border-b border-[var(--egvox-border-default)] bg-[var(--egvox-bg-surface)]">
        <div className="mx-auto max-w-7xl px-4 py-14 sm:px-6 lg:px-8">
          <p className="text-xs font-semibold uppercase tracking-wider text-[#027F86]">EgvoX Marketplace</p>
          <h1 className="mt-3 max-w-3xl text-3xl font-bold tracking-tight text-[var(--egvox-text-primary)] sm:text-4xl">
            {isId ? 'Jelajahi Ekosistem EgvoX' : 'Explore the EgvoX Ecosystem'}
          </h1>
          <p className="mt-4 max-w-2xl text-sm leading-relaxed text-[var(--egvox-text-secondary)]">
            {isId ? 'Marketplace memisahkan katalog project Vendor dan layanan Freelancer. Inventory publik hanya ditampilkan setelah data nyata disetujui untuk publikasi.' : 'The marketplace separates Vendor projects and Freelancer services. Public inventory is shown only after real records are approved for publication.'}
          </p>
          <div className="mt-8 grid gap-4 md:grid-cols-2">
            <Link href="/marketplace/projects" className="group rounded-2xl border border-[var(--egvox-border-default)] bg-[var(--egvox-bg-canvas)] p-6 transition-colors hover:border-[#027F86]">
              <FolderOpen className="h-6 w-6 text-[#027F86]" />
              <h2 className="mt-4 text-lg font-bold">{isId ? 'Project Vendor' : 'Vendor Projects'}</h2>
              <p className="mt-2 text-sm text-[var(--egvox-text-secondary)]">{isId ? 'Project yang telah disetujui untuk ditampilkan kepada publik.' : 'Projects approved for public discovery.'}</p>
              <span className="mt-5 inline-flex items-center gap-2 text-sm font-semibold text-[#027F86]">{isId ? 'Buka katalog' : 'Open catalog'} <ArrowRight className="h-4 w-4" /></span>
              <p className="mt-3 text-xs text-[var(--egvox-text-muted)]">{isId ? 'Katalog publik belum dibuka.' : 'Public catalog listings are not available yet.'}</p>
            </Link>
            <Link href="/marketplace/services" className="group rounded-2xl border border-[var(--egvox-border-default)] bg-[var(--egvox-bg-canvas)] p-6 transition-colors hover:border-[#FC840E]">
              <Users className="h-6 w-6 text-[#FC840E]" />
              <h2 className="mt-4 text-lg font-bold">{isId ? 'Layanan Freelancer' : 'Freelancer Services'}</h2>
              <p className="mt-2 text-sm text-[var(--egvox-text-secondary)]">{isId ? 'Capability listing yang telah melalui persetujuan publikasi.' : 'Capability listings approved for public discovery.'}</p>
              <span className="mt-5 inline-flex items-center gap-2 text-sm font-semibold text-[#027F86]">{isId ? 'Buka katalog' : 'Open catalog'} <ArrowRight className="h-4 w-4" /></span>
              <p className="mt-3 text-xs text-[var(--egvox-text-muted)]">{isId ? 'Katalog layanan publik belum dibuka.' : 'Public Freelancer catalog is not available yet.'}</p>
            </Link>
          </div>
        </div>
      </section>
    </main>
  );
};
