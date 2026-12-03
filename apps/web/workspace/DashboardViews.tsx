'use client';
// Persona dashboards: KPI tiles, monthly charts, status breakdowns with progress and recent transactions.
// Every figure comes from GET /dashboard/analytics (public.dashboard_analytics over persisted records). No sample data:
// a persona without records sees zero values and honest empty states.
import React, { useEffect, useMemo, useState } from 'react';
import { egvoxApi } from '@/lib/egvox-api';
import { useAppState } from '@/lib/hooks/useAppState';
import { statusLabel } from '@/packages/i18n/status-labels';
import { card, formatMinor, LoadingBlock, Notice, secondaryBtn, primaryBtn } from './recruitment-ui';

export type DashScope = 'freelancer' | 'vendor' | 'enterprise' | 'platform' | 'dataops';
type MoneyPoint = { month: string; currency: string; value: number };
type CountPoint = { month: string; value: number };
type Analytics = {
  scope: DashScope; months: number; generated_at: string; money_visible?: boolean;
  money: Record<string, number | string>[];
  series: Record<string, (MoneyPoint | CountPoint)[]>;
  breakdowns: Record<string, Record<string, number>>;
  totals: Record<string, number>;
  transactions: { at: string; kind: string; account?: string; direction?: string; currency: string; amount_minor: number; reference?: string; region?: string }[];
};
type T = (en: string, id: string) => string;

const SERIES_COLOR = ['var(--egvox-viz-1)', 'var(--egvox-viz-2)', 'var(--egvox-viz-3)', 'var(--egvox-viz-4)'];
const DONE = new Set(['paid', 'accepted', 'finalized', 'completed', 'delivered', 'published', 'active', 'approved', 'closed']);
const IN_PROGRESS = new Set(['queued', 'pending_provider', 'assigned', 'in_progress', 'submitted', 'reviewer_assigned', 'review', 'in_review', 'revision_requested',
  'funding_pending', 'funding_confirmed', 'planning', 'ready', 'ready_for_review', 'quarantined', 'technical_validation', 'human_review', 'validated', 'under_review']);

const monthLabel = (m: string, locale: string) => new Date(m + '-01T00:00:00Z').toLocaleDateString(locale === 'id' ? 'id-ID' : 'en-US', { month: 'short', timeZone: 'UTC' });
const compact = (n: number, currency: string | null, locale: string) => currency
  ? new Intl.NumberFormat(locale === 'id' ? 'id-ID' : 'en-US', { style: 'currency', currency, notation: 'compact', maximumFractionDigits: 1 }).format(n / 100)
  : new Intl.NumberFormat(locale === 'id' ? 'id-ID' : 'en-US', { notation: 'compact', maximumFractionDigits: 1 }).format(n);

// ---------------------------------------------------------------------------------------------- KPI tile
const Kpi: React.FC<{ label: string; value: string; hint?: string }> = ({ label, value, hint }) =>
  <div className="rounded-2xl border border-[var(--egvox-border-default)] bg-[var(--egvox-bg-surface)] p-4">
    <p className="text-xs font-medium text-[var(--egvox-text-muted)]">{label}</p>
    <p className="mt-2 text-xl font-bold tabular-nums text-[var(--egvox-text-primary)]">{value}</p>
    {hint && <p className="mt-1 text-[11px] text-[var(--egvox-text-muted)]">{hint}</p>}
  </div>;

