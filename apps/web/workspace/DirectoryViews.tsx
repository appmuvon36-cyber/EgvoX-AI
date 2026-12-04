'use client';
// Super Admin master data: user and organization directory. Data comes from FastAPI (/admin/directory/*); email addresses are
// returned only to Super Admins with a recent MFA session. Reminders are fixed templates sent as system notifications plus a
// best-effort email (no free-form messaging). Accounts are not created or deleted here: users self-register, and removal goes
// through suspension or the privacy erasure workflow.
import React, { useCallback, useEffect, useState } from 'react';
import { egvoxApi } from '@/lib/egvox-api';
import { useAppState } from '@/lib/hooks/useAppState';
import { card, input, LoadingBlock, Notice, primaryBtn, secondaryBtn, StatusPill } from './recruitment-ui';

const errText = (e: unknown) => (e instanceof Error ? e.message : String(e));
const send = <T,>(path: string, method: string, body: unknown) => egvoxApi<T>(path, { method, body: JSON.stringify(body) });
const fmtDate = (v: string | null | undefined, id: boolean) => (v ? new Date(v).toLocaleDateString(id ? 'id-ID' : 'en-GB', { day: 'numeric', month: 'short', year: 'numeric' }) : '—');

const GAPS: Record<string, [string, string]> = {
  complete_onboarding: ['Onboarding incomplete', 'Onboarding belum selesai'],
  complete_freelancer_profile: ['Freelancer profile not approved', 'Profil freelancer belum disetujui'],
  create_service_listing: ['No published catalog listing', 'Belum ada listing katalog'],
  complete_organization_verification: ['Organization not verified', 'Organisasi belum terverifikasi'],
  create_project_listing: ['No project listing', 'Belum ada project'],
  confirm_email: ['Email unconfirmed', 'Email belum dikonfirmasi'],
};
const REMINDABLE = ['complete_onboarding', 'complete_freelancer_profile', 'create_service_listing', 'complete_organization_verification', 'create_project_listing'];
const ROLE: Record<string, [string, string]> = {
  freelancer_contributor: ['Video contributor', 'Kontributor video'], freelancer_annotator: ['Data annotator', 'Data annotator'],
  freelancer_qa_specialist: ['QA specialist', 'QA specialist'], vendor_owner: ['Vendor owner', 'Pemilik vendor'], vendor_admin: ['Vendor admin', 'Admin vendor'],
  vendor_project_manager: ['Vendor PM', 'PM vendor'], enterprise_owner: ['Enterprise owner', 'Pemilik enterprise'], enterprise_member: ['Enterprise member', 'Anggota enterprise'],
};
const label = (map: Record<string, [string, string]>, key: string, id: boolean) => (map[key] ? map[key][id ? 1 : 0] : key.replace(/_/g, ' '));

type Org = { organization_id: string; name: string; kind: string; role_id: string; verification_status: string };
type UserRow = { id: string; display_name: string | null; email: string; email_confirmed: boolean; status: string; created_at: string; last_sign_in_at: string | null;
  persona_roles: string[]; platform_roles: string[]; organizations: Org[]; missing: string[]; service_listings_published: number; last_reminder_at: string | null };
type UserDetail = UserRow & { phone: string | null; country_code: string | null; city: string | null; locale: string | null; mfa_factors: number;
  freelancer_profile_status: string | null; public_handle: string | null; onboarding_completed: boolean;
  service_listings: { id: string; title: string; role_id: string; status: string }[];
  reminders: { id: string; kind: string; email_status: string; created_at: string }[]; recent_changes: { action: string; created_at: string }[] };
type Page<T> = { total: number; limit: number; offset: number; items: T[] };
type ReminderResult = { items?: { notification: string; email?: string; error?: string }[]; sent?: number; email?: string; notification?: string };

const reminderNotice = (r: ReminderResult, id: boolean) => {
  if (r.items) {
    const failed = r.items.filter((i) => i.notification !== 'sent');
    const emailed = r.items.filter((i) => i.email === 'sent').length;
    return id ? `Notifikasi terkirim ke ${r.sent ?? 0} pengguna (${emailed} email terkirim)${failed.length ? `; ${failed.length} dilewati: ${failed[0].error}` : ''}.`
      : `Notification sent to ${r.sent ?? 0} user(s) (${emailed} email(s) delivered)${failed.length ? `; ${failed.length} skipped: ${failed[0].error}` : ''}.`;
  }
  const email = r.email === 'sent' ? (id ? 'email terkirim' : 'email delivered') : (id ? 'email tidak terkirim (layanan email belum tersedia atau gagal)' : 'email not delivered (email service unavailable or failed)');
  return id ? `Notifikasi pengingat terkirim; ${email}.` : `Reminder notification sent; ${email}.`;
};

const Chip: React.FC<{ children: React.ReactNode; tone?: 'warn' | 'muted' }> = ({ children, tone = 'muted' }) =>
  <span className={`inline-flex rounded-full px-2 py-0.5 text-[11px] font-medium ${tone === 'warn' ? 'bg-amber-100 text-amber-900 dark:bg-amber-900/30 dark:text-amber-200' : 'bg-[var(--egvox-bg-subtle)] text-[var(--egvox-text-secondary)]'}`}>{children}</span>;

