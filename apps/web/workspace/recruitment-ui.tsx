'use client';
// Shared Phase 07 UI helpers in the existing Web PWA visual language (tokens: --egvox-*, brand teal #027F86).
import React from 'react';
import { statusLabel } from '@/packages/i18n/status-labels';
import { useAppState } from '@/lib/hooks/useAppState';

export const card = 'rounded-2xl border border-[var(--egvox-border-default)] bg-[var(--egvox-bg-surface)] p-5';
export const input = 'mt-1 w-full rounded-lg border bg-[var(--egvox-bg-canvas)] p-2 text-sm';
export const primaryBtn = 'rounded-xl bg-[#027F86] px-4 py-2 text-sm font-semibold text-white disabled:opacity-50';
/** For an action that cannot be undone. */
export const dangerBtn = 'rounded-xl bg-[var(--egvox-danger-solid)] px-4 py-2 text-sm font-semibold text-white disabled:opacity-50';
export const secondaryBtn = 'rounded-lg border px-3 py-2 text-xs font-semibold disabled:opacity-50';

/** Format integer minor units for an ISO-4217 currency without floating-point accumulation. */
// ISO 4217 minor-unit exponents used by the API (ADR-0003). IDR minor units are sen (x100) and must be whole rupiah, so
// they are displayed without decimals; Intl's own IDR fraction digits (0) must not be used to convert amounts.
const MINOR_EXPONENT: Record<string, number> = { USD: 2, IDR: 2 };
const WHOLE_UNITS_ONLY = new Set(['IDR']);
export function minorExponent(currency: string): number { return MINOR_EXPONENT[currency] ?? 2; }

export function formatMinor(amountMinor: number | null | undefined, currency: string, locale: string): string {
  if (amountMinor === null || amountMinor === undefined) return '—';
  const whole = WHOLE_UNITS_ONLY.has(currency);
  const formatter = new Intl.NumberFormat(locale === 'id' ? 'id-ID' : 'en-US', { style: 'currency', currency, minimumFractionDigits: whole ? 0 : 2, maximumFractionDigits: whole ? 0 : 2 });
  return formatter.format(amountMinor / 10 ** minorExponent(currency));
}

/** Convert a major-unit string typed by a user into integer minor units, or null when invalid (IDR: whole rupiah only). */
export function toMinor(value: string, currency: string): number | null {
  const digits = minorExponent(currency);
  const allowed = WHOLE_UNITS_ONLY.has(currency) ? 0 : digits;
  const cleaned = value.trim().replace(/[ ,_]/g, '');
  if (!/^\d+(\.\d+)?$/.test(cleaned)) return null;
  const [whole, fraction = ''] = cleaned.split('.');
  if (fraction.length > allowed) return null;
  const minor = Number(whole) * 10 ** digits + Number((fraction + '0'.repeat(digits)).slice(0, digits) || '0');
  return Number.isSafeInteger(minor) ? minor : null;
}

export function idempotencyKey(): string {
  return 'egvox-' + (typeof crypto !== 'undefined' && 'randomUUID' in crypto ? crypto.randomUUID() : String(Date.now()));
}

export const Notice: React.FC<{ error?: string; notice?: string }> = ({ error, notice }) => <>
  {error && <div role="alert" className="rounded-xl border border-red-300 bg-red-50 p-3 text-sm text-red-800">{error}</div>}
  {notice && <div role="status" className="rounded-xl border border-emerald-300 bg-emerald-50 p-3 text-sm text-emerald-800">{notice}</div>}
</>;

export const LoadingBlock: React.FC = () => <div className="h-40 animate-pulse rounded-2xl bg-[var(--egvox-bg-subtle)]" />;

export const StatusPill: React.FC<{ value: string }> = ({ value }) => {
  const { locale } = useAppState();
  return <span className="rounded-lg bg-[var(--egvox-bg-subtle)] px-2.5 py-1 text-[11px] font-semibold">{statusLabel(value, locale)}</span>;
};
export { statusLabel };

export type FeeVersion = {
  currency: string; freelancer_gross_minor: number; platform_fee_minor: number; platform_fee_payer: string; admin_fee_minor?: number | null; transaction_fee_minor?: number | null;
  processing_fee_minor: number; withholding_minor: number; recruiter_total_minor: number; freelancer_net_minor: number;
};

/** Freelancer-borne fee disclosure (ADR-0003): recruiter pays gross; service, admin and transaction fees and withholding are deducted from it. */
export const FeeWaterfall: React.FC<{ v: FeeVersion; locale: string; viewer: 'recruiter' | 'freelancer' }> = ({ v, locale, viewer }) => {
  const id = locale === 'id';
  const freelancerBorne = v.platform_fee_payer === 'freelancer';
  const row = (label: string, value: number, strong = false, deduct = false) => <div className={'flex justify-between gap-3 ' + (strong ? 'font-bold' : '')}><span>{label}</span><span className="tabular-nums">{deduct && value ? '− ' : ''}{formatMinor(value, v.currency, locale)}</span></div>;
  return <div className="space-y-1 rounded-xl bg-[var(--egvox-bg-canvas)] p-3 text-xs">
    {row(id ? 'Nilai bruto (dibayar perekrut)' : 'Gross amount (paid by recruiter)', v.freelancer_gross_minor)}
    {freelancerBorne ? <>
      {row(id ? 'Biaya layanan EgvoX' : 'EgvoX service fee', v.platform_fee_minor, false, true)}
      {row(id ? 'Biaya admin' : 'Admin fee', v.admin_fee_minor ?? 0, false, true)}
      {row(id ? 'Biaya transaksi' : 'Transaction fee', v.transaction_fee_minor ?? 0, false, true)}
    </> : <>
      {row((id ? 'Biaya platform' : 'Platform fee') + ` (${id ? 'ditanggung' : 'paid by'} ${v.platform_fee_payer})`, v.platform_fee_minor)}
      {row(id ? 'Biaya pemrosesan pembayaran' : 'Payment processing fee', v.processing_fee_minor)}
    </>}
    {row(id ? 'Potongan pajak/withholding' : 'Tax / withholding', v.withholding_minor, false, true)}
    <div className="my-1 border-t border-[var(--egvox-border-default)]" />
    {viewer === 'recruiter' && row(id ? 'Total komitmen perekrut' : 'Recruiter total commitment', v.recruiter_total_minor, true)}
    {row(id ? 'Estimasi diterima freelancer (neto)' : 'Estimated freelancer net payout', v.freelancer_net_minor, viewer === 'freelancer')}
    {viewer === 'freelancer' && row(id ? 'Total komitmen perekrut' : 'Recruiter total commitment', v.recruiter_total_minor)}
    {freelancerBorne && <p className="pt-1 text-[10px] text-[var(--egvox-text-muted)]">{id ? 'Seluruh biaya ditanggung freelancer dan dipotong dari nilai bruto.' : 'All fees are borne by the freelancer and deducted from the gross amount.'}</p>}
  </div>;
};

export const PhaseUnavailable: React.FC<{ locale: string; title: string; phase?: string; description?: string }> = ({ locale, title, description }) =>
  <section className={card}>
    <h2 className="font-bold">{title}</h2>
    <p className="mt-2 text-sm text-[var(--egvox-text-secondary)]">{description || (locale === 'id'
      ? 'Modul ini belum tersedia. Tidak ada data contoh yang ditampilkan.'
      : 'This module is not available yet. No sample data is shown.')}</p>
  </section>;