// ---------------------------------------------------------------------------------------------- column chart (one axis)
type ChartSeries = { key: string; label: string; points: { month: string; value: number }[] };
export const ColumnChart: React.FC<{ title: string; series: ChartSeries[]; currency: string | null; empty: string }> = ({ title, series, currency, empty }) => {
  const { locale } = useAppState();
  const [hover, setHover] = useState<number | null>(null);
  const months = series[0]?.points.map((p) => p.month) || [];
  const max = Math.max(0, ...series.flatMap((s) => s.points.map((p) => p.value)));
  const hasData = max > 0;
  const W = 560, H = 200, padL = 52, padB = 24, padT = 12, plotW = W - padL - 8, plotH = H - padB - padT;
  const ticks = hasData ? [0, 0.5, 1].map((f) => f * max) : [];
  const groupW = months.length ? plotW / months.length : plotW;
  const barW = Math.max(4, Math.min(22, (groupW - 10) / Math.max(series.length, 1) - 2));
  const fmt = (v: number) => currency ? formatMinor(v, currency, locale) : v.toLocaleString(locale === 'id' ? 'id-ID' : 'en-US');
  return <section className={card}>
    <div className="flex flex-wrap items-baseline justify-between gap-2"><h3 className="font-bold">{title}</h3>
      {series.length > 1 && <ul className="flex flex-wrap gap-3 text-xs text-[var(--egvox-text-secondary)]">{series.map((s, i) => <li key={s.key} className="flex items-center gap-1.5">
        <span aria-hidden className="inline-block h-2.5 w-2.5 rounded-sm" style={{ background: SERIES_COLOR[i] }} />{s.label}</li>)}</ul>}</div>
    {!hasData ? <p className="mt-6 mb-4 text-sm text-[var(--egvox-text-secondary)]">{empty}</p> : <div className="relative mt-3">
      <svg viewBox={`0 0 ${W} ${H}`} className="h-auto w-full" role="img" aria-label={title} onMouseLeave={() => setHover(null)}>
        {ticks.map((t, i) => { const y = padT + plotH - (t / max) * plotH; return <g key={i}>
          <line x1={padL} x2={W - 8} y1={y} y2={y} stroke="var(--egvox-border-default)" strokeWidth={1} strokeDasharray={i ? '3 3' : undefined} />
          <text x={padL - 6} y={y + 3} textAnchor="end" fontSize={10} fill="var(--egvox-text-muted)">{compact(t, currency, locale)}</text></g>; })}
        {months.map((m, gi) => { const gx = padL + gi * groupW; const total = series.length * (barW + 2) - 2; const x0 = gx + (groupW - total) / 2;
          return <g key={m}>
            {hover === gi && <rect x={gx + 1} y={padT} width={groupW - 2} height={plotH} fill="var(--egvox-bg-subtle)" />}
            {series.map((s, si) => { const v = s.points[gi]?.value || 0; const h = (v / max) * plotH; const y = padT + plotH - h; const x = x0 + si * (barW + 2);
              return h > 0 ? <path key={s.key} d={`M${x},${padT + plotH} V${y + Math.min(4, h)} Q${x},${y} ${x + Math.min(4, barW / 2)},${y} H${x + barW - Math.min(4, barW / 2)} Q${x + barW},${y} ${x + barW},${y + Math.min(4, h)} V${padT + plotH} Z`} fill={SERIES_COLOR[si]} /> : null; })}
            <text x={gx + groupW / 2} y={H - 8} textAnchor="middle" fontSize={10} fill="var(--egvox-text-muted)">{monthLabel(m, locale)}</text>
            <rect x={gx} y={padT} width={groupW} height={plotH + padB} fill="transparent" onMouseEnter={() => setHover(gi)} onFocus={() => setHover(gi)} tabIndex={0}
              aria-label={`${monthLabel(m, locale)}: ${series.map((s) => s.label + ' ' + fmt(s.points[gi]?.value || 0)).join(', ')}`} />
          </g>; })}
      </svg>
      {hover !== null && months[hover] && <div role="status" className="pointer-events-none absolute top-0 rounded-lg border border-[var(--egvox-border-default)] bg-[var(--egvox-bg-surface)] px-3 py-2 text-xs shadow-md"
        style={{ left: `min(calc(${((padL + hover * groupW + groupW / 2) / W) * 100}% + 8px), calc(100% - 180px))` }}>
        <p className="font-semibold">{monthLabel(months[hover], locale)} {months[hover].slice(0, 4)}</p>
        {series.map((s, i) => <p key={s.key} className="mt-1 flex items-center gap-1.5"><span aria-hidden className="inline-block h-2 w-2 rounded-sm" style={{ background: SERIES_COLOR[i] }} />
          <span className="text-[var(--egvox-text-secondary)]">{s.label}</span><span className="ml-auto pl-3 font-semibold tabular-nums">{fmt(s.points[hover]?.value || 0)}</span></p>)}
      </div>}
      <details className="mt-2 text-xs"><summary className="cursor-pointer text-[var(--egvox-text-muted)]">{locale === 'id' ? 'Lihat sebagai tabel' : 'View as table'}</summary>
        <table className="mt-2 w-full text-left"><thead><tr><th className="py-1 font-semibold">{locale === 'id' ? 'Bulan' : 'Month'}</th>{series.map((s) => <th key={s.key} className="py-1 text-right font-semibold">{s.label}</th>)}</tr></thead>
          <tbody>{months.map((m, i) => <tr key={m} className="border-t border-[var(--egvox-border-default)]"><td className="py-1">{m}</td>{series.map((s) => <td key={s.key} className="py-1 text-right tabular-nums">{fmt(s.points[i]?.value || 0)}</td>)}</tr>)}</tbody></table></details>
    </div>}
  </section>;
};