function Pager({ page, onOffset, id }: { page: Page<unknown>; onOffset: (o: number) => void; id: boolean }) {
  const from = page.total ? page.offset + 1 : 0; const to = Math.min(page.offset + page.limit, page.total);
  return <div className="mt-3 flex items-center justify-between text-xs text-[var(--egvox-text-secondary)]">
    <span>{id ? `${from}–${to} dari ${page.total}` : `${from}–${to} of ${page.total}`}</span>
    <span className="flex gap-2"><button type="button" className={secondaryBtn} disabled={page.offset === 0} onClick={() => onOffset(Math.max(0, page.offset - page.limit))}>{id ? 'Sebelumnya' : 'Previous'}</button>
      <button type="button" className={secondaryBtn} disabled={to >= page.total} onClick={() => onOffset(page.offset + page.limit)}>{id ? 'Berikutnya' : 'Next'}</button></span></div>;
}

// ------------------------------------------------------------------------------------------------------------------ users
export function UserDirectory() {
  const { locale } = useAppState(); const id = locale === 'id';
  const [q, setQ] = useState(''); const [filters, setFilters] = useState({ q: '', persona: '', missing: '', status: '', offset: 0 });
  const [page, setPage] = useState<Page<UserRow> | null>(null); const [error, setError] = useState(''); const [notice, setNotice] = useState('');
  const [selected, setSelected] = useState<string[]>([]); const [bulkKind, setBulkKind] = useState('create_service_listing'); const [busy, setBusy] = useState(false);
  const [openId, setOpenId] = useState<string | null>(null);
  const load = useCallback(async () => {
    const p = new URLSearchParams({ limit: '25', offset: String(filters.offset) });
    if (filters.q) p.set('q', filters.q); if (filters.persona) p.set('persona', filters.persona); if (filters.missing) p.set('missing', filters.missing); if (filters.status) p.set('status', filters.status);
    try { setPage(await egvoxApi<Page<UserRow>>('/admin/directory/users?' + p.toString())); setError(''); } catch (e) { setError(errText(e)); setPage({ total: 0, limit: 25, offset: 0, items: [] }); }
  }, [filters]);
  useEffect(() => { void Promise.resolve().then(load); }, [load]);
  const set = (patch: Partial<typeof filters>) => { setSelected([]); setFilters((f) => ({ ...f, offset: 0, ...patch })); };
  const bulk = async () => {
    setBusy(true); setError(''); setNotice('');
    try { setNotice(reminderNotice(await send<ReminderResult>('/admin/directory/reminders/bulk', 'POST', { kind: bulkKind, user_ids: selected }), id)); setSelected([]); await load(); }
    catch (e) { setError(errText(e)); } finally { setBusy(false); }
  };
  if (openId) return <UserDetailView userId={openId} onBack={() => { setOpenId(null); void load(); }} />;
  return <section className={card}>
    <h3 className="font-semibold">{id ? 'Direktori pengguna' : 'User directory'}</h3>
    <p className="mt-1 text-xs text-[var(--egvox-text-secondary)]">{id ? 'Semua akun terdaftar beserta email dan kelengkapan profil. Pilih pengguna untuk mengirim pengingat melengkapi profil atau membuat listing katalog rekrutmen. Akun dibuat lewat pendaftaran mandiri; penghapusan melalui penangguhan atau permintaan privasi.' : 'All registered accounts with email and profile completeness. Select users to remind them to complete their profile or create a recruitment catalog listing. Accounts are created through self-registration; removal goes through suspension or a privacy request.'}</p>
    <form className="mt-3 grid gap-2 md:grid-cols-5" onSubmit={(e) => { e.preventDefault(); set({ q: q.trim() }); }}>
      <label className="text-xs font-semibold md:col-span-2">{id ? 'Cari nama atau email' : 'Search name or email'}<input className={input} value={q} onChange={(e) => setQ(e.target.value)} maxLength={120} /></label>
      <label className="text-xs font-semibold">{id ? 'Persona' : 'Persona'}<select className={input} value={filters.persona} onChange={(e) => set({ persona: e.target.value })}>
        <option value="">{id ? 'Semua' : 'All'}</option><option value="freelancer">Freelancer</option><option value="vendor">Vendor</option><option value="enterprise">Enterprise</option>
        <option value="platform">{id ? 'Staf platform' : 'Platform staff'}</option><option value="none">{id ? 'Belum memilih persona' : 'No persona yet'}</option></select></label>
      <label className="text-xs font-semibold">{id ? 'Kekurangan' : 'Missing'}<select className={input} value={filters.missing} onChange={(e) => set({ missing: e.target.value })}>
        <option value="">{id ? 'Semua' : 'All'}</option>{Object.keys(GAPS).map((k) => <option key={k} value={k}>{label(GAPS, k, id)}</option>)}</select></label>
      <label className="text-xs font-semibold">{id ? 'Status akun' : 'Account status'}<select className={input} value={filters.status} onChange={(e) => set({ status: e.target.value })}>
        <option value="">{id ? 'Semua' : 'All'}</option><option value="active">{id ? 'Aktif' : 'Active'}</option><option value="suspended">{id ? 'Ditangguhkan' : 'Suspended'}</option><option value="deleted">{id ? 'Dihapus' : 'Erased'}</option></select></label>
      <button type="submit" className={`${primaryBtn} md:col-span-5 md:justify-self-start`}>{id ? 'Cari' : 'Search'}</button>
    </form>
    <Notice error={error} notice={notice} />
    {selected.length > 0 && <div className="mt-3 flex flex-wrap items-end gap-2 rounded-xl border border-[#027F86]/40 p-3">
      <span className="text-sm font-semibold">{id ? `${selected.length} dipilih` : `${selected.length} selected`}</span>
      <label className="text-xs font-semibold">{id ? 'Jenis pengingat' : 'Reminder'}<select className={input} value={bulkKind} onChange={(e) => setBulkKind(e.target.value)}>
        {REMINDABLE.map((k) => <option key={k} value={k}>{label(GAPS, k, id)}</option>)}</select></label>
      <button type="button" className={primaryBtn} disabled={busy} onClick={() => void bulk()}>{id ? 'Kirim pengingat' : 'Send reminder'}</button>
      <button type="button" className={secondaryBtn} onClick={() => setSelected([])}>{id ? 'Batal' : 'Clear'}</button></div>}
    {!page ? <LoadingBlock /> : !page.items.length ? <p className="mt-4 rounded-xl border border-dashed p-5 text-center text-sm text-[var(--egvox-text-muted)]">{id ? 'Tidak ada pengguna yang cocok.' : 'No matching users.'}</p> : <>
      <div className="mt-3 overflow-x-auto"><table className="w-full min-w-[760px] text-left text-sm">
        <thead className="text-xs text-[var(--egvox-text-secondary)]"><tr>
          <th className="w-8 py-2"><input type="checkbox" aria-label={id ? 'Pilih semua di halaman ini' : 'Select all on this page'}
            checked={page.items.length > 0 && page.items.every((u) => selected.includes(u.id))}
            onChange={(e) => setSelected(e.target.checked ? Array.from(new Set([...selected, ...page.items.filter((u) => u.status === 'active').map((u) => u.id)])).slice(0, 50) : selected.filter((s) => !page.items.some((u) => u.id === s)))} /></th>
          <th className="py-2">{id ? 'Pengguna' : 'User'}</th><th>{id ? 'Persona' : 'Persona'}</th><th>{id ? 'Kekurangan' : 'Missing'}</th><th>{id ? 'Status' : 'Status'}</th><th>{id ? 'Terdaftar' : 'Joined'}</th><th /></tr></thead>
        <tbody className="divide-y">{page.items.map((u) => <tr key={u.id} className="align-top">
          <td className="py-2.5"><input type="checkbox" aria-label={u.email} disabled={u.status !== 'active'} checked={selected.includes(u.id)}
            onChange={(e) => setSelected(e.target.checked ? [...selected, u.id].slice(0, 50) : selected.filter((s) => s !== u.id))} /></td>
          <td className="py-2.5"><span className="block font-medium">{u.display_name || '—'}</span><span className="block break-all text-xs text-[var(--egvox-text-secondary)]">{u.email}</span>
            {!u.email_confirmed && <Chip tone="warn">{label(GAPS, 'confirm_email', id)}</Chip>}</td>
          <td className="py-2.5"><span className="flex flex-wrap gap-1">{[...u.persona_roles, ...u.organizations.map((o) => o.role_id), ...u.platform_roles].map((r, i) => <Chip key={r + i}>{label(ROLE, r, id)}</Chip>)}
            {!u.persona_roles.length && !u.organizations.length && !u.platform_roles.length && <span className="text-xs text-[var(--egvox-text-muted)]">—</span>}</span></td>
          <td className="py-2.5"><span className="flex flex-wrap gap-1">{u.missing.length ? u.missing.map((m) => <Chip key={m} tone="warn">{label(GAPS, m, id)}</Chip>) : <span className="text-xs text-[var(--egvox-text-muted)]">{id ? 'Lengkap' : 'Complete'}</span>}</span>
            {u.last_reminder_at && <span className="mt-1 block text-[11px] text-[var(--egvox-text-muted)]">{id ? 'Pengingat terakhir' : 'Last reminder'} {fmtDate(u.last_reminder_at, id)}</span>}</td>
          <td className="py-2.5"><StatusPill value={u.status} /></td>
          <td className="py-2.5 text-xs">{fmtDate(u.created_at, id)}</td>
          <td className="py-2.5 text-right"><button type="button" className={secondaryBtn} onClick={() => setOpenId(u.id)}>{id ? 'Detail' : 'Details'}</button></td>
        </tr>)}</tbody></table></div>
      <Pager page={page} id={id} onOffset={(offset) => { setSelected([]); setFilters((f) => ({ ...f, offset })); }} /></>}
  </section>;
}

