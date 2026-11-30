'use client';
// Shared Phase 07 UI helpers in the existing Web PWA visual language (tokens: --egvox-*, brand teal #027F86).
import React from 'react';

export const card = 'rounded-2xl border border-[var(--egvox-border-default)] bg-[var(--egvox-bg-surface)] p-5';
export const input = 'mt-1 w-full rounded-lg border bg-[var(--egvox-bg-canvas)] p-2 text-sm';
export const primaryBtn = 'rounded-xl bg-[#027F86] px-4 py-2 text-sm font-semibold text-white disabled:opacity-50';
export const secondaryBtn = 'rounded-lg border px-3 py-2 text-xs font-semibold disabled:opacity-50';

/** Format integer minor units for an ISO-4217 currency without floating-point accumulation. */
export function formatMinor(amountMinor: number | null | undefined, currency: string, locale: string): string {
  if (amountMinor === null || amountMinor === undefined) return '—';
  const formatter = new Intl.NumberFormat(locale === 'id' ? 'id-ID' : 'en-US', { style: 'currency', currency });
  const digits = formatter.resolvedOptions().maximumFractionDigits ?? 2;
  return formatter.format(amountMinor / 10 ** digits);
}

/** Convert a major-unit string typed by a user into integer minor units, or null when invalid. */
export function toMinor(value: string, currency: string): number | null {
  const digits = new Intl.NumberFormat('en-US', { style: 'currency', currency }).resolvedOptions().maximumFractionDigits ?? 2;
  if (!/^\d+(\.\d+)?$/.test(value.trim())) return null;
  const [whole, fraction = ''] = value.trim().split('.');
  if (fraction.length > digits) return null;
  return Number(whole) * 10 ** digits + Number((fraction + '0'.repeat(digits)).slice(0, digits) || '0');
}

export function idempotencyKey(): string {
  return 'egvox-' + (typeof crypto !== 'undefined' && 'randomUUID' in crypto ? crypto.randomUUID() : String(Date.now()));
}

export const Notice: React.FC<{ error?: string; notice?: string }> = ({ error, notice }) => <>
  {error && <div role="alert" className="rounded-xl border border-red-300 bg-red-50 p-3 text-sm text-red-800">{error}</div>}
  {notice && <div role="status" className="rounded-xl border border-emerald-300 bg-emerald-50 p-3 text-sm text-emerald-800">{notice}</div>}
</>;

export const LoadingBlock: React.FC = () => <div className="h-40 animate-pulse rounded-2xl bg-[var(--egvox-bg-subtle)]" />;

export const StatusPill: React.FC<{ value: string }> = ({ value }) =>
  <span className="rounded-lg bg-[var(--egvox-bg-subtle)] px-2.5 py-1 text-[11px] font-semibold">{value.replaceAll('_', ' ')}</span>;

export type FeeVersion = {
  currency: string; freelancer_gross_minor: number; platform_fee_minor: number; platform_fee_payer: string;
  processing_fee_minor: number; withholding_minor: number; recruiter_total_minor: number; freelancer_net_minor: number;
};

export const FeeWaterfall: React.FC<{ v: FeeVersion; locale: string; viewer: 'recruiter' | 'freelancer' }> = ({ v, locale, viewer }) => {
  const id = locale === 'id';
  const row = (label: string, value: number, strong = false) => <div className={'flex justify-between gap-3 ' + (strong ? 'font-bold' : '')}><span>{label}</span><span className="tabular-nums">{formatMinor(value, v.currency, locale)}</span></div>;
  return <div className="space-y-1 rounded-xl bg-[var(--egvox-bg-canvas)] p-3 text-xs">
    {row(id ? 'Bruto freelancer' : 'Freelancer gross', v.freelancer_gross_minor)}
    {row((id ? 'Biaya platform' : 'Platform fee') + ` (${id ? 'ditanggung' : 'paid by'} ${v.platform_fee_payer})`, v.platform_fee_minor)}
    {row(id ? 'Biaya pemrosesan pembayaran' : 'Payment processing fee', v.processing_fee_minor)}
    {row(id ? 'Potongan pajak/withholding' : 'Tax / withholding', v.withholding_minor)}
    <div className="my-1 border-t border-[var(--egvox-border-default)]" />
    {viewer === 'recruiter' && row(id ? 'Total komitmen perekrut' : 'Recruiter total commitment', v.recruiter_total_minor, true)}
    {row(id ? 'Estimasi diterima freelancer (neto)' : 'Estimated freelancer net payout', v.freelancer_net_minor, viewer === 'freelancer')}
    {viewer === 'freelancer' && row(id ? 'Total komitmen perekrut' : 'Recruiter total commitment', v.recruiter_total_minor)}
  </div>;
};

export const PhaseUnavailable: React.FC<{ locale: string; title: string; phase: string; description?: string }> = ({ locale, title, phase, description }) =>
  <section className={card}>
    <h2 className="font-bold">{title}</h2>
    <p className="mt-2 text-sm text-[var(--egvox-text-secondary)]">{description || (locale === 'id'
      ? 'Modul ini belum tersedia. Tidak ada data contoh yang ditampilkan.'
      : 'This module is not available yet. No sample data is shown.')}</p>
    <p className="mt-3 inline-block rounded-lg bg-[var(--egvox-bg-subtle)] px-3 py-1 text-xs font-semibold">{phase}</p>
  </section>;
