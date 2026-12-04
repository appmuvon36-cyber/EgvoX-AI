'use client';
// Freelancer referral program (ADR-0004), modelled on Atlas Capture's "Bring a friend. You both get paid.": a personal code,
// milestone bonuses for both sides as the referred friend's QA-approved video hours grow, credited to earnings through the
// ledger. Every value comes from FastAPI (/freelancer/referral, /admin/referrals); programs are configured by the owner.
import React, { useCallback, useEffect, useMemo, useState } from 'react';
import Link from 'next/link';
import { egvoxApi } from '@/lib/egvox-api';
import { localePath } from '@/lib/locale-path';
import { useAppState } from '@/lib/hooks/useAppState';
import { card, formatMinor, input, LoadingBlock, minorExponent, Notice, primaryBtn, secondaryBtn, StatusPill, toMinor } from './recruitment-ui';

type Milestone = { sequence: number; approved_minutes: number; referrer_reward_minor: number; referee_reward_minor: number };
type Friend = { id: string; first_name: string; status: string; currency: string; approved_ms: number; created_at: string; milestones: Milestone[]; earned_minor: number };
type Reward = { id: string; milestone_sequence: number; approved_minutes: number; role: 'referrer' | 'referee'; amount_minor: number; currency: string; status: string; created_at: string };
type Overview = {
  region: string | null; code: string | null; link: string | null; can_apply_code: boolean;
  program: { id: string; currency: string; attribution_window_days: number; terms_summary: string; activated_at: string; milestones: Milestone[] } | null;
  referred_by: { id: string; referrer_first_name: string; status: string; currency: string; approved_ms: number; created_at: string; milestones: Milestone[] } | null;
  friends: Friend[]; rewards: Reward[]; totals: { currency: string; earned_minor: number; voided_minor: number }[];
};

const STORAGE_KEY = 'egvox_referral_code';
const errorText = (e: unknown, fallback: string) => (e instanceof Error ? e.message : fallback);
const post = <T,>(path: string, body?: unknown) => egvoxApi<T>(path, { method: 'POST', body: JSON.stringify(body ?? {}) });
const useT = () => { const { locale } = useAppState(); const id = locale === 'id'; const t = useMemo(() => (en: string, idn: string) => (id ? idn : en), [id]); return { id, locale, t }; };
const hours = (ms: number) => ms / 3_600_000;
const fmtHours = (h: number, locale: string) => new Intl.NumberFormat(locale === 'id' ? 'id-ID' : 'en-US', { maximumFractionDigits: 1 }).format(h);

/** Keeps a code from a /register?ref= link until the freelancer can apply it (after onboarding). Browser storage may be unavailable. */
export function rememberReferralCode(code: string | undefined | null) {
  if (!code || !/^[A-Za-z0-9]{8}$/.test(code)) return;
  try { localStorage.setItem(STORAGE_KEY, code.toUpperCase()); } catch { /* storage unavailable: the code can still be typed */ }
}
function storedReferralCode(): string {
  try { return localStorage.getItem(STORAGE_KEY) || ''; } catch { return ''; }
}
function forgetReferralCode() { try { localStorage.removeItem(STORAGE_KEY); } catch { /* ignore */ } }

const MilestoneLadder: React.FC<{ milestones: Milestone[]; currency: string; approvedMs?: number; perspective: 'referrer' | 'referee' | 'both' }> = ({ milestones, currency, approvedMs, perspective }) => {
  const { t, locale } = useT();
  return <ol className="mt-3 grid gap-2 sm:grid-cols-3">{milestones.map((m) => {
    const reached = approvedMs !== undefined && approvedMs >= m.approved_minutes * 60_000;
    const h = fmtHours(m.approved_minutes / 60, locale);
    return <li key={m.sequence} className={'rounded-xl border p-3 ' + (reached ? 'border-[#027F86] bg-[#E6F4F4]' : 'border-[var(--egvox-border-default)]')}>
      <p className="text-[11px] font-semibold uppercase tracking-wide text-[var(--egvox-text-muted)]">{t(`Milestone ${m.sequence}`, `Milestone ${m.sequence}`)}{reached ? ' · ✓' : ''}</p>
      <p className="mt-1 text-sm font-bold">{t(`${h} approved hour${m.approved_minutes === 60 ? '' : 's'}`, `${h} jam disetujui`)}</p>
      {perspective !== 'referee' && <p className="mt-1 text-xs">{perspective === 'both' ? t('Referrer', 'Pengajak') : t('You', 'Anda')}: <span className="font-semibold tabular-nums">{formatMinor(m.referrer_reward_minor, currency, locale)}</span></p>}
      {perspective !== 'referrer' && <p className="text-xs">{perspective === 'both' ? t('Friend', 'Teman') : t('You', 'Anda')}: <span className="font-semibold tabular-nums">{formatMinor(m.referee_reward_minor, currency, locale)}</span></p>}
      {perspective === 'referrer' && <p className="text-[11px] text-[var(--egvox-text-muted)]">{t('Friend', 'Teman')}: {formatMinor(m.referee_reward_minor, currency, locale)}</p>}
    </li>;
  })}</ol>;
};