function UserDetailView({ userId, onBack }: { userId: string; onBack: () => void }) {
  const { locale } = useAppState(); const id = locale === 'id';
  const [d, setD] = useState<UserDetail | null>(null); const [error, setError] = useState(''); const [notice, setNotice] = useState(''); const [busy, setBusy] = useState(false);
  const [form, setForm] = useState({ display_name: '', phone: '', country_code: '', city: '', reason: '' }); const [statusReason, setStatusReason] = useState('');
  const load = useCallback(async () => {
    try { const r = await egvoxApi<UserDetail>('/admin/directory/users/' + userId); setD(r); setForm((f) => ({ ...f, display_name: r.display_name || '', phone: r.phone || '', country_code: r.country_code || '', city: r.city || '' })); setError(''); }
    catch (e) { setError(errText(e)); }
  }, [userId]);
  useEffect(() => { void Promise.resolve().then(load); }, [load]);
  const run = async (fn: () => Promise<string>) => { setBusy(true); setError(''); setNotice(''); try { setNotice(await fn()); await load(); } catch (e) { setError(errText(e)); } finally { setBusy(false); } };
  const back = <button type="button" className={secondaryBtn} onClick={onBack}>{id ? '← Kembali ke direktori' : '← Back to directory'}</button>;
  if (!d) return <section className={card}>{back}<Notice error={error} />{!error && <LoadingBlock />}</section>;
  const remindable = d.missing.filter((m) => REMINDABLE.includes(m));
  return <div className="space-y-4">
    <section className={card}>{back}
      <div className="mt-3 flex flex-wrap items-start justify-between gap-3"><div><h3 className="text-lg font-bold">{d.display_name || '—'}</h3>
        <p className="break-all text-sm text-[var(--egvox-text-secondary)]">{d.email} · {d.email_confirmed ? (id ? 'email terkonfirmasi' : 'email confirmed') : label(GAPS, 'confirm_email', id)}</p></div><StatusPill value={d.status} /></div>
      <Notice error={error} notice={notice} />
      <dl className="mt-3 grid gap-2 text-sm sm:grid-cols-2 lg:grid-cols-4">
        {([[id ? 'Telepon' : 'Phone', d.phone || '—'], [id ? 'Negara / kota' : 'Country / city', [d.country_code, d.city].filter(Boolean).join(' · ') || '—'],
          [id ? 'Bahasa' : 'Language', d.locale || '—'], ['MFA', d.mfa_factors ? (id ? 'aktif' : 'enabled') : (id ? 'belum' : 'not enrolled')],
          [id ? 'Terdaftar' : 'Joined', fmtDate(d.created_at, id)], [id ? 'Login terakhir' : 'Last sign-in', fmtDate(d.last_sign_in_at, id)],
          [id ? 'Profil freelancer' : 'Freelancer profile', d.freelancer_profile_status || '—'], [id ? 'Listing terbit' : 'Published listings', String(d.service_listings_published)]] as [string, string][])
          .map(([k, v]) => <div key={k} className="rounded-lg border border-[var(--egvox-border-default)] p-2.5"><dt className="text-xs text-[var(--egvox-text-secondary)]">{k}</dt><dd className="font-medium">{v}</dd></div>)}</dl>
      <div className="mt-3 flex flex-wrap gap-1">{[...d.persona_roles, ...d.platform_roles].map((r) => <Chip key={r}>{label(ROLE, r, id)}</Chip>)}
        {d.organizations.map((o) => <Chip key={o.organization_id}>{o.name} · {label(ROLE, o.role_id, id)} · {o.verification_status}</Chip>)}</div>
    </section>
    <section className={card}><h4 className="font-semibold">{id ? 'Kelengkapan & pengingat' : 'Completeness & reminders'}</h4>
      {d.missing.length ? <div className="mt-2 flex flex-wrap gap-1">{d.missing.map((m) => <Chip key={m} tone="warn">{label(GAPS, m, id)}</Chip>)}</div>
        : <p className="mt-2 text-sm text-[var(--egvox-text-secondary)]">{id ? 'Profil dan katalog sudah lengkap.' : 'Profile and catalog are complete.'}</p>}
      {d.status === 'active' && remindable.length > 0 && <div className="mt-3 flex flex-wrap gap-2">{remindable.map((k) => <button key={k} type="button" className={secondaryBtn} disabled={busy}
        onClick={() => void run(async () => reminderNotice(await send<ReminderResult>(`/admin/directory/users/${d.id}/reminders`, 'POST', { kind: k }), id))}>{id ? 'Ingatkan: ' : 'Remind: '}{label(GAPS, k, id)}</button>)}</div>}
      <p className="mt-2 text-[11px] text-[var(--egvox-text-muted)]">{id ? 'Pengingat berupa notifikasi sistem dengan teks baku (maksimal sekali per jenis per 24 jam) dan email jika layanan email tersedia.' : 'Reminders are system notifications with fixed wording (at most once per kind per 24 hours) plus email when the email service is available.'}</p>
      {d.reminders.length > 0 && <ul className="mt-3 divide-y text-xs">{d.reminders.map((r) => <li key={r.id} className="flex justify-between py-1.5"><span>{label(GAPS, r.kind, id)}</span>
        <span className="text-[var(--egvox-text-muted)]">{fmtDate(r.created_at, id)} · email: {r.email_status}</span></li>)}</ul>}
    </section>
    {d.service_listings.length > 0 && <section className={card}><h4 className="font-semibold">{id ? 'Listing katalog' : 'Catalog listings'}</h4>
      <ul className="mt-2 divide-y text-sm">{d.service_listings.map((s) => <li key={s.id} className="flex justify-between py-2"><span>{s.title} <span className="text-xs text-[var(--egvox-text-muted)]">· {label(ROLE, s.role_id, id)}</span></span><StatusPill value={s.status} /></li>)}</ul></section>}
    {d.status !== 'deleted' && <section className={card}><h4 className="font-semibold">{id ? 'Ubah data kontak' : 'Edit contact details'}</h4>
      <p className="mt-1 text-xs text-[var(--egvox-text-secondary)]">{id ? 'Email dan kata sandi dikelola pengguna sendiri lewat autentikasi. Setiap perubahan wajib alasan dan tercatat di audit log.' : 'Email and password are managed by the user through authentication. Every change needs a reason and is audited.'}</p>
      <form className="mt-3 grid gap-2 md:grid-cols-4" onSubmit={(e) => { e.preventDefault(); const { reason, ...rest } = form;
        const patch = Object.fromEntries(Object.entries(rest).filter(([k, v]) => v !== ((d as unknown as Record<string, string | null>)[k] || '')));
        void run(async () => { await send(`/admin/directory/users/${d.id}`, 'PATCH', { patch, reason }); setForm((f) => ({ ...f, reason: '' })); return id ? 'Data pengguna diperbarui.' : 'User details updated.'; }); }}>
        <label className="text-xs font-semibold">{id ? 'Nama tampilan' : 'Display name'}<input className={input} value={form.display_name} maxLength={120} onChange={(e) => setForm({ ...form, display_name: e.target.value })} /></label>
        <label className="text-xs font-semibold">{id ? 'Telepon' : 'Phone'}<input className={input} value={form.phone} maxLength={40} onChange={(e) => setForm({ ...form, phone: e.target.value })} /></label>
        <label className="text-xs font-semibold">{id ? 'Kode negara (ISO-2)' : 'Country code (ISO-2)'}<input className={input} value={form.country_code} maxLength={2} onChange={(e) => setForm({ ...form, country_code: e.target.value.toUpperCase() })} /></label>
        <label className="text-xs font-semibold">{id ? 'Kota' : 'City'}<input className={input} value={form.city} maxLength={120} onChange={(e) => setForm({ ...form, city: e.target.value })} /></label>
        <label className="text-xs font-semibold md:col-span-3">{id ? 'Alasan perubahan (min. 10 karakter)' : 'Reason for the change (min. 10 characters)'}<input className={input} required minLength={10} maxLength={500} value={form.reason} onChange={(e) => setForm({ ...form, reason: e.target.value })} /></label>
        <button type="submit" className={`${primaryBtn} self-end`} disabled={busy}>{id ? 'Simpan' : 'Save'}</button></form></section>}
    {d.status !== 'deleted' && <section className={card}><h4 className="font-semibold">{id ? 'Status akun' : 'Account status'}</h4>
      <form className="mt-2 flex flex-wrap items-end gap-2" onSubmit={(e) => { e.preventDefault(); const next = d.status === 'active' ? 'suspended' : 'active';
        void run(async () => { await send(`/admin/access/users/${d.id}/status`, 'POST', { status: next, reason: statusReason }); setStatusReason('');
          return next === 'suspended' ? (id ? 'Akun ditangguhkan.' : 'Account suspended.') : (id ? 'Akun diaktifkan kembali.' : 'Account reactivated.'); }); }}>
        <label className="min-w-[240px] flex-1 text-xs font-semibold">{id ? 'Alasan (min. 10 karakter)' : 'Reason (min. 10 characters)'}<input className={input} required minLength={10} maxLength={500} value={statusReason} onChange={(e) => setStatusReason(e.target.value)} /></label>
        <button type="submit" className={d.status === 'active' ? 'rounded-xl border border-red-400 px-4 py-2 text-sm font-semibold text-red-700 disabled:opacity-50' : primaryBtn} disabled={busy}>
          {d.status === 'active' ? (id ? 'Tangguhkan akun' : 'Suspend account') : (id ? 'Aktifkan kembali' : 'Reactivate')}</button></form>
      <p className="mt-2 text-[11px] text-[var(--egvox-text-muted)]">{id ? 'Penghapusan permanen data pribadi dilakukan lewat permintaan privasi (DSR) di modul Kepatuhan.' : 'Permanent erasure of personal data goes through a privacy request (DSR) in the Compliance module.'}</p></section>}
    {d.recent_changes.length > 0 && <section className={card}><h4 className="font-semibold">{id ? 'Riwayat perubahan' : 'Change history'}</h4>
      <ul className="mt-2 divide-y text-xs">{d.recent_changes.map((c, i) => <li key={i} className="flex justify-between py-1.5"><span>{c.action}</span><span className="text-[var(--egvox-text-muted)]">{fmtDate(c.created_at, id)}</span></li>)}</ul></section>}
  </div>;
}

