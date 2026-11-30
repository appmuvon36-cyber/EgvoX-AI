'use client';
// Recruitment funding / checkout. The former page simulated top-ups and settlement locally (fabricated balances); it
// is replaced by an honest status until the Phase 08 payment-provider adapter exists (AGENTS.md §4, PRD §12).
import React from 'react';
import Link from 'next/link';
import { Lock } from 'lucide-react';
import { useAppState } from '@/lib/hooks/useAppState';

export const CheckoutPageView: React.FC = () => {
  const { locale } = useAppState();
  const id = locale === 'id';
  return <main className="mx-auto max-w-3xl px-4 py-12 sm:px-6">
    <div className="rounded-2xl border border-[var(--egvox-border-default)] bg-[var(--egvox-bg-surface)] p-6">
      <p className="inline-flex items-center gap-2 text-xs font-bold uppercase tracking-wider text-[#027F86]"><Lock className="h-4 w-4" />{id ? 'Pendanaan Rekrutmen' : 'Recruitment Funding'}</p>
      <h1 className="mt-2 text-2xl font-bold">{id ? 'Pembayaran belum tersedia' : 'Payments are not available yet'}</h1>
      <p className="mt-3 text-sm text-[var(--egvox-text-secondary)]">{id
        ? 'Top-up, saldo rekrutmen dan reservasi dana memerlukan payment provider yang disetujui (Phase 08). Tidak ada saldo, top-up atau pembayaran yang dibuat di halaman ini. Penawaran binding tetap terblokir (fail-closed) sampai dana dikonfirmasi provider.'
        : 'Top-ups, recruitment balance and fund reservations require an approved payment provider (Phase 08). No balance, top-up or payment is created on this page. Binding offers stay blocked (fail-closed) until funds are provider-confirmed.'}</p>
      <div className="mt-5 flex flex-wrap gap-2"><Link href="/vendor/recruitment" className="rounded-xl bg-[#027F86] px-4 py-2 text-sm font-semibold text-white">{id ? 'Kembali ke rekrutmen' : 'Back to recruitment'}</Link><Link href="/workspace" className="rounded-xl border px-4 py-2 text-sm font-semibold">Workspace</Link></div>
    </div>
  </main>;
};