const Progress: React.FC<{ approvedMs: number; milestones: Milestone[] }> = ({ approvedMs, milestones }) => {
  const { t, locale } = useT();
  const next = milestones.find((m) => approvedMs < m.approved_minutes * 60_000);
  const target = next ? next.approved_minutes * 60_000 : (milestones[milestones.length - 1]?.approved_minutes || 1) * 60_000;
  const pct = Math.min(100, Math.round((approvedMs / target) * 100));
  return <div className="mt-2">
    <div className="h-2 w-full overflow-hidden rounded-full bg-[var(--egvox-bg-subtle)]" role="progressbar" aria-valuenow={pct} aria-valuemin={0} aria-valuemax={100}><div className="h-full rounded-full bg-[#027F86]" style={{ width: `${pct}%` }} /></div>
    <p className="mt-1 text-[11px] text-[var(--egvox-text-muted)]">{fmtHours(hours(approvedMs), locale)} {t('approved hours', 'jam disetujui')}{next ? ` · ${t('next milestone at', 'milestone berikutnya di')} ${fmtHours(next.approved_minutes / 60, locale)} ${t('h', 'jam')}` : ` · ${t('all milestones reached', 'semua milestone tercapai')}`}</p>
  </div>;
};

export const FreelancerReferralView: React.FC<{ compact?: boolean; onOpen?: () => void }> = ({ compact = false, onOpen }) => {
  const { t, id, locale } = useT();
  const [data, setData] = useState<Overview | null>(null);
  const [error, setError] = useState(''); const [notice, setNotice] = useState(''); const [busy, setBusy] = useState(false);
  const [codeInput, setCodeInput] = useState('');
  const load = useCallback(async () => {
    setError('');
    try {
      let r = await egvoxApi<Overview>(`/freelancer/referral?locale=${id ? 'id' : 'en'}`);
      if (!r.code) {
        // Like Atlas Capture, every freelancer gets a personal code; it needs a completed freelancer profile.
        try { const c = await post<{ code: string; link: string }>(`/freelancer/referral/code?locale=${id ? 'id' : 'en'}`); r = { ...r, code: c.code, link: c.link }; }
        catch (e) { setError(errorText(e, t('Unable to create your referral code', 'Tidak dapat membuat kode referral Anda'))); }
      }
      if (r.can_apply_code) { const s = storedReferralCode(); if (s) setCodeInput((c) => c || s); }
      setData(r);
    } catch (e) { setError(errorText(e, t('Unable to load the referral program', 'Tidak dapat memuat program referral'))); setData(null); }
  }, [id, t]);
  useEffect(() => { let active = true; void (async () => { if (active) await load(); })(); return () => { active = false; }; }, [load]);

  const copy = async (value: string, ok: string) => { try { await navigator.clipboard.writeText(value); setNotice(ok); } catch { setError(t('Copy is not available in this browser; select the text instead.', 'Salin tidak tersedia di browser ini; pilih teksnya secara manual.')); } };
  const shareText = data?.link ? t(`Join EgvoX and get paid for approved video work. Use my referral code ${data.code}: ${data.link}`, `Gabung EgvoX dan dapatkan bayaran untuk video yang disetujui. Pakai kode referral saya ${data.code}: ${data.link}`) : '';
  const share = async () => {
    if (!data?.link) return;
    if (typeof navigator !== 'undefined' && 'share' in navigator) { try { await navigator.share({ title: 'EgvoX', text: shareText, url: data.link }); return; } catch { /* cancelled */ } }
    await copy(shareText, t('Invitation text copied.', 'Teks undangan disalin.'));
  };
  const claim = async () => {
    setBusy(true); setError(''); setNotice('');
    try { await post('/freelancer/referral/claim', { code: codeInput.trim() }); forgetReferralCode(); setNotice(t('Referral code applied. Your milestones start counting with your approved hours.', 'Kode referral diterapkan. Milestone Anda mulai dihitung dari jam yang disetujui.')); await load(); }
    catch (e) { setError(errorText(e, t('Unable to apply the code', 'Tidak dapat menerapkan kode'))); }
    finally { setBusy(false); }
  };
  const refresh = async () => {
    setBusy(true); setError(''); setNotice('');
    try { const r = await post<{ rewards_created: number }>('/freelancer/referral/refresh'); setNotice(r.rewards_created ? t(`${r.rewards_created} new bonus(es) credited.`, `${r.rewards_created} bonus baru dikreditkan.`) : t('Up to date. No new milestone reached.', 'Sudah terbaru. Belum ada milestone baru yang tercapai.')); await load(); }
    catch (e) { setError(errorText(e, t('Unable to refresh', 'Tidak dapat memperbarui'))); }
    finally { setBusy(false); }
  };

  if (!data) return <section className={card}><h2 className="font-bold">{t('Refer a friend', 'Ajak teman')}</h2><div className="mt-3"><Notice error={error} />{!error && <LoadingBlock />}</div></section>;
  const program = data.program;
  const currency = program?.currency || data.totals[0]?.currency || 'USD';
  const earned = data.totals.reduce((s, x) => s + (x.currency === currency ? x.earned_minor : 0), 0);
  const maxEach = program ? program.milestones.reduce((s, m) => s + m.referrer_reward_minor, 0) : 0;

  const codeBox = <div className="mt-3 flex flex-wrap items-center gap-2">
    <span className="rounded-xl border-2 border-dashed border-[#027F86] px-4 py-2 font-mono text-lg font-bold tracking-[0.2em]" aria-label={t('Your referral code', 'Kode referral Anda')}>{data.code || '—'}</span>
    {data.code && <button type="button" className={secondaryBtn} onClick={() => void copy(data.code as string, t('Code copied.', 'Kode disalin.'))}>{t('Copy code', 'Salin kode')}</button>}
    {data.link && <button type="button" className={secondaryBtn} onClick={() => void copy(data.link as string, t('Link copied.', 'Tautan disalin.'))}>{t('Copy link', 'Salin tautan')}</button>}
    {data.link && <a className={secondaryBtn} href={`https://wa.me/?text=${encodeURIComponent(shareText)}`} target="_blank" rel="noopener noreferrer">WhatsApp</a>}
    {data.link && <button type="button" className={primaryBtn} onClick={() => void share()}>{t('Share', 'Bagikan')}</button>}
  </div>;

  if (compact) return <section className={card}>
    <div className="flex flex-wrap items-start justify-between gap-2"><div>
      <p className="text-xs font-semibold uppercase tracking-wide text-[#027F86]">{t('Referral', 'Referral')}</p>
      <h2 className="font-bold">{t('Bring a friend. You both get paid.', 'Ajak teman. Kalian berdua dibayar.')}</h2>
      <p className="mt-1 text-xs text-[var(--egvox-text-secondary)]">{program
        ? t(`Up to ${formatMinor(maxEach, currency, locale)} for you per friend as their approved video hours reach each milestone.`, `Hingga ${formatMinor(maxEach, currency, locale)} untuk Anda per teman saat jam video mereka yang disetujui mencapai tiap milestone.`)
        : t('No referral program is active in your region yet.', 'Belum ada program referral yang aktif di wilayah Anda.')}</p></div>
      <div className="text-right"><p className="text-[11px] text-[var(--egvox-text-muted)]">{t('Referral bonuses earned', 'Bonus referral diperoleh')}</p><p className="text-xl font-bold tabular-nums">{formatMinor(earned, currency, locale)}</p>
        <p className="text-[11px] text-[var(--egvox-text-muted)]">{data.friends.length} {t('friends referred', 'teman diajak')}</p></div></div>
    <Notice error={error} notice={notice} />
    {codeBox}
    {onOpen && <button type="button" className="mt-3 text-xs font-semibold text-[#027F86] underline" onClick={onOpen}>{t('See milestones and friends', 'Lihat milestone dan teman')}</button>}
  </section>;

  return <div className="space-y-4">
    <section className={card}>
      <p className="text-xs font-semibold uppercase tracking-wide text-[#027F86]">{t('Referral program', 'Program referral')}</p>
      <h2 className="text-lg font-bold">{t('Bring a friend. You both get paid.', 'Ajak teman. Kalian berdua dibayar.')}</h2>
      <p className="mt-1 text-sm text-[var(--egvox-text-secondary)]">{t('Share your code. As your friend\'s approved video hours add up, you each earn a bonus at every milestone. Bonuses go to your earnings balance and are withdrawn like other earnings.', 'Bagikan kode Anda. Saat jam video teman Anda yang disetujui bertambah, kalian masing-masing mendapat bonus di setiap milestone. Bonus masuk ke saldo pendapatan dan ditarik seperti pendapatan lainnya.')}</p>
      <Notice error={error} notice={notice} />
      {codeBox}
      <div className="mt-4 grid gap-3 sm:grid-cols-3">
        <div className="rounded-xl bg-[var(--egvox-bg-subtle)] p-3"><p className="text-[11px] text-[var(--egvox-text-muted)]">{t('Bonuses earned', 'Bonus diperoleh')}</p><p className="text-xl font-bold tabular-nums">{formatMinor(earned, currency, locale)}</p></div>
        <div className="rounded-xl bg-[var(--egvox-bg-subtle)] p-3"><p className="text-[11px] text-[var(--egvox-text-muted)]">{t('Friends referred', 'Teman diajak')}</p><p className="text-xl font-bold tabular-nums">{data.friends.length}</p></div>
        <div className="rounded-xl bg-[var(--egvox-bg-subtle)] p-3"><p className="text-[11px] text-[var(--egvox-text-muted)]">{t('Max per friend (you)', 'Maks. per teman (Anda)')}</p><p className="text-xl font-bold tabular-nums">{program ? formatMinor(maxEach, currency, locale) : '—'}</p></div>
      </div>
      <p className="mt-3 rounded-xl bg-[var(--egvox-bg-subtle)] px-3 py-2 text-xs text-[var(--egvox-text-secondary)]">{t('Referral bonuses are paid in USD for every freelancer, including Indonesia. They appear in Earnings under International · Stripe · USD and are withdrawn through a Stripe payout account.', 'Bonus referral dibayar dalam USD untuk semua freelancer, termasuk Indonesia. Bonus tampil di Pendapatan pada tab International · Stripe · USD dan ditarik melalui akun payout Stripe.')}</p>
      <div className="mt-3 flex flex-wrap gap-3 text-xs"><Link href="/workspace?tab=earnings" className="font-semibold text-[#027F86] underline">{t('Open earnings & payouts', 'Buka pendapatan & payout')}</Link>
        <button type="button" disabled={busy} className="font-semibold text-[#027F86] underline disabled:opacity-50" onClick={() => void refresh()}>{t('Check for new milestones', 'Periksa milestone baru')}</button></div>
    </section>

    <section className={card}><h3 className="font-bold">{t('How it works', 'Cara kerjanya')}</h3>
      <ol className="mt-3 grid gap-3 text-sm sm:grid-cols-3">
        <li className="rounded-xl border p-3"><p className="font-semibold">1. {t('Share your code', 'Bagikan kode Anda')}</p><p className="mt-1 text-xs text-[var(--egvox-text-secondary)]">{t('Send your link or code to friends who want to record egocentric video.', 'Kirim tautan atau kode ke teman yang ingin merekam video egosentris.')}</p></li>
        <li className="rounded-xl border p-3"><p className="font-semibold">2. {t('They join and record', 'Teman bergabung dan merekam')}</p><p className="mt-1 text-xs text-[var(--egvox-text-secondary)]">{program ? t(`They apply your code within ${program.attribution_window_days} days of signing up, before their first approved work.`, `Teman memasukkan kode Anda dalam ${program.attribution_window_days} hari sejak mendaftar, sebelum pekerjaan pertamanya disetujui.`) : t('They apply your code after completing their profile.', 'Teman memasukkan kode Anda setelah melengkapi profil.')}</p></li>
        <li className="rounded-xl border p-3"><p className="font-semibold">3. {t('You both get paid', 'Kalian berdua dibayar')}</p><p className="mt-1 text-xs text-[var(--egvox-text-secondary)]">{t('Only video hours accepted by independent QA count. Each milestone pays once.', 'Hanya jam video yang diterima QA independen yang dihitung. Setiap milestone dibayar satu kali.')}</p></li>
      </ol>
      {program ? <><p className="mt-4 text-sm font-semibold">{t('Milestones', 'Milestone')}</p><MilestoneLadder milestones={program.milestones} currency={program.currency} perspective="referrer" /></>
        : <p className="mt-4 rounded-xl border border-dashed p-4 text-center text-sm text-[var(--egvox-text-muted)]">{t('No referral program is active in your region yet. Your code is ready for when it starts.', 'Belum ada program referral yang aktif di wilayah Anda. Kode Anda sudah siap saat program dimulai.')}</p>}
      {program?.terms_summary && <p className="mt-3 whitespace-pre-line text-xs text-[var(--egvox-text-secondary)]">{program.terms_summary}</p>}
      <p className="mt-3 text-xs text-[var(--egvox-text-secondary)]">{t('By sharing or applying a referral code you agree to the ', 'Dengan membagikan atau menggunakan kode referral, Anda menyetujui ')}
        <a href={localePath('/legal/referral-terms', locale)} target="_blank" rel="noopener noreferrer" className="font-semibold text-[#027F86] underline">{t('Referral Program Terms', 'Syarat Program Referral')}</a>.</p>
    </section>

    {data.referred_by ? <section className={card}><h3 className="font-bold">{t('Your own milestones', 'Milestone Anda sendiri')}</h3>
      <p className="mt-1 text-xs text-[var(--egvox-text-secondary)]">{t(`You joined with ${data.referred_by.referrer_first_name || 'a friend'}'s code. You also earn the friend bonus at each milestone.`, `Anda bergabung dengan kode ${data.referred_by.referrer_first_name || 'teman'}. Anda juga mendapat bonus teman di setiap milestone.`)}</p>
      <Progress approvedMs={data.referred_by.approved_ms} milestones={data.referred_by.milestones} />
      <MilestoneLadder milestones={data.referred_by.milestones} currency={data.referred_by.currency} approvedMs={data.referred_by.approved_ms} perspective="referee" />
    </section> : data.can_apply_code ? <section className={card}><h3 className="font-bold">{t('Joined with a friend\'s code?', 'Bergabung dengan kode teman?')}</h3>
      <p className="mt-1 text-xs text-[var(--egvox-text-secondary)]">{t('Apply it now: it can only be added once and before your first approved work.', 'Masukkan sekarang: kode hanya bisa ditambahkan sekali dan sebelum pekerjaan pertama Anda disetujui.')}</p>
      <div className="mt-2 flex flex-wrap gap-2"><input value={codeInput} onChange={(e) => setCodeInput(e.target.value.toUpperCase().replace(/[^A-Z0-9]/g, '').slice(0, 8))} className={input + ' mt-0 w-40 font-mono tracking-widest'} placeholder="ABCD2345" aria-label={t('Friend\'s referral code', 'Kode referral teman')} />
        <button type="button" disabled={busy || codeInput.length !== 8} className={primaryBtn} onClick={() => void claim()}>{t('Apply code', 'Gunakan kode')}</button></div>
    </section> : null}

    <section className={card}><h3 className="font-bold">{t('Friends you referred', 'Teman yang Anda ajak')}</h3>
      {!data.friends.length && <p className="mt-3 rounded-xl border border-dashed p-5 text-center text-sm text-[var(--egvox-text-muted)]">{t('No friends have joined with your code yet.', 'Belum ada teman yang bergabung dengan kode Anda.')}</p>}
      <div className="mt-2 space-y-2">{data.friends.map((f) => <div key={f.id} className="rounded-xl border border-[var(--egvox-border-default)] p-3">
        <div className="flex flex-wrap items-center justify-between gap-2"><span className="font-semibold">{f.first_name || t('Friend', 'Teman')}</span>
          <span className="flex items-center gap-2 text-xs"><span className="tabular-nums">{t('Your bonus', 'Bonus Anda')}: <b>{formatMinor(f.earned_minor, f.currency, locale)}</b></span>{f.status !== 'active' && <StatusPill value={f.status} />}</span></div>
        <Progress approvedMs={f.approved_ms} milestones={f.milestones} />
      </div>)}</div>
    </section>

    <section className={card}><h3 className="font-bold">{t('Bonus history', 'Riwayat bonus')}</h3>
      {!data.rewards.length && <p className="mt-3 text-sm text-[var(--egvox-text-muted)]">{t('No referral bonus yet.', 'Belum ada bonus referral.')}</p>}
      <div className="mt-2 divide-y">{data.rewards.map((w) => <div key={w.id} className="flex flex-wrap items-center justify-between gap-2 py-2 text-sm">
        <span>{t(`Milestone ${w.milestone_sequence}`, `Milestone ${w.milestone_sequence}`)} · {fmtHours(w.approved_minutes / 60, locale)} {t('h', 'jam')} · {w.role === 'referrer' ? t('friend reached it', 'teman mencapainya') : t('you reached it', 'Anda mencapainya')}<span className="block text-[11px] text-[var(--egvox-text-muted)]">{new Date(w.created_at).toLocaleDateString(locale)}</span></span>
        <span className="flex items-center gap-2"><b className={'tabular-nums ' + (w.status === 'voided' ? 'line-through opacity-60' : '')}>{formatMinor(w.amount_minor, w.currency, locale)}</b>{w.status === 'voided' && <StatusPill value="voided" />}</span></div>)}</div>
    </section>
  </div>;
};