// ---------------------------------------------------------------------------------------------- status breakdown + progress
export const StatusBreakdown: React.FC<{ title: string; counts: Record<string, number> | undefined; empty: string; t: T }> = ({ title, counts, empty, t }) => {
  const { locale } = useAppState();
  const entries = Object.entries(counts || {}).filter(([, n]) => n > 0).sort((a, b) => b[1] - a[1]);
  const total = entries.reduce((s, [, n]) => s + n, 0);
  const done = entries.filter(([k]) => DONE.has(k)).reduce((s, [, n]) => s + n, 0);
  const progress = entries.filter(([k]) => IN_PROGRESS.has(k)).reduce((s, [, n]) => s + n, 0);
  const max = Math.max(1, ...entries.map(([, n]) => n));
  return <section className={card}>
    <div className="flex items-baseline justify-between gap-2"><h3 className="font-bold">{title}</h3><span className="text-xs text-[var(--egvox-text-muted)] tabular-nums">{total} {t('total', 'total')}</span></div>
    {!total ? <p className="mt-4 text-sm text-[var(--egvox-text-secondary)]">{empty}</p> : <>
      <div className="mt-3" aria-label={t('Progress', 'Progres')}>
        <div className="flex h-2.5 w-full gap-[2px] overflow-hidden rounded-full bg-[var(--egvox-bg-subtle)]">
          {done > 0 && <div style={{ width: `${(done / total) * 100}%`, background: 'var(--egvox-viz-1)' }} />}
          {progress > 0 && <div style={{ width: `${(progress / total) * 100}%`, background: 'var(--egvox-viz-2)' }} />}
        </div>
        <p className="mt-1.5 flex flex-wrap gap-x-4 text-[11px] text-[var(--egvox-text-secondary)]">
          <span><span aria-hidden className="mr-1 inline-block h-2 w-2 rounded-sm" style={{ background: 'var(--egvox-viz-1)' }} />{t('Completed', 'Selesai')} {done} ({Math.round((done / total) * 100)}%)</span>
          <span><span aria-hidden className="mr-1 inline-block h-2 w-2 rounded-sm" style={{ background: 'var(--egvox-viz-2)' }} />{t('In progress', 'Berjalan')} {progress} ({Math.round((progress / total) * 100)}%)</span></p>
      </div>
      <ul className="mt-3 space-y-1.5">{entries.map(([k, n]) => <li key={k} className="grid grid-cols-[minmax(0,9rem)_1fr_auto] items-center gap-2 text-xs" title={`${statusLabel(k, locale)}: ${n}`}>
        <span className="truncate text-[var(--egvox-text-secondary)]">{statusLabel(k, locale)}</span>
        <span className="h-2 rounded-r bg-[var(--egvox-bg-subtle)]"><span className="block h-2 rounded-r" style={{ width: `${(n / max) * 100}%`, background: 'var(--egvox-viz-3)' }} /></span>
        <span className="tabular-nums font-semibold">{n}</span></li>)}</ul></>}
  </section>;
};

