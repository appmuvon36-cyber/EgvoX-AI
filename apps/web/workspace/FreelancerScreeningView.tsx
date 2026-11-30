'use client';
import React, { useCallback, useEffect, useState } from 'react';
import Link from 'next/link';
import { egvoxApi } from '@/lib/egvox-api';
import { useAppState } from '@/lib/hooks/useAppState';
import type { ConflictDeclarationDTO, FreelancerScreeningInvitationDTO } from '@/packages/api-contracts';

const RELATIONSHIPS: Array<[ConflictDeclarationDTO['relationship'], string, string]> = [
  ['employment', 'Hubungan kerja', 'Employment'], ['ownership', 'Kepemilikan', 'Ownership'], ['family', 'Keluarga', 'Family'],
  ['prior_contribution', 'Kontribusi sebelumnya', 'Prior contribution'], ['financial_interest', 'Kepentingan finansial', 'Financial interest'], ['other', 'Lainnya', 'Other'],
];
const card = 'rounded-xl border border-[var(--egvox-border-default)] bg-[var(--egvox-bg-surface)] p-4';
const input = 'mt-1 w-full rounded-lg border bg-[var(--egvox-bg-canvas)] p-2 text-sm';

export const FreelancerScreeningView: React.FC = () => {
  const { locale } = useAppState();
  const id = locale === 'id';
  const [items, setItems] = useState<FreelancerScreeningInvitationDTO[]>([]);
  const [conflicts, setConflicts] = useState<ConflictDeclarationDTO[]>([]);
  const [answers, setAnswers] = useState<Record<string, Record<string, string>>>({});
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState('');
  const [notice, setNotice] = useState('');
  const [subjectType, setSubjectType] = useState<'organization' | 'project'>('organization');
  const [projectSlug, setProjectSlug] = useState('');
  const [relationship, setRelationship] = useState<ConflictDeclarationDTO['relationship']>('employment');
  const [description, setDescription] = useState('');

  const fetchAll = useCallback(async () => {
    const [s, c] = await Promise.all([
      egvoxApi<{ items: FreelancerScreeningInvitationDTO[] }>('/freelancer/screening-invitations'),
      egvoxApi<{ items: ConflictDeclarationDTO[] }>('/freelancer/conflict-declarations'),
    ]);
    return { screenings: s.items || [], declarations: c.items || [] };
  }, []);

  useEffect(() => {
    let active = true;
    void (async () => {
      try {
        const data = await fetchAll();
        if (active) { setItems(data.screenings); setConflicts(data.declarations); }
      } catch (e) {
        if (active) setError(e instanceof Error ? e.message : 'Unable to load screening invitations');
      } finally {
        if (active) setLoading(false);
      }
    })();
    return () => { active = false; };
  }, [fetchAll]);

  const reload = async () => { const data = await fetchAll(); setItems(data.screenings); setConflicts(data.declarations); };

  const respond = async (inv: FreelancerScreeningInvitationDTO, decision: 'respond' | 'decline') => {
    setError(''); setNotice('');
    try {
      const body = decision === 'respond' ? { decision, answers: answers[inv.id] || {} } : { decision, answers: {} };
      await egvoxApi('/freelancer/screening-invitations/' + inv.id + '/respond', { method: 'POST', body: JSON.stringify(body) });
      setNotice(decision === 'respond' ? (id ? 'Jawaban screening terkirim.' : 'Screening answers submitted.') : (id ? 'Undangan screening ditolak.' : 'Screening invitation declined.'));
      await reload();
    } catch (e) { setError(e instanceof Error ? e.message : 'Response failed'); }
  };

  const declare = async (e: React.FormEvent) => {
    e.preventDefault(); setError(''); setNotice('');
    try {
      await egvoxApi('/freelancer/conflict-declarations', { method: 'POST', body: JSON.stringify({ subject_type: subjectType, project_slug: projectSlug.trim(), relationship, description }) });
      setProjectSlug(''); setDescription('');
      setNotice(id ? 'Deklarasi konflik tersimpan. Anda tidak akan direkomendasikan untuk pihak tersebut.' : 'Conflict declaration saved. You will not be recommended to that party.');
      await reload();
    } catch (err) { setError(err instanceof Error ? err.message : 'Declaration failed'); }
  };

  const withdraw = async (declarationId: string) => {
    try { await egvoxApi('/freelancer/conflict-declarations/' + declarationId + '/withdraw', { method: 'POST', body: '{}' }); await reload(); }
    catch (e) { setError(e instanceof Error ? e.message : 'Withdraw failed'); }
  };

  return <main className="mx-auto max-w-5xl space-y-5 px-4 py-8 sm:px-6">
    <header><h1 className="text-2xl font-bold">{id ? 'Screening & Deklarasi Konflik' : 'Screening & Conflict Declarations'}</h1><p className="mt-1 text-sm text-[var(--egvox-text-secondary)]">{id ? 'Undangan screening dari Vendor bersifat non-binding. Jangan cantumkan harga atau tarif; syarat komersial hanya dibahas di penawaran privat.' : 'Vendor screening invitations are non-binding. Do not include prices or rates; commercial terms belong only in private offers.'}</p><Link href="/freelancer/invitations" className="mt-2 inline-block text-xs font-semibold text-[#027F86]">{id ? 'Undangan project' : 'Project invitations'} →</Link></header>
    {error && <p role="alert" className="rounded-lg border border-red-300 p-3 text-sm text-red-700">{error}</p>}
    {notice && <p role="status" className="rounded-lg border border-emerald-300 bg-emerald-50 p-3 text-sm text-emerald-800">{notice}</p>}
    <section className="space-y-3"><h2 className="font-bold">{id ? 'Undangan Screening' : 'Screening Invitations'}</h2>
      {loading ? <div className="h-32 animate-pulse rounded-xl bg-[var(--egvox-bg-subtle)]" /> : items.map((inv) => <article key={inv.id} className={card}>
        <p className="font-semibold">{inv.project_title}</p><p className="mt-1 text-xs text-[var(--egvox-text-muted)]">{inv.vendor_name} · {inv.status} · {new Date(inv.expires_at).toLocaleString()}</p>
        <p className="mt-2 rounded-lg bg-[var(--egvox-bg-canvas)] p-2 text-xs text-[var(--egvox-text-secondary)]">{inv.disclaimer}</p>
        {inv.invitation_note && <p className="mt-2 text-sm">{inv.invitation_note}</p>}
        <ol className="mt-3 space-y-3">{inv.questions.map((q, i) => <li key={i} className="text-sm"><p className="font-medium">{i + 1}. {q}</p>{inv.status === 'pending' ? <textarea aria-label={q} value={answers[inv.id]?.[String(i)] || ''} onChange={(e) => setAnswers((a) => ({ ...a, [inv.id]: { ...(a[inv.id] || {}), [String(i)]: e.target.value } }))} className={input + ' min-h-16'} /> : inv.answers?.[String(i)] && <p className="mt-1 text-[var(--egvox-text-secondary)]">→ {inv.answers[String(i)]}</p>}</li>)}</ol>
        {inv.status === 'pending' && <div className="mt-3 flex gap-2"><button type="button" onClick={() => void respond(inv, 'respond')} className="rounded-lg bg-[#027F86] px-3 py-2 text-xs font-semibold text-white">{id ? 'Kirim jawaban' : 'Submit answers'}</button><button type="button" onClick={() => void respond(inv, 'decline')} className="rounded-lg border px-3 py-2 text-xs font-semibold">{id ? 'Tolak' : 'Decline'}</button></div>}
      </article>)}
      {!loading && !items.length && <p className="rounded-xl border p-6 text-sm text-[var(--egvox-text-secondary)]">{id ? 'Belum ada undangan screening.' : 'No screening invitations yet.'}</p>}
    </section>
    <section className={card}><h2 className="font-bold">{id ? 'Deklarasi Konflik Kepentingan' : 'Conflict-of-Interest Declarations'}</h2><p className="mt-1 text-xs text-[var(--egvox-text-muted)]">{id ? 'Wajib bagi QA Specialist dan dianjurkan bagi semua freelancer. Deklarasi aktif mengecualikan Anda dari discovery pihak terkait.' : 'Required for QA Specialists and recommended for every freelancer. Active declarations exclude you from that party’s discovery.'}</p>
      <form onSubmit={declare} className="mt-3 grid gap-3 sm:grid-cols-2">
        <label className="text-xs font-semibold">{id ? 'Subjek' : 'Subject'}<select value={subjectType} onChange={(e) => setSubjectType(e.target.value as 'organization' | 'project')} className={input}><option value="organization">{id ? 'Vendor pemilik project' : 'Vendor that owns the project'}</option><option value="project">{id ? 'Project tertentu' : 'Specific project'}</option></select></label>
        <label className="text-xs font-semibold">{id ? 'Slug project publik' : 'Public project slug'}<input required pattern="[a-z0-9]+(-[a-z0-9]+)*" value={projectSlug} onChange={(e) => setProjectSlug(e.target.value)} className={input} /></label>
        <label className="text-xs font-semibold">{id ? 'Hubungan' : 'Relationship'}<select value={relationship} onChange={(e) => setRelationship(e.target.value as ConflictDeclarationDTO['relationship'])} className={input}>{RELATIONSHIPS.map(([v, a, b]) => <option key={v} value={v}>{id ? a : b}</option>)}</select></label>
        <label className="text-xs font-semibold">{id ? 'Keterangan (opsional)' : 'Details (optional)'}<input maxLength={2000} value={description} onChange={(e) => setDescription(e.target.value)} className={input} /></label>
        <div><button className="rounded-xl border px-4 py-2 text-sm font-semibold">{id ? 'Simpan deklarasi' : 'Save declaration'}</button></div>
      </form>
      <div className="mt-4 divide-y divide-[var(--egvox-border-default)]">{conflicts.map((c) => <div key={c.id} className="flex flex-wrap items-center justify-between gap-2 py-2 text-sm"><div><p className="font-semibold">{c.subject_type === 'organization' ? (c.vendor_name || 'Vendor') : (c.project_title || c.project_slug)}</p><p className="text-xs text-[var(--egvox-text-muted)]">{c.relationship} · {c.status}</p></div>{c.status === 'active' && <button type="button" onClick={() => void withdraw(c.id)} className="rounded-lg border px-3 py-1.5 text-xs font-semibold">{id ? 'Tarik' : 'Withdraw'}</button>}</div>)}</div>
      {!loading && !conflicts.length && <p className="mt-3 text-sm text-[var(--egvox-text-secondary)]">{id ? 'Belum ada deklarasi.' : 'No declarations yet.'}</p>}
    </section>
  </main>;
};
