'use client';

import React from 'react';
import Link from 'next/link';
import { ArrowLeft, Info } from 'lucide-react';
import { useAppState } from '@/lib/hooks/useAppState';

export default function SystemStatusPage() {
  const { locale } = useAppState();
  const isId = locale === 'id';
  return (
    <div className="mx-auto max-w-4xl px-4 py-12 sm:px-6 lg:px-8">
      <Link href="/resources" className="inline-flex items-center gap-2 text-sm font-semibold text-[#027F86]">
        <ArrowLeft className="h-4 w-4" /> {isId ? 'Kembali ke Resource' : 'Back to Resources'}
      </Link>
      <section className="mt-6 rounded-2xl border border-[var(--egvox-border-default)] bg-[var(--egvox-bg-surface)] p-6 sm:p-8">
        <Info className="h-6 w-6 text-[var(--egvox-text-muted)]" />
        <h1 className="mt-3 text-2xl font-bold">{isId ? 'Status Layanan Belum Dipublikasikan' : 'Service Status Not Yet Published'}</h1>
        <p className="mt-3 text-sm leading-relaxed text-[var(--egvox-text-secondary)]">
          {isId
            ? 'EgvoX belum menyediakan feed monitoring publik yang tervalidasi. Karena itu, uptime, latensi, dan riwayat insiden tidak ditampilkan di halaman ini.'
            : 'EgvoX does not yet expose a validated public monitoring feed. Uptime, latency and incident history are therefore not displayed here.'}
        </p>
      </section>
    </div>
  );
}