// ---------------------------------------------------------------------------------------------- scope configuration
type MoneyKpi = { key: string; en: string; id: string };
type ChartDef = { en: string; id: string; keys: { key: string; en: string; id: string }[]; money: boolean };
type BreakdownDef = { key: string; en: string; id: string };
const CONFIG: Record<DashScope, { money: MoneyKpi[]; totals: MoneyKpi[]; charts: ChartDef[]; breakdowns: BreakdownDef[] }> = {
  freelancer: {
    money: [{ key: 'earned_minor', en: 'Total earnings (accepted work)', id: 'Total pendapatan (pekerjaan diterima)' }, { key: 'payable_minor', en: 'Payable now', id: 'Dapat dicairkan' },
      { key: 'in_progress_minor', en: 'Payout in progress', id: 'Payout dalam proses' }, { key: 'paid_out_minor', en: 'Paid out', id: 'Sudah dibayarkan' }],
    totals: [{ key: 'accepted_units', en: 'Accepted units', id: 'Unit diterima' }, { key: 'accepted_annotation_tasks', en: 'Accepted annotation tasks', id: 'Tugas anotasi diterima' }],
    charts: [{ en: 'Earnings vs payouts per month', id: 'Pendapatan vs payout per bulan', money: true, keys: [{ key: 'earnings', en: 'Earnings', id: 'Pendapatan' }, { key: 'payouts', en: 'Payouts', id: 'Payout' }] },
      { en: 'Accepted units per month', id: 'Unit diterima per bulan', money: false, keys: [{ key: 'accepted_units', en: 'Acceptances', id: 'Penerimaan' }] }],
    breakdowns: [{ key: 'work_orders', en: 'Work Orders', id: 'Work Order' }, { key: 'qa_reviews', en: 'Submitted work (QA)', id: 'Pekerjaan diajukan (QA)' },
      { key: 'annotation_tasks', en: 'Annotation tasks', id: 'Tugas anotasi' }, { key: 'payouts', en: 'Payout requests', id: 'Permintaan payout' }],
  },
  vendor: {
    money: [{ key: 'topups_minor', en: 'Top-ups settled (in)', id: 'Top-up settled (masuk)' }, { key: 'spent_minor', en: 'Spent on accepted work', id: 'Pengeluaran pekerjaan diterima' },
      { key: 'available_minor', en: 'Available balance', id: 'Saldo tersedia' }, { key: 'committed_minor', en: 'Committed to Work Orders', id: 'Terikat ke Work Order' },
      { key: 'reserved_minor', en: 'Reserved for offers', id: 'Direservasi untuk penawaran' }, { key: 'refunded_minor', en: 'Withdrawn (refunded)', id: 'Ditarik (refund)' }],
    totals: [{ key: 'accepted_units', en: 'Accepted units', id: 'Unit diterima' }],
    charts: [{ en: 'Top-ups vs spending per month', id: 'Top-up vs pengeluaran per bulan', money: true, keys: [{ key: 'topups', en: 'Top-ups', id: 'Top-up' }, { key: 'spend', en: 'Spending', id: 'Pengeluaran' }] },
      { en: 'Accepted units per month', id: 'Unit diterima per bulan', money: false, keys: [{ key: 'accepted_units', en: 'Acceptances', id: 'Penerimaan' }] }],
    breakdowns: [{ key: 'projects', en: 'Projects', id: 'Proyek' }, { key: 'work_orders', en: 'Work Orders', id: 'Work Order' }, { key: 'qa_reviews', en: 'QA reviews', id: 'Review QA' },
      { key: 'annotation_tasks', en: 'Annotation tasks', id: 'Tugas anotasi' }, { key: 'dataset_packages', en: 'Dataset packages', id: 'Paket dataset' }],
  },
  enterprise: {
    money: [{ key: 'invoiced_minor', en: 'Invoiced', id: 'Ditagihkan' }, { key: 'paid_minor', en: 'Paid (spending)', id: 'Dibayar (pengeluaran)' }, { key: 'outstanding_minor', en: 'Outstanding', id: 'Belum dibayar' }],
    totals: [],
    charts: [{ en: 'Invoiced vs paid per month', id: 'Ditagihkan vs dibayar per bulan', money: true, keys: [{ key: 'invoiced', en: 'Invoiced', id: 'Ditagihkan' }, { key: 'paid', en: 'Paid', id: 'Dibayar' }] },
      { en: 'Deliveries per month', id: 'Pengiriman per bulan', money: false, keys: [{ key: 'deliveries', en: 'Deliveries', id: 'Pengiriman' }] }],
    breakdowns: [{ key: 'projects', en: 'Official Projects', id: 'Proyek Resmi' }, { key: 'milestones', en: 'Milestones', id: 'Milestone' }, { key: 'deliveries', en: 'Deliveries', id: 'Pengiriman' }, { key: 'invoices', en: 'Invoices', id: 'Faktur' }],
  },
  platform: {
    money: [{ key: 'gmv_minor', en: 'Turnover (settled payments)', id: 'Omset (pembayaran settled)' }, { key: 'revenue_minor', en: 'Platform revenue (fees)', id: 'Pendapatan platform (fee)' },
      { key: 'outflow_minor', en: 'Outflow (payouts + refunds)', id: 'Pengeluaran (payout + refund)' }, { key: 'open_payouts_minor', en: 'Open payout requests', id: 'Payout belum selesai' }],
    totals: [{ key: 'users', en: 'Users', id: 'Pengguna' }, { key: 'freelancers', en: 'Freelancers', id: 'Freelancer' }, { key: 'organizations', en: 'Organizations', id: 'Organisasi' }, { key: 'accepted_units', en: 'Accepted units', id: 'Unit diterima' }],
    charts: [{ en: 'Turnover vs outflow per month', id: 'Omset vs pengeluaran per bulan', money: true, keys: [{ key: 'gmv', en: 'Turnover', id: 'Omset' }, { key: 'outflow', en: 'Outflow', id: 'Pengeluaran' }] },
      { en: 'Platform revenue per month', id: 'Pendapatan platform per bulan', money: true, keys: [{ key: 'revenue', en: 'Revenue', id: 'Pendapatan' }] },
      { en: 'New accounts per month', id: 'Akun baru per bulan', money: false, keys: [{ key: 'signups', en: 'Sign-ups', id: 'Pendaftaran' }] }],
    breakdowns: [{ key: 'work_orders', en: 'Work Orders', id: 'Work Order' }, { key: 'projects', en: 'Marketplace projects', id: 'Proyek marketplace' }, { key: 'official_projects', en: 'Official Projects', id: 'Proyek Resmi' },
      { key: 'payouts', en: 'Payouts', id: 'Payout' }, { key: 'organizations', en: 'Organizations by type', id: 'Organisasi per jenis' }],
  },
  dataops: {
    money: [], totals: [{ key: 'accepted_units', en: 'Accepted units', id: 'Unit diterima' }],
    charts: [{ en: 'Uploads and QA decisions per month', id: 'Upload dan keputusan QA per bulan', money: false, keys: [{ key: 'uploads', en: 'Uploads', id: 'Upload' }, { key: 'qa_decisions', en: 'QA decisions', id: 'Keputusan QA' }] },
      { en: 'Annotations accepted and packages delivered', id: 'Anotasi diterima dan paket terkirim', money: false, keys: [{ key: 'annotation_accepted', en: 'Annotations accepted', id: 'Anotasi diterima' }, { key: 'packages_delivered', en: 'Packages delivered', id: 'Paket terkirim' }] }],
    breakdowns: [{ key: 'media', en: 'Media pipeline', id: 'Pipeline media' }, { key: 'qa_reviews', en: 'QA reviews', id: 'Review QA' }, { key: 'annotation_tasks', en: 'Annotation tasks', id: 'Tugas anotasi' },
      { key: 'dataset_packages', en: 'Dataset packages', id: 'Paket dataset' }, { key: 'official_projects', en: 'Official Projects', id: 'Proyek Resmi' }],
  },
};