// --------------------------------------------------------------------------------------------- administration
type AdminProgram = { id: string; region: string; currency: string; status: string; attribution_window_days: number; terms_summary: string; activated_at: string | null; retired_at: string | null; milestones: Milestone[]; referrals: number };
type AdminReferral = { id: string; status: string; region: string; currency: string; created_at: string; void_reason: string | null; approved_ms: number;
  referrer: { user_id: string; display_name: string | null }; referee: { user_id: string; display_name: string | null };
  rewards: { id: string; milestone_sequence: number; role: string; amount_minor: number; status: string; created_at: string }[] };
type AdminData = { programs: AdminProgram[]; referrals: AdminReferral[]; totals: { currency: string; earned_minor: number; voided_minor: number; rewards: number }[]; referral_count: number; open_issues: number };
type Row = { hours: string; referrer: string; referee: string };
const REGION_CURRENCY: Record<string, string> = { indonesia: 'IDR', international: 'USD' };

export const ReferralAdminView: React.FC = () => {
  const { t, locale } = useT();
  const [data, setData] = useState<AdminData | null>(null);
  const [error, setError] = useState(''); const [notice, setNotice] = useState(''); const [busy, setBusy] = useState(false);
  const [form, setForm] = useState<{ id: string | null; region: string; window: string; terms: string; rows: Row[] }>({ id: null, region: 'international', window: '30', terms: '', rows: [{ hours: '', referrer: '', referee: '' }] });
  const [reason, setReason] = useState('');
  const load = useCallback(async () => { try { setData(await egvoxApi<AdminData>('/admin/referrals?limit=100')); } catch (e) { setError(errorText(e, t('Unable to load referrals', 'Tidak dapat memuat referral'))); setData(null); } }, [t]);
  useEffect(() => { let active = true; void (async () => { if (active) await load(); })(); return () => { active = false; }; }, [load]);
  const act = async (fn: () => Promise<unknown>, ok: string) => { setBusy(true); setError(''); setNotice(''); try { await fn(); setNotice(ok); await load(); } catch (e) { setError(errorText(e, t('Action failed', 'Aksi gagal'))); } finally { setBusy(false); } };
  const currency = REGION_CURRENCY[form.region];
  const atlasTemplate = () => setForm({ ...form, rows: [1, 20, 50].map((h, i) => ({ hours: String(h), referrer: ['10', '50', '100'][i], referee: ['10', '50', '100'][i] })) });
  const edit = (p: AdminProgram) => setForm({ id: p.id, region: p.region, window: String(p.attribution_window_days), terms: p.terms_summary,
    rows: p.milestones.map((m) => ({ hours: String(m.approved_minutes / 60), referrer: String(m.referrer_reward_minor / 10 ** minorExponent(p.currency)), referee: String(m.referee_reward_minor / 10 ** minorExponent(p.currency)) })) });
  const save = () => {
    const milestones = form.rows.map((r) => ({ approved_minutes: Math.round(Number(r.hours) * 60), referrer_reward_minor: toMinor(r.referrer || '0', currency), referee_reward_minor: toMinor(r.referee || '0', currency) }));
    if (milestones.some((m) => !Number.isFinite(m.approved_minutes) || m.approved_minutes < 1 || m.referrer_reward_minor === null || m.referee_reward_minor === null)) {
      setError(t('Each milestone needs approved hours and valid amounts (IDR: whole rupiah).', 'Setiap milestone perlu jam disetujui dan nominal yang valid (IDR: rupiah penuh).')); return;
    }
    void act(async () => { const r = await post<{ id: string }>('/admin/referral-programs', { id: form.id, region: form.region, attribution_window_days: Number(form.window), terms_summary: form.terms, milestones }); setForm({ ...form, id: r.id }); },
      t('Draft saved. Review it, then activate.', 'Draf disimpan. Tinjau, lalu aktifkan.'));
  };
  if (!data) return <section className={card}><h2 className="font-bold">{t('Referral program', 'Program referral')}</h2><div className="mt-3"><Notice error={error} />{!error && <LoadingBlock />}</div></section>;
  return <div className="space-y-4">
    <section className={card}><h2 className="font-bold">{t('Referral program (Atlas Capture model)', 'Program referral (model Atlas Capture)')}</h2>
      <p className="mt-1 text-xs text-[var(--egvox-text-muted)]">{t('Both the referrer and the referred freelancer earn a fixed bonus each time the referred freelancer\'s QA-approved video hours reach a milestone. Bonuses are posted to the ledger and paid out through the normal payout workflow. Programs are not seeded: configure, review and activate the global USD program. Activation and changes require Super Admin with MFA.', 'Pengajak dan freelancer yang diajak sama-sama mendapat bonus tetap setiap kali jam video yang disetujui QA milik freelancer yang diajak mencapai milestone. Bonus diposting ke ledger dan dibayar lewat alur payout biasa. Program tidak diisi otomatis: atur, tinjau, dan aktifkan program global USD. Aktivasi dan perubahan memerlukan Super Admin dengan MFA.')}</p>
      <Notice error={error} notice={notice} />
      <div className="mt-3 grid gap-3 sm:grid-cols-4">
        <div className="rounded-xl bg-[var(--egvox-bg-subtle)] p-3"><p className="text-[11px] text-[var(--egvox-text-muted)]">{t('Referrals', 'Referral')}</p><p className="text-xl font-bold tabular-nums">{data.referral_count}</p></div>
        {data.totals.map((x) => <div key={x.currency} className="rounded-xl bg-[var(--egvox-bg-subtle)] p-3"><p className="text-[11px] text-[var(--egvox-text-muted)]">{t('Bonuses paid', 'Bonus dibayar')} ({x.currency})</p><p className="text-xl font-bold tabular-nums">{formatMinor(x.earned_minor, x.currency, locale)}</p><p className="text-[11px] text-[var(--egvox-text-muted)]">{t('voided', 'dibatalkan')} {formatMinor(x.voided_minor, x.currency, locale)}</p></div>)}
        <div className="rounded-xl bg-[var(--egvox-bg-subtle)] p-3"><p className="text-[11px] text-[var(--egvox-text-muted)]">{t('Evaluation issues (30 days)', 'Masalah evaluasi (30 hari)')}</p><p className="text-xl font-bold tabular-nums">{data.open_issues}</p></div>
      </div>
    </section>

    <section className={card}><h3 className="font-bold">{form.id ? t('Edit draft program', 'Ubah draf program') : t('New program', 'Program baru')}</h3>
      <div className="mt-2 grid gap-3 sm:grid-cols-3">
        <div className="text-xs font-semibold">{t('Program scope', 'Cakupan program')}<p className="mt-1 rounded-xl border border-[var(--egvox-border-default)] px-3 py-2.5 font-normal">{t('Global · all freelancers · USD', 'Global · semua freelancer · USD')}</p></div>
        <label className="text-xs font-semibold">{t('Days to apply a code after sign-up', 'Batas hari memasukkan kode setelah daftar')}<input value={form.window} onChange={(e) => setForm({ ...form, window: e.target.value.replace(/\D/g, '').slice(0, 3) })} className={input} inputMode="numeric" /></label>
        <div className="flex items-end"><button type="button" className={secondaryBtn} onClick={atlasTemplate}>{t('Fill Atlas Capture template', 'Isi template Atlas Capture')}</button></div>
      </div>
      <p className="mt-2 text-[11px] text-[var(--egvox-text-muted)]">{t('Atlas Capture template: 1 / 20 / 50 approved hours, USD 10 / 50 / 100 to each side. One USD program applies to every freelancer, including Indonesia; bonuses go to the USD earnings balance (Stripe payout).', 'Template Atlas Capture: 1 / 20 / 50 jam disetujui, USD 10 / 50 / 100 untuk masing-masing pihak. Satu program USD berlaku untuk semua freelancer, termasuk Indonesia; bonus masuk ke saldo pendapatan USD (payout Stripe).')}</p>
      <div className="mt-3 space-y-2">{form.rows.map((r, i) => <div key={i} className="grid gap-2 sm:grid-cols-[1fr_1fr_1fr_auto]">
        <label className="text-xs">{t('Approved hours', 'Jam disetujui')}<input value={r.hours} onChange={(e) => setForm({ ...form, rows: form.rows.map((x, j) => j === i ? { ...x, hours: e.target.value } : x) })} className={input} inputMode="decimal" /></label>
        <label className="text-xs">{t('Referrer bonus', 'Bonus pengajak')} ({currency})<input value={r.referrer} onChange={(e) => setForm({ ...form, rows: form.rows.map((x, j) => j === i ? { ...x, referrer: e.target.value } : x) })} className={input} inputMode="decimal" /></label>
        <label className="text-xs">{t('Friend bonus', 'Bonus teman')} ({currency})<input value={r.referee} onChange={(e) => setForm({ ...form, rows: form.rows.map((x, j) => j === i ? { ...x, referee: e.target.value } : x) })} className={input} inputMode="decimal" /></label>
        <button type="button" className="self-end pb-2 text-xs text-[#C43D3D]" onClick={() => setForm({ ...form, rows: form.rows.filter((_, j) => j !== i) })}>{t('Remove', 'Hapus')}</button></div>)}</div>
      <div className="mt-2 flex flex-wrap gap-2"><button type="button" disabled={form.rows.length >= 10} className={secondaryBtn} onClick={() => setForm({ ...form, rows: [...form.rows, { hours: '', referrer: '', referee: '' }] })}>{t('+ Milestone', '+ Milestone')}</button></div>
      <label className="mt-3 block text-xs font-semibold">{t('Program terms summary shown to freelancers (owner-approved text)', 'Ringkasan syarat program untuk freelancer (teks yang disetujui pemilik)')}<textarea value={form.terms} onChange={(e) => setForm({ ...form, terms: e.target.value.slice(0, 2000) })} className={input + ' min-h-20'} /></label>
      <div className="mt-3 flex flex-wrap gap-2"><button type="button" disabled={busy || !form.rows.length || !Number(form.window)} className={primaryBtn} onClick={save}>{t('Save draft', 'Simpan draf')}</button>
        {form.id && <button type="button" className={secondaryBtn} onClick={() => setForm({ id: null, region: 'international', window: '30', terms: '', rows: [{ hours: '', referrer: '', referee: '' }] })}>{t('New program', 'Program baru')}</button>}</div>
    </section>

    <section className={card}><h3 className="font-bold">{t('Programs', 'Program')}</h3>
      {!data.programs.length && <p className="mt-3 rounded-xl border border-dashed p-5 text-center text-sm text-[var(--egvox-text-muted)]">{t('No referral program configured yet.', 'Belum ada program referral yang diatur.')}</p>}
      <div className="mt-2 space-y-3">{data.programs.map((p) => <div key={p.id} className="rounded-xl border border-[var(--egvox-border-default)] p-3">
        <div className="flex flex-wrap items-center justify-between gap-2"><span className="text-sm font-semibold">{p.region === 'indonesia' ? 'Indonesia (IDR)' : 'International (USD)'} · {p.attribution_window_days} {t('days', 'hari')} · {p.referrals} {t('referrals', 'referral')}</span>
          <span className="flex flex-wrap items-center gap-2"><StatusPill value={p.status} />
            {p.status === 'draft' && <><button type="button" className={secondaryBtn} onClick={() => edit(p)}>{t('Edit', 'Ubah')}</button>
              <button type="button" disabled={busy} className={primaryBtn} onClick={() => void act(() => post(`/admin/referral-programs/${p.id}/activate`), t('Program activated. The previous program of this region was retired; existing referrals keep their terms.', 'Program diaktifkan. Program sebelumnya di wilayah ini dihentikan; referral yang ada tetap memakai syaratnya.'))}>{t('Activate', 'Aktifkan')}</button>
              <button type="button" disabled={busy} className={secondaryBtn} onClick={() => void act(() => egvoxApi(`/admin/referral-programs/${p.id}`, { method: 'DELETE' }), t('Draft deleted.', 'Draf dihapus.'))}>{t('Delete', 'Hapus')}</button></>}
            {p.status === 'active' && <button type="button" disabled={busy} className={secondaryBtn} onClick={() => void act(() => post(`/admin/referral-programs/${p.id}/retire`), t('Program retired. No new codes can be applied in this region until another program is activated.', 'Program dihentikan. Kode baru tidak bisa dipakai di wilayah ini sampai program lain diaktifkan.'))}>{t('Retire', 'Hentikan')}</button>}</span></div>
        <MilestoneLadder milestones={p.milestones} currency={p.currency} perspective="both" />
      </div>)}</div>
    </section>

    <section className={card}><h3 className="font-bold">{t('Referrals', 'Referral')}</h3>
      <label className="mt-2 block text-xs font-semibold">{t('Reason for voiding (required, min. 3 characters)', 'Alasan pembatalan (wajib, min. 3 karakter)')}<input value={reason} onChange={(e) => setReason(e.target.value.slice(0, 500))} className={input} /></label>
      {!data.referrals.length && <p className="mt-3 rounded-xl border border-dashed p-5 text-center text-sm text-[var(--egvox-text-muted)]">{t('No referrals yet.', 'Belum ada referral.')}</p>}
      <div className="mt-2 space-y-2">{data.referrals.map((r) => <div key={r.id} className="rounded-xl border border-[var(--egvox-border-default)] p-3 text-xs">
        <div className="flex flex-wrap items-center justify-between gap-2"><span><b>{r.referrer.display_name || '—'}</b> → <b>{r.referee.display_name || '—'}</b> · {r.currency} · {fmtHours(hours(r.approved_ms), locale)} {t('approved h', 'jam disetujui')} · {new Date(r.created_at).toLocaleDateString(locale)}{r.void_reason ? ` · ${r.void_reason}` : ''}</span>
          <span className="flex items-center gap-2"><StatusPill value={r.status} />
            {r.status === 'active' && <><button type="button" disabled={busy} className={secondaryBtn} onClick={() => void act(() => post(`/admin/referrals/${r.id}/reevaluate`), t('Re-evaluated.', 'Dievaluasi ulang.'))}>{t('Re-evaluate', 'Evaluasi ulang')}</button>
              <button type="button" disabled={busy || reason.trim().length < 3} className={secondaryBtn} onClick={() => void act(() => post(`/admin/referrals/${r.id}/void`, { reason }), t('Referral stopped; no further bonuses.', 'Referral dihentikan; tidak ada bonus lanjutan.'))}>{t('Stop referral', 'Hentikan referral')}</button></>}</span></div>
        {r.rewards.length > 0 && <div className="mt-2 flex flex-wrap gap-2">{r.rewards.map((w) => <span key={w.id} className="flex items-center gap-1 rounded-lg border px-2 py-1">
          M{w.milestone_sequence} · {w.role === 'referrer' ? t('referrer', 'pengajak') : t('friend', 'teman')} · <b className={w.status === 'voided' ? 'line-through' : ''}>{formatMinor(w.amount_minor, r.currency, locale)}</b>
          {w.status === 'earned' && <button type="button" disabled={busy || reason.trim().length < 3} className="ml-1 text-[#C43D3D] disabled:opacity-40" onClick={() => void act(() => post(`/admin/referral-rewards/${w.id}/void`, { reason }), t('Bonus voided with a compensating ledger entry.', 'Bonus dibatalkan dengan entri ledger kompensasi.'))}>{t('Void', 'Batalkan')}</button>}</span>)}</div>}
      </div>)}</div>
    </section>
  </div>;
};