// ----------------------------------------------------------------------------------------------------------- organizations
type OrgRow = { id: string; kind: string; legal_name: string; trading_name: string | null; country_code: string; business_email: string; contact_person: string;
  verification_status: string; catalog_publishing_enabled: boolean; created_at: string; members: number; project_listings: number; published_projects: number; last_reminder_at: string | null };
type OrgDetail = Omit<OrgRow, 'members' | 'project_listings' | 'published_projects' | 'last_reminder_at'> & { registration_identifier: string; website: string | null; industry: string; authorized_representative: string; business_purpose: string;
  verified_at: string | null; verification_expires_at: string | null;
  members: { user_id: string; display_name: string | null; email: string; role_id: string; status: string; account_status: string }[];
  projects: Record<string, number>; verification_cases: { id: string; case_type: string; status: string; submitted_at: string | null; review_reason: string | null }[];
  reminders: { id: string; kind: string; email_status: string; created_at: string }[]; recent_changes: { action: string; created_at: string }[] };

export function OrganizationDirectory({ onOpenModule }: { onOpenModule?: (module: string) => void }) {
  const { locale } = useAppState(); const id = locale === 'id';
  const [q, setQ] = useState(''); const [filters, setFilters] = useState({ q: '', kind: '', verification: '', offset: 0 });
  const [page, setPage] = useState<Page<OrgRow> | null>(null); const [error, setError] = useState(''); const [openId, setOpenId] = useState<string | null>(null);
  const load = useCallback(async () => {
    const p = new URLSearchParams({ limit: '25', offset: String(filters.offset) });
    if (filters.q) p.set('q', filters.q); if (filters.kind) p.set('kind', filters.kind); if (filters.verification) p.set('verification', filters.verification);
    try { setPage(await egvoxApi<Page<OrgRow>>('/admin/directory/organizations?' + p.toString())); setError(''); } catch (e) { setError(errText(e)); setPage({ total: 0, limit: 25, offset: 0, items: [] }); }
  }, [filters]);
  useEffect(() => { void Promise.resolve().then(load); }, [load]);
  if (openId) return <OrgDetailView orgId={openId} onOpenModule={onOpenModule} onBack={() => { setOpenId(null); void load(); }} />;
  return <section className={card}>
    <h3 className="font-semibold">{id ? 'Direktori organisasi (vendor & enterprise)' : 'Organization directory (vendors & enterprises)'}</h3>
    <p className="mt-1 text-xs text-[var(--egvox-text-secondary)]">{id ? 'Data perusahaan, anggota, status verifikasi KYB, dan project. Identitas legal (nama legal, nomor registrasi, negara) dikelola lewat verifikasi KYB.' : 'Company data, members, KYB verification status and projects. Legal identity (legal name, registration number, country) is managed through KYB verification.'}</p>
    <form className="mt-3 grid gap-2 md:grid-cols-4" onSubmit={(e) => { e.preventDefault(); setFilters((f) => ({ ...f, q: q.trim(), offset: 0 })); }}>
      <label className="text-xs font-semibold md:col-span-2">{id ? 'Cari nama, email, atau nomor registrasi' : 'Search name, email or registration number'}<input className={input} value={q} maxLength={120} onChange={(e) => setQ(e.target.value)} /></label>
      <label className="text-xs font-semibold">{id ? 'Jenis' : 'Kind'}<select className={input} value={filters.kind} onChange={(e) => setFilters((f) => ({ ...f, kind: e.target.value, offset: 0 }))}>
        <option value="">{id ? 'Semua' : 'All'}</option><option value="vendor">Vendor</option><option value="enterprise">Enterprise</option></select></label>
      <label className="text-xs font-semibold">{id ? 'Verifikasi' : 'Verification'}<select className={input} value={filters.verification} onChange={(e) => setFilters((f) => ({ ...f, verification: e.target.value, offset: 0 }))}>
        <option value="">{id ? 'Semua' : 'All'}</option>{['draft', 'submitted', 'under_review', 'changes_requested', 'approved', 'rejected', 'suspended', 'expired'].map((s) => <option key={s} value={s}>{s.replace(/_/g, ' ')}</option>)}</select></label>
      <button type="submit" className={`${primaryBtn} md:col-span-4 md:justify-self-start`}>{id ? 'Cari' : 'Search'}</button></form>
    <Notice error={error} />
    {!page ? <LoadingBlock /> : !page.items.length ? <p className="mt-4 rounded-xl border border-dashed p-5 text-center text-sm text-[var(--egvox-text-muted)]">{id ? 'Belum ada organisasi yang cocok.' : 'No matching organizations.'}</p> : <>
      <div className="mt-3 overflow-x-auto"><table className="w-full min-w-[720px] text-left text-sm">
        <thead className="text-xs text-[var(--egvox-text-secondary)]"><tr><th className="py-2">{id ? 'Organisasi' : 'Organization'}</th><th>{id ? 'Jenis' : 'Kind'}</th><th>{id ? 'Verifikasi' : 'Verification'}</th>
          <th>{id ? 'Anggota' : 'Members'}</th><th>{id ? 'Project (terbit)' : 'Projects (published)'}</th><th>{id ? 'Terdaftar' : 'Joined'}</th><th /></tr></thead>
        <tbody className="divide-y">{page.items.map((o) => <tr key={o.id} className="align-top">
          <td className="py-2.5"><span className="block font-medium">{o.legal_name}</span><span className="block break-all text-xs text-[var(--egvox-text-secondary)]">{o.business_email} · {o.country_code}</span></td>
          <td className="py-2.5 capitalize">{o.kind}</td><td className="py-2.5"><StatusPill value={o.verification_status} /></td>
          <td className="py-2.5 tabular-nums">{o.members}</td><td className="py-2.5 tabular-nums">{o.project_listings} ({o.published_projects})</td>
          <td className="py-2.5 text-xs">{fmtDate(o.created_at, id)}</td>
          <td className="py-2.5 text-right"><button type="button" className={secondaryBtn} onClick={() => setOpenId(o.id)}>{id ? 'Detail' : 'Details'}</button></td></tr>)}</tbody></table></div>
      <Pager page={page} id={id} onOffset={(offset) => setFilters((f) => ({ ...f, offset }))} /></>}
  </section>;
}

