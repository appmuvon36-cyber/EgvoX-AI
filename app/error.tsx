'use client';
// Route-level error boundary: an unexpected client error shows an honest message with a retry instead of a blank
// "Application error" screen. No error details or stack traces are shown to the user.
import { useEffect } from 'react';

export default function RouteError({ error, reset }: { error: Error & { digest?: string }; reset: () => void }) {
  useEffect(() => { console.error('egvox_route_error', error.digest || ''); }, [error]);
  const id = typeof document !== 'undefined' && document.documentElement.lang === 'id';
  return <div className="mx-auto max-w-md px-4 py-16 text-center">
    <div role="alert" className="space-y-4 rounded-2xl border border-[var(--egvox-border-default)] bg-[var(--egvox-bg-surface)] p-6">
      <h1 className="text-lg font-bold">{id ? 'Halaman ini gagal dimuat' : 'This page could not be loaded'}</h1>
      <p className="text-sm text-[var(--egvox-text-secondary)]">{id ? 'Terjadi kesalahan tak terduga. Data Anda tidak berubah. Coba muat ulang halaman.' : 'An unexpected error occurred. Your data was not changed. Please try again.'}</p>
      {error.digest ? <p className="font-mono text-[11px] text-[var(--egvox-text-muted)]">Ref: {error.digest}</p> : null}
      <div className="flex justify-center gap-2">
        <button type="button" onClick={() => reset()} className="h-10 rounded-xl bg-[#027F86] px-4 text-sm font-semibold text-white">{id ? 'Coba lagi' : 'Try again'}</button>
        <a href={id ? '/id' : '/'} className="inline-flex h-10 items-center rounded-xl border border-[var(--egvox-border-default)] px-4 text-sm font-semibold">{id ? 'Ke beranda' : 'Go home'}</a>
      </div>
    </div>
  </div>;
}