const KIND_LABEL: Record<string, [string, string]> = {
  topup_settled: ['Top-up settled', 'Top-up settled'], reservation: ['Reservation', 'Reservasi'], reservation_release: ['Reservation released', 'Reservasi dilepas'], commitment: ['Commitment', 'Komitmen'],
  refund_requested: ['Withdrawal requested', 'Penarikan diajukan'], refund_succeeded: ['Withdrawal completed', 'Penarikan selesai'], refund_failed_reversal: ['Withdrawal reversed', 'Penarikan dibatalkan'],
  payout_requested: ['Payout requested', 'Payout diajukan'], payout_paid: ['Payout paid', 'Payout dibayar'], payout_failed_reversal: ['Payout returned', 'Payout dikembalikan'],
  milestone_acceptance: ['Accepted work', 'Pekerjaan diterima'], compensation: ['Compensation', 'Kompensasi'], enterprise_invoice_settled: ['Invoice settled', 'Faktur lunas'],
  enterprise_invoice_paid: ['Invoice paid', 'Faktur dibayar'], enterprise_invoice_issued: ['Invoice issued', 'Faktur terbit'], enterprise_invoice_void: ['Invoice void', 'Faktur batal'],
};

export const PersonaDashboard: React.FC<{ scope: DashScope; organizationId?: string | null; title?: string }> = ({ scope, organizationId, title }) => {
  const { locale } = useAppState(); const id = locale === 'id'; const t: T = (en, idv) => (id ? idv : en);
  const [months, setMonths] = useState(6); const [data, setData] = useState<Analytics | null>(null); const [error, setError] = useState(''); const [currency, setCurrency] = useState<string | null>(null);
  useEffect(() => {
    if ((scope === 'vendor' || scope === 'enterprise') && !organizationId) return;
    let active = true;
    const q = '/dashboard/analytics?scope=' + scope + '&months=' + months + (organizationId ? '&organization_id=' + organizationId : '');
    void egvoxApi<Analytics>(q).then((r) => { if (active) { setData(r); setError(''); } })
      .catch((e) => { if (active) setError(e instanceof Error ? e.message : (id ? 'Tidak dapat memuat dasbor' : 'Unable to load the dashboard')); });
    return () => { active = false; };
  }, [scope, organizationId, months, id]);
  const currencies = useMemo(() => Array.from(new Set([...(data?.money || []).map((m) => String(m.currency)),
    ...Object.values(data?.series || {}).flat().map((p) => (p as MoneyPoint).currency).filter(Boolean)])), [data]);
  const cur = currency && currencies.includes(currency) ? currency : currencies[0] || null;
  const cfg = CONFIG[scope];
  if (error) return <Notice error={error} />;
  if (!data) return <LoadingBlock />;
  const money = data.money.find((m) => m.currency === cur);
  const pick = (key: string, money: boolean) => (data.series[key] || []).filter((p) => !money || (p as MoneyPoint).currency === cur).map((p) => ({ month: p.month, value: Number(p.value) }));
  const monthsAxis = (data.series[cfg.charts[0]?.keys[0]?.key] || []).map((p) => p.month);
  const fill = (pts: { month: string; value: number }[]) => { const axis = Array.from(new Set([...monthsAxis.length ? monthsAxis : pts.map((p) => p.month)])).sort();
    return axis.map((m) => ({ month: m, value: pts.filter((p) => p.month === m).reduce((s, p) => s + p.value, 0) })); };
  return <div className="space-y-4">
    <section className={card + ' flex flex-wrap items-center justify-between gap-3'}>
      <div><h2 className="text-lg font-bold">{title || t('Dashboard', 'Dasbor')}</h2>
        <p className="text-xs text-[var(--egvox-text-muted)]">{t('Computed from recorded transactions and work records. Updated', 'Dihitung dari transaksi dan catatan kerja yang tersimpan. Diperbarui')} {new Date(data.generated_at).toLocaleString(id ? 'id-ID' : 'en-US')}</p></div>
      <div className="flex flex-wrap items-center gap-2">
        {currencies.length > 1 && <div className="flex gap-1" role="group" aria-label={t('Currency', 'Mata uang')}>{currencies.map((c) => <button key={c} type="button" onClick={() => setCurrency(c)} className={c === cur ? primaryBtn : secondaryBtn}>{c}</button>)}</div>}
        <div className="flex gap-1" role="group" aria-label={t('Period', 'Periode')}>{[3, 6, 12].map((m) => <button key={m} type="button" onClick={() => { if (m !== months) { setData(null); setMonths(m); } }} className={m === months ? primaryBtn : secondaryBtn}>{m} {t('mo', 'bln')}</button>)}</div>
      </div>
    </section>
    {scope === 'vendor' && data.money_visible === false && <p className="text-xs text-[var(--egvox-text-muted)]">{t('Financial figures are visible to members with billing access.', 'Angka keuangan hanya terlihat oleh anggota dengan akses billing.')}</p>}
    {(cfg.money.length > 0 && (scope !== 'vendor' || data.money_visible !== false)) && <section className="grid gap-3 sm:grid-cols-2 lg:grid-cols-4">
      {cfg.money.map((k) => <Kpi key={k.key} label={t(k.en, k.id)} value={cur && money ? formatMinor(Number(money[k.key] || 0), cur, locale) : '—'} hint={!money ? t('No transactions yet', 'Belum ada transaksi') : undefined} />)}</section>}
    {cfg.totals.length > 0 && <section className="grid gap-3 sm:grid-cols-2 lg:grid-cols-4">{cfg.totals.map((k) => <Kpi key={k.key} label={t(k.en, k.id)} value={Number(data.totals[k.key] || 0).toLocaleString(id ? 'id-ID' : 'en-US', { maximumFractionDigits: 2 })} />)}</section>}
    <div className="grid gap-4 lg:grid-cols-2">{cfg.charts.filter((c) => !c.money || (scope !== 'vendor' || data.money_visible !== false)).map((c) =>
      <ColumnChart key={c.en} title={t(c.en, c.id) + (c.money && cur ? ` (${cur})` : '')} currency={c.money ? cur : null} empty={t('No activity in this period.', 'Belum ada aktivitas pada periode ini.')}
        series={c.keys.map((k) => ({ key: k.key, label: t(k.en, k.id), points: fill(pick(k.key, c.money)) }))} />)}</div>
    <div className="grid gap-4 md:grid-cols-2 xl:grid-cols-3">{cfg.breakdowns.map((b) => <StatusBreakdown key={b.key} title={t(b.en, b.id)} counts={data.breakdowns[b.key]} empty={t('No records yet.', 'Belum ada data.')} t={t} />)}</div>
    {data.transactions.length > 0 || cfg.money.length > 0 ? <section className={card}><h3 className="font-bold">{t('Recent transactions', 'Transaksi terbaru')}</h3>
      {!data.transactions.length ? <p className="mt-2 text-sm text-[var(--egvox-text-secondary)]">{t('No transactions yet.', 'Belum ada transaksi.')}</p> :
        <div className="mt-2 overflow-x-auto"><table className="w-full min-w-[480px] text-left text-sm"><thead className="text-xs text-[var(--egvox-text-muted)]"><tr>
          <th className="py-1.5 font-medium">{t('Date', 'Tanggal')}</th><th className="py-1.5 font-medium">{t('Type', 'Jenis')}</th><th className="py-1.5 text-right font-medium">{t('Amount', 'Jumlah')}</th></tr></thead>
          <tbody>{data.transactions.map((x, i) => <tr key={i} className="border-t border-[var(--egvox-border-default)]">
            <td className="py-1.5 text-xs text-[var(--egvox-text-secondary)]">{new Date(x.at).toLocaleString(id ? 'id-ID' : 'en-US')}</td>
            <td className="py-1.5">{KIND_LABEL[x.kind] ? t(KIND_LABEL[x.kind][0], KIND_LABEL[x.kind][1]) : x.kind}{x.reference ? <span className="ml-1 font-mono text-xs text-[var(--egvox-text-muted)]">{x.reference}</span> : null}</td>
            <td className="py-1.5 text-right tabular-nums">{x.direction === 'debit' && (x.account === 'freelancer_payable' || x.account === 'recruiter_available') ? '−' : ''}{formatMinor(Number(x.amount_minor), String(x.currency).trim(), locale)}</td></tr>)}</tbody></table></div>}</section> : null}
  </div>;
};