function OrgDetailView({ orgId, onBack, onOpenModule }: { orgId: string; onBack: () => void; onOpenModule?: (module: string) => void }) {
  const { locale } = useAppState(); const id = locale === 'id';
  const [d, setD] = useState<OrgDetail | null>(null); const [error, setError] = useState(''); const [notice, setNotice] = useState(''); const [busy, setBusy] = useState(false);
  const empty = { trading_name: '', website: '', business_email: '', industry: '', contact_person: '', authorized_representative: '', reason: '' };
  const [form, setForm] = useState(empty);
  const load = useCallback(async () => {
    try { const r = await egvoxApi<OrgDetail>('/admin/directory/organizations/' + orgId); setD(r);
      setForm({ trading_name: r.trading_name || '', website: r.website || '', business_email: r.business_email || '', industry: r.industry || '', contact_person: r.contact_person || '', authorized_representative: r.authorized_representative || '', reason: '' }); setError(''); }
    catch (e) { setError(errText(e)); }
  }, [orgId]);
  useEffect(() => { void Promise.resolve().then(load); }, [load]);
  const run = async (fn: () => Promise<string>) => { setBusy(true); setError(''); setNotice(''); try { setNotice(await fn()); await load(); } catch (e) { setError(errText(e)); } finally { setBusy(false); } };
  const back = <button type="button" className={secondaryBtn} onClick={onBack}>{id ? '← Kembali ke direktori' : '← Back to directory'}</button>;
  if (!d) return <section className={card}>{back}<Notice error={error} />{!error && <LoadingBlock />}</section>;
  const fields: [keyof typeof empty, string, string][] = [['trading_name', 'Nama dagang', 'Trading name'], ['website', 'Website', 'Website'], ['business_email', 'Email bisnis', 'Business email'],
    ['industry', 'Industri', 'Industry'], ['contact_person', 'Narahubung', 'Contact person'], ['authorized_representative', 'Perwakilan resmi', 'Authorized representative']];
  return <div className="space-y-4">
    <section className={card}>{back}
      <div className="mt-3 flex flex-wrap items-start justify-between gap-3"><div><h3 className="text-lg font-bold">{d.legal_name}</h3>
        <p className="text-sm text-[var(--egvox-text-secondary)]"><span className="capitalize">{d.kind}</span> · {d.country_code} · {id ? 'No. registrasi' : 'Reg. no.'} {d.registration_identifier}</p></div>
        <StatusPill value={d.verification_status} /></div>
      <Notice error={error} notice={notice} />
      <dl className="mt-3 grid gap-2 text-sm sm:grid-cols-2 lg:grid-cols-3">
        {([[id ? 'Email bisnis' : 'Business email', d.business_email], ['Website', d.website || '—'], [id ? 'Industri' : 'Industry', d.industry],
          [id ? 'Narahubung' : 'Contact person', d.contact_person], [id ? 'Terverifikasi' : 'Verified', fmtDate(d.verified_at, id)],
          [id ? 'Publikasi katalog' : 'Catalog publishing', d.catalog_publishing_enabled ? (id ? 'diizinkan' : 'enabled') : (id ? 'belum diizinkan' : 'not enabled')]] as [string, string][])
          .map(([k, v]) => <div key={k} className="rounded-lg border border-[var(--egvox-border-default)] p-2.5"><dt className="text-xs text-[var(--egvox-text-secondary)]">{k}</dt><dd className="break-all font-medium">{v}</dd></div>)}</dl>
      <div className="mt-3 flex flex-wrap gap-2">
        {d.verification_status !== 'approved' && <button type="button" className={secondaryBtn} disabled={busy} onClick={() => void run(async () => reminderNotice(await send<ReminderResult>(`/admin/directory/organizations/${d.id}/reminders`, 'POST', { kind: 'complete_organization_verification' }), id))}>{id ? 'Ingatkan: lengkapi verifikasi' : 'Remind: complete verification'}</button>}
        {d.kind === 'vendor' && Object.keys(d.projects).length === 0 && <button type="button" className={secondaryBtn} disabled={busy} onClick={() => void run(async () => reminderNotice(await send<ReminderResult>(`/admin/directory/organizations/${d.id}/reminders`, 'POST', { kind: 'create_project_listing' }), id))}>{id ? 'Ingatkan: buat project' : 'Remind: create a project'}</button>}
        {onOpenModule && <button type="button" className={secondaryBtn} onClick={() => onOpenModule('vendor_projects')}>{id ? 'Buka verifikasi & moderasi vendor' : 'Open vendor verification & moderation'}</button>}</div>
    </section>
    <section className={card}><h4 className="font-semibold">{id ? 'Anggota' : 'Members'}</h4>
      {!d.members.length ? <p className="mt-2 text-sm text-[var(--egvox-text-muted)]">{id ? 'Belum ada anggota.' : 'No members.'}</p>
        : <ul className="mt-2 divide-y text-sm">{d.members.map((m) => <li key={m.user_id + m.role_id} className="flex flex-wrap items-center justify-between gap-2 py-2">
          <span><span className="block font-medium">{m.display_name || '—'}</span><span className="block break-all text-xs text-[var(--egvox-text-secondary)]">{m.email}</span></span>
          <span className="flex items-center gap-2"><Chip>{label(ROLE, m.role_id, id)}</Chip><StatusPill value={m.status} /></span></li>)}</ul>}</section>
    <section className={card}><h4 className="font-semibold">{id ? 'Project & verifikasi' : 'Projects & verification'}</h4>
      <div className="mt-2 flex flex-wrap gap-1">{Object.keys(d.projects).length ? Object.entries(d.projects).map(([s, n]) => <Chip key={s}>{s.replace(/_/g, ' ')}: {n}</Chip>) : <span className="text-sm text-[var(--egvox-text-muted)]">{id ? 'Belum ada project.' : 'No projects yet.'}</span>}</div>
      {d.verification_cases.length > 0 && <ul className="mt-3 divide-y text-xs">{d.verification_cases.map((v) => <li key={v.id} className="flex justify-between gap-2 py-1.5"><span>{v.case_type.replace(/_/g, ' ')}{v.review_reason ? ` — ${v.review_reason}` : ''}</span>
        <span className="flex items-center gap-2"><span className="text-[var(--egvox-text-muted)]">{fmtDate(v.submitted_at, id)}</span><StatusPill value={v.status} /></span></li>)}</ul>}
      {d.reminders.length > 0 && <><h5 className="mt-3 text-xs font-semibold">{id ? 'Pengingat terkirim' : 'Reminders sent'}</h5><ul className="mt-1 divide-y text-xs">{d.reminders.map((r) => <li key={r.id} className="flex justify-between py-1.5"><span>{label(GAPS, r.kind, id)}</span><span className="text-[var(--egvox-text-muted)]">{fmtDate(r.created_at, id)} · email: {r.email_status}</span></li>)}</ul></>}</section>
    <section className={card}><h4 className="font-semibold">{id ? 'Ubah data kontak organisasi' : 'Edit organization contact details'}</h4>
      <form className="mt-3 grid gap-2 md:grid-cols-3" onSubmit={(e) => { e.preventDefault(); const { reason, ...rest } = form;
        const current = d as unknown as Record<string, string | null>;
        const patch = Object.fromEntries(Object.entries(rest).filter(([k, v]) => v !== (current[k] || '')));
        void run(async () => { await send(`/admin/directory/organizations/${d.id}`, 'PATCH', { patch, reason }); return id ? 'Data organisasi diperbarui.' : 'Organization details updated.'; }); }}>
        {fields.map(([k, i, e]) => <label key={k} className="text-xs font-semibold">{id ? i : e}<input className={input} type={k === 'business_email' ? 'email' : k === 'website' ? 'url' : 'text'} value={form[k]} maxLength={300}
          onChange={(ev) => setForm({ ...form, [k]: ev.target.value })} /></label>)}
        <label className="text-xs font-semibold md:col-span-2">{id ? 'Alasan perubahan (min. 10 karakter)' : 'Reason for the change (min. 10 characters)'}<input className={input} required minLength={10} maxLength={500} value={form.reason} onChange={(e) => setForm({ ...form, reason: e.target.value })} /></label>
        <button type="submit" className={`${primaryBtn} self-end`} disabled={busy}>{id ? 'Simpan' : 'Save'}</button></form></section>
    {d.recent_changes.length > 0 && <section className={card}><h4 className="font-semibold">{id ? 'Riwayat perubahan' : 'Change history'}</h4>
      <ul className="mt-2 divide-y text-xs">{d.recent_changes.map((c, i) => <li key={i} className="flex justify-between py-1.5"><span>{c.action}</span><span className="text-[var(--egvox-text-muted)]">{fmtDate(c.created_at, id)}</span></li>)}</ul></section>}
  </div>;
}
