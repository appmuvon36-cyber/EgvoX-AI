'use client';
// Phase 12 — Annotation Workspace & Freelancer Annotation (Master PRD §8). Every value comes from FastAPI: service types,
// versioned schemas, projects, tasks segmented from QA-accepted private media, funded annotator assignments, autosaved
// drafts, immutable submissions, independent reviews, payouts and exports. The workspace is desktop-first (PRD §8.4).
import React, { useCallback, useEffect, useMemo, useRef, useState } from 'react';
import Link from 'next/link';
import { egvoxApi } from '@/lib/egvox-api';
import { useAppState } from '@/lib/hooks/useAppState';
import { activeVendorOrg } from './RecruitmentViews';
import { card, formatMinor, idempotencyKey, input, LoadingBlock, Notice, primaryBtn, secondaryBtn, StatusPill } from './recruitment-ui';

type ServiceType = { code: string; label_en: string; label_id: string; geometry: string; active: boolean };
type ReasonCode = { code: string; label_en: string; label_id: string; decisions: string[] };
type Label = { key: string; name_en: string; name_id: string };
type Attr = { key: string; type: 'enum' | 'text' | 'number' | 'boolean'; options: string[]; required: boolean };
type SchemaDef = { geometry: 'segment' | 'bbox' | 'classification' | 'caption'; labels: Label[]; attributes: Attr[]; allow_tracks: boolean; min_items: number; coverage?: 'range' | 'per_hand' };
type Segment = { id: string; label: string; start_ms: number; end_ms: number; attributes?: Record<string, unknown> };
type Box = { id: string; label: string; frame_ms: number; x: number; y: number; w: number; h: number; track_id?: string; attributes?: Record<string, unknown> };
type Classification = { label: string; attributes?: Record<string, unknown> };
type Caption = { start_ms: number; end_ms: number; text: string };
type AnnData = { segments?: Segment[]; boxes?: Box[]; classifications?: Classification[]; captions?: Caption[] };
type TaskDetail = { id: string; status: string; project_title: string; service_type: string; start_ms: number; end_ms: number; instructions: string; schema_version: number;
  revision_count: number; revision_limit: number; due_at: string | null; schema: SchemaDef; viewer_role: 'annotator' | 'reviewer' | 'viewer';
  media: { duration_ms: number | null; frame_rate: number | null; width: number | null; height: number | null; title: string } | null;
  draft: { data: AnnData; saved_at: string } | null; submissions: { id: string; version: number; data: AnnData; data_sha256: string; item_count: number; created_at: string }[];
  reviews: { id: string; submission_id: string; reviewer_type: string; decision: string; reason_codes: string[]; notes: string; created_at: string }[];
  acceptance: { payment_status: string; payment_status_reason: string | null; gross_minor: number; net_minor: number; currency: string; evidence_sha256: string } | null;
  can_edit: boolean; can_review: boolean };

const errorText = (e: unknown, fallback: string) => (e instanceof Error ? e.message : fallback);
const post = <T,>(path: string, body: unknown, idem = false) => egvoxApi<T>(path, { method: 'POST', body: JSON.stringify(body), headers: idem ? { 'Idempotency-Key': idempotencyKey() } : undefined });
const clock = (ms: number) => { const s = Math.max(0, ms) / 1000; const m = Math.floor(s / 60); return `${m}:${(s - m * 60).toFixed(2).padStart(5, '0')}`; };
const uid = () => (typeof crypto !== 'undefined' && 'randomUUID' in crypto ? crypto.randomUUID().slice(0, 8) : Math.random().toString(36).slice(2, 10));
const COLORS = ['#027F86', '#FC840E', '#7C3AED', '#0EA5E9', '#DC2626', '#16A34A', '#CA8A04', '#DB2777', '#4B5563'];

const COVERAGE_LABELS: Label[] = [
  { key: 'no_task_movement', name_en: 'No task movement', name_id: 'Tidak ada gerakan tugas' },
  { key: 'not_observable', name_en: 'Not observable', name_id: 'Tidak bisa diamati' },
  { key: 'other_movement', name_en: 'Other movement', name_id: 'Gerakan lain' }];
type Gap = { hand?: 'left' | 'right'; start: number; end: number };
// Same rule as open_intervals() in backend/domains/annotation/rules.py, which decides on submission.
function openIntervals(coverage: SchemaDef['coverage'], segments: Segment[], start: number, end: number): Gap[] {
  if (!coverage) return [];
  const sorted = [...segments].sort((a, b) => a.start_ms - b.start_ms); const out: Gap[] = [];
  for (const hand of coverage === 'per_hand' ? (['left', 'right'] as const) : [undefined]) {
    let at = start;
    for (const s of sorted) {
      if (hand && s.attributes?.hand !== hand && s.attributes?.hand !== 'both') continue;
      if (at >= end) break;
      if (s.start_ms > at) out.push({ hand, start: at, end: Math.min(s.start_ms, end) });
      at = Math.max(at, s.end_ms);
    }
    if (at < end) out.push({ hand, start: at, end });
  }
  return out;
}

function useServiceTypes() {
  const [data, setData] = useState<{ items: ServiceType[]; reason_codes: ReasonCode[] }>({ items: [], reason_codes: [] });
  useEffect(() => { let active = true; void egvoxApi<{ items: ServiceType[]; reason_codes: ReasonCode[] }>('/annotation/service-types').then((r) => { if (active) setData(r); }).catch(() => undefined); return () => { active = false; }; }, []);
  return data;
}

async function downloadExport(projectId: string, format: string) {
  const match = document.cookie.match(/(?:^|; )egvox_csrf=([^;]+)/);
  const res = await fetch('/api/v1/annotation/projects/' + projectId + '/exports', { method: 'POST', credentials: 'same-origin',
    headers: { 'content-type': 'application/json', 'x-egvox-csrf': match ? decodeURIComponent(match[1]) : '' }, body: JSON.stringify({ format }) });
  if (!res.ok) { const p = await res.json().catch(() => ({})); throw new Error(p?.error?.message || 'Export failed'); }
  const blob = await res.blob(); const url = URL.createObjectURL(blob);
  const a = document.createElement('a'); a.href = url; a.download = `annotation-${projectId.slice(0, 8)}.${format}`; a.click(); URL.revokeObjectURL(url);
  return res.headers.get('x-content-sha256') || '';
}

// --------------------------------------------------------------------------------------------- annotation workspace
export const AnnotationWorkspace: React.FC<{ taskId: string }> = ({ taskId }) => {
  const { locale } = useAppState(); const id = locale === 'id'; const { reason_codes } = useServiceTypes();
  const [t, setT] = useState<TaskDetail | null>(null); const [data, setData] = useState<AnnData>({}); const [error, setError] = useState(''); const [notice, setNotice] = useState('');
  const [src, setSrc] = useState(''); const [now, setNow] = useState(0); const [playing, setPlaying] = useState(false);
  const [label, setLabel] = useState(''); const [mark, setMark] = useState<{ in: number | null; out: number | null }>({ in: null, out: null });
  const [hand, setHand] = useState<Gap['hand']>(undefined);
  const [selected, setSelected] = useState<string | null>(null); const [track, setTrack] = useState(''); const [caption, setCaption] = useState('');
  const [dirty, setDirty] = useState(false); const [savedAt, setSavedAt] = useState(''); const [hints, setHints] = useState<string[]>([]); const [tab, setTab] = useState<'items' | 'history' | 'preview'>('items');
  const [review, setReview] = useState({ decision: 'accepted', codes: [] as string[], notes: '' });
  const video = useRef<HTMLVideoElement>(null); const overlay = useRef<HTMLDivElement>(null); const drag = useRef<{ x: number; y: number } | null>(null);
  const [draftBox, setDraftBox] = useState<{ x: number; y: number; w: number; h: number } | null>(null);

  const load = useCallback(() => egvoxApi<TaskDetail>('/annotation/tasks/' + taskId), [taskId]);
  useEffect(() => { let active = true; void load().then((x) => { if (!active) return; setT(x); setLabel(x.schema.labels[0]?.key || '');
    setData(x.can_edit ? (x.draft?.data || x.submissions[0]?.data || {}) : (x.submissions[0]?.data || x.draft?.data || {})); setSavedAt(x.draft?.saved_at || '');
    if (x.viewer_role !== 'viewer' && !['finalized', (id?'ditolak':'rejected'), 'canceled'].includes(x.status)) void post<{ url: string }>('/annotation/tasks/' + taskId + '/media-url', {}).then((m) => { if (active) setSrc(m.url); }).catch((e) => { if (active) setError(errorText(e, (id?'Media tidak tersedia':'Media unavailable'))); });
  }).catch((e) => { if (active) setError(errorText(e, (id?'Tidak dapat memuat tugas':'Unable to load task'))); }); return () => { active = false; }; }, [id, load, taskId]);

  const fps = t?.media?.frame_rate || 30; const frameMs = 1000 / fps;
  const range = t ? { start: t.start_ms, end: t.end_ms } : { start: 0, end: 1 };
  const geometry = t?.schema.geometry;
  type AnyItem = Partial<Segment & Box & Caption>;
  const items = useMemo<AnyItem[]>(() => (geometry === 'segment' ? data.segments || [] : geometry === 'bbox' ? data.boxes || [] : geometry === 'classification' ? data.classifications || [] : data.captions || []), [data, geometry]);
  const gaps = useMemo(() => (t ? openIntervals(t.schema.coverage, data.segments || [], t.start_ms, t.end_ms) : []), [t, data.segments]);
  const labelName = (k: string) => { const l = t?.schema.labels.find((x) => x.key === k); return l ? (id ? l.name_id : l.name_en) : k; };
  const color = (k: string) => COLORS[Math.max(0, t?.schema.labels.findIndex((x) => x.key === k) ?? 0) % COLORS.length];
  const update = (next: AnnData) => { setData(next); setDirty(true); };
  const seek = useCallback((ms: number) => { const v = video.current; const clamped = Math.min(range.end, Math.max(range.start, ms)); if (v) v.currentTime = clamped / 1000; setNow(clamped); }, [range.start, range.end]);

  const save = useCallback(async (quiet = false) => {
    if (!t?.can_edit) return;
    try { const r = await egvoxApi<{ saved_at: string; validation: string[] }>('/annotation/tasks/' + taskId + '/draft', { method: 'PUT', body: JSON.stringify({ data }) });
      setSavedAt(r.saved_at); setHints(r.validation); setDirty(false); if (!quiet) setNotice(id ? 'Draft tersimpan.' : 'Draft saved.');
      if (t.status !== 'in_progress') setT({ ...t, status: 'in_progress' });
    } catch (e) { setError(errorText(e, (id?'Gagal menyimpan':'Save failed'))); }
  }, [t, taskId, data, id]);
  useEffect(() => { if (!dirty || !t?.can_edit) return; const h = window.setTimeout(() => void save(true), 2500); return () => window.clearTimeout(h); }, [dirty, data, save, t?.can_edit]);

  const addSegment = useCallback(() => {
    if (!t?.can_edit || !label) return;
    const start = Math.round(mark.in ?? now); const end = Math.round(mark.out ?? Math.min(range.end, now + 1000));
    if (end <= start) { setError(id ? 'Titik akhir harus setelah titik awal.' : 'Out point must be after the in point.'); return; }
    if (geometry === 'segment') { const sid = uid(); update({ ...data, segments: [...(data.segments || []), { id: sid, label, start_ms: Math.max(range.start, start), end_ms: Math.min(range.end, end), attributes: hand ? { hand } : {} }] }); setSelected(sid); }
    if (geometry === 'caption') { if (!caption.trim()) { setError(id ? 'Isi teks caption.' : 'Enter the caption text.'); return; } update({ ...data, captions: [...(data.captions || []), { start_ms: Math.max(range.start, start), end_ms: Math.min(range.end, end), text: caption.trim() }] }); setCaption(''); }
    setMark({ in: null, out: null }); setHand(undefined); setError('');
  }, [t, label, mark, now, range.start, range.end, geometry, data, caption, id, hand]);
  const nextGap = () => { const g = gaps.find((x) => x.start > now) || gaps[0]; if (!g) return; video.current?.pause(); seek(g.start); setMark({ in: g.start, out: g.end }); setHand(g.hand); };

  const remove = useCallback((key: string) => {
    if (!t?.can_edit) return;
    if (geometry === 'segment') update({ ...data, segments: (data.segments || []).filter((s) => s.id !== key) });
    if (geometry === 'bbox') update({ ...data, boxes: (data.boxes || []).filter((b) => b.id !== key) });
    if (geometry === 'classification') update({ ...data, classifications: (data.classifications || []).filter((_, i) => String(i) !== key) });
    if (geometry === 'caption') update({ ...data, captions: (data.captions || []).filter((_, i) => String(i) !== key) });
    setSelected(null);
  }, [t, geometry, data]);

  useEffect(() => {
    const onKey = (e: KeyboardEvent) => {
      const target = e.target as HTMLElement; if (['INPUT', 'TEXTAREA', 'SELECT'].includes(target.tagName)) return;
      const v = video.current;
      if ((e.ctrlKey || e.metaKey) && e.key.toLowerCase() === 's') { e.preventDefault(); void save(); return; }
      if (e.key === ' ') { e.preventDefault(); if (v) { if (v.paused) void v.play(); else v.pause(); } }
      else if (e.key === 'ArrowLeft') { e.preventDefault(); seek(now - (e.shiftKey ? 1000 : frameMs)); }
      else if (e.key === 'ArrowRight') { e.preventDefault(); seek(now + (e.shiftKey ? 1000 : frameMs)); }
      else if (e.key === '[') setMark((m) => ({ ...m, in: now }));
      else if (e.key === ']') setMark((m) => ({ ...m, out: now }));
      else if (e.key === 'Enter') { e.preventDefault(); addSegment(); }
      else if ((e.key === 'Delete' || e.key === 'Backspace') && selected) { e.preventDefault(); remove(selected); }
      else if (/^[1-9]$/.test(e.key) && t) { const l = t.schema.labels[Number(e.key) - 1]; if (l) setLabel(l.key); }
    };
    window.addEventListener('keydown', onKey); return () => window.removeEventListener('keydown', onKey);
  }, [now, frameMs, seek, addSegment, remove, selected, save, t]);

  if (!t) return error ? <main className="mx-auto max-w-6xl p-6"><Notice error={error} /></main> : <main className="mx-auto max-w-6xl p-6"><LoadingBlock /></main>;
  const span = Math.max(1, range.end - range.start); const pct = (ms: number) => `${((ms - range.start) / span) * 100}%`;
  const point = (e: React.MouseEvent) => { const r = overlay.current!.getBoundingClientRect(); return { x: Math.min(1, Math.max(0, (e.clientX - r.left) / r.width)), y: Math.min(1, Math.max(0, (e.clientY - r.top) / r.height)) }; };
  const frameBoxes = (data.boxes || []).filter((b) => Math.abs(b.frame_ms - now) <= frameMs / 2 + 1);
  const sel = selected ? (geometry === 'segment' ? (data.segments || []).find((s) => s.id === selected) : geometry === 'bbox' ? (data.boxes || []).find((b) => b.id === selected) : geometry === 'classification' ? (data.classifications || [])[Number(selected)] : undefined) : undefined;
  const setAttr = (key: string, value: unknown) => {
    if (!sel || !t.can_edit) return;
    const next = { ...(sel.attributes || {}), [key]: value === '' ? undefined : value };
    if (geometry === 'segment') update({ ...data, segments: (data.segments || []).map((s) => s.id === selected ? { ...s, attributes: next } : s) });
    if (geometry === 'bbox') update({ ...data, boxes: (data.boxes || []).map((b) => b.id === selected ? { ...b, attributes: next } : b) });
    if (geometry === 'classification') update({ ...data, classifications: (data.classifications || []).map((c, i) => String(i) === selected ? { ...c, attributes: next } : c) });
  };
  const latest = t.submissions[0];
  const submit = async () => { setError(''); setNotice(''); try { if (dirty) await save(true); const r = await post<{ version: number }>('/annotation/tasks/' + taskId + '/submit', {}, true); setNotice((id ? 'Versi ' : 'Version ') + r.version + (id ? ' dikirim untuk review.' : ' submitted for review.')); const x = await load(); setT(x); }
    catch (e) { setError(errorText(e, (id?'Pengajuan gagal':'Submission failed'))); } };
  const sendReview = async () => { setError(''); if (!latest) return; try { await post('/annotation/tasks/' + taskId + '/reviews', { submission_id: latest.id, decision: review.decision, reason_codes: review.decision === 'accepted' ? [] : review.codes, notes: review.notes }, true); setNotice(id ? 'Review dicatat.' : 'Review recorded.'); setT(await load()); }
    catch (e) { setError(errorText(e, (id?'Review gagal':'Review failed'))); } };

  return <main className="mx-auto max-w-7xl space-y-4 px-4 py-6 sm:px-6">
    <header className="flex flex-wrap items-center justify-between gap-2"><div><h1 className="text-xl font-bold">{t.project_title}</h1>
      <p className="text-xs text-[var(--egvox-text-muted)]">{t.media?.title} · {clock(t.start_ms)}–{clock(t.end_ms)} · {id ? 'skema' : 'schema'} v{t.schema_version} · {id ? 'revisi' : 'revisions'} {t.revision_count}/{t.revision_limit}{t.due_at ? ' · ' + (id ? 'tenggat ' : 'due ') + new Date(t.due_at).toLocaleString() : ''}</p></div>
      <span className="flex items-center gap-2"><StatusPill value={t.status} />{t.can_edit && <span className="text-xs text-[var(--egvox-text-muted)]">{dirty ? (id ? 'Belum tersimpan…' : 'Unsaved…') : savedAt ? (id ? 'Tersimpan ' : 'Saved ') + new Date(savedAt).toLocaleTimeString() : ''}</span>}</span></header>
    <p className="rounded-xl border border-[var(--egvox-border-default)] bg-[var(--egvox-bg-subtle)] p-2 text-xs lg:hidden">{id ? 'Workspace anotasi dioptimalkan untuk desktop/tablet. Di ponsel gunakan untuk melihat status.' : 'The annotation workspace is optimized for desktop/tablet. On phones use it to check status.'}</p>
    <Notice error={error} notice={notice} />
    {t.instructions && <details className={card + ' text-sm'}><summary className="cursor-pointer font-semibold">{id ? 'Instruksi' : 'Instructions'}</summary><p className="mt-2 whitespace-pre-wrap">{t.instructions}</p></details>}
    <div className="grid gap-4 lg:grid-cols-[1fr_340px]">
      <section className={card + ' space-y-3'}>
        <div className="relative overflow-hidden rounded-xl bg-black" style={{ aspectRatio: t.media?.width && t.media?.height ? `${t.media.width}/${t.media.height}` : '16/9' }}>
          {src ? <video ref={video} src={src} className="absolute inset-0 h-full w-full" preload="auto" playsInline
            onLoadedMetadata={() => seek(t.start_ms)} onPlay={() => setPlaying(true)} onPause={() => setPlaying(false)}
            onTimeUpdate={(e) => { const ms = e.currentTarget.currentTime * 1000; if (ms >= range.end) { e.currentTarget.pause(); e.currentTarget.currentTime = range.end / 1000; } setNow(Math.min(ms, range.end)); }} />
            : <div className="absolute inset-0 flex items-center justify-center text-xs text-white/70">{t.viewer_role === 'viewer' || ['finalized', (id?'ditolak':'rejected')].includes(t.status) ? (id ? 'Media hanya untuk annotator/reviewer pada tugas terbuka.' : 'Media is available to the annotator/reviewer of open tasks only.') : (id ? 'Memuat media…' : 'Loading media…')}</div>}
          {geometry === 'bbox' && <div ref={overlay} className="absolute inset-0" style={{ cursor: t.can_edit && !playing ? 'crosshair' : 'default' }}
            onMouseDown={(e) => { if (!t.can_edit || playing) return; drag.current = point(e); setDraftBox({ ...drag.current, w: 0, h: 0 }); }}
            onMouseMove={(e) => { if (!drag.current) return; const p = point(e); setDraftBox({ x: Math.min(p.x, drag.current.x), y: Math.min(p.y, drag.current.y), w: Math.abs(p.x - drag.current.x), h: Math.abs(p.y - drag.current.y) }); }}
            onMouseUp={() => { const b = draftBox; drag.current = null; setDraftBox(null); if (!b || b.w < 0.005 || b.h < 0.005 || !label) return;
              const bid = uid(); update({ ...data, boxes: [...(data.boxes || []), { id: bid, label, frame_ms: Math.round(now), x: +b.x.toFixed(4), y: +b.y.toFixed(4), w: +b.w.toFixed(4), h: +b.h.toFixed(4), ...(t.schema.allow_tracks ? { track_id: track || bid } : {}), attributes: {} }] }); setSelected(bid); }}>
            {[...frameBoxes, ...(draftBox ? [{ id: '_draft', label, ...draftBox, frame_ms: now }] : [])].map((b) => <div key={b.id} onClick={(e) => { e.stopPropagation(); if (b.id !== '_draft') setSelected(b.id); }}
              className="absolute border-2" style={{ left: `${b.x * 100}%`, top: `${b.y * 100}%`, width: `${b.w * 100}%`, height: `${b.h * 100}%`, borderColor: color(b.label), boxShadow: selected === b.id ? '0 0 0 2px white' : undefined }}>
              <span className="absolute -top-5 left-0 rounded px-1 text-[10px] text-white" style={{ background: color(b.label) }}>{labelName(b.label)}{'track_id' in b && b.track_id ? ' #' + b.track_id : ''}</span></div>)}</div>}
        </div>
        <div className="flex flex-wrap items-center gap-2 text-xs">
          <button type="button" className={secondaryBtn} onClick={() => { const v = video.current; if (v) { if (v.paused) void v.play(); else v.pause(); } }} aria-label={playing ? 'Pause' : 'Play'}>{playing ? (id ? 'Jeda' : 'Pause') : (id ? 'Putar' : 'Play')} (Space)</button>
          <button type="button" className={secondaryBtn} onClick={() => seek(now - frameMs)} aria-label={id ? 'Frame sebelumnya' : 'Previous frame'}>◀ {id ? 'frame' : 'frame'}</button>
          <button type="button" className={secondaryBtn} onClick={() => seek(now + frameMs)} aria-label={id ? 'Frame berikutnya' : 'Next frame'}>{id ? 'frame' : 'frame'} ▶</button>
          <span className="font-mono tabular-nums">{clock(now)} · f{Math.round(now / frameMs)} · {fps.toFixed(2)} fps</span>
          {(geometry === 'segment' || geometry === 'caption') && t.can_edit && <>
            <button type="button" className={secondaryBtn} onClick={() => setMark({ ...mark, in: now })}>[ in {mark.in !== null ? clock(mark.in) : ''}</button>
            <button type="button" className={secondaryBtn} onClick={() => setMark({ ...mark, out: now })}>] out {mark.out !== null ? clock(mark.out) : ''}</button>
            {geometry === 'caption' && <input value={caption} maxLength={2000} onChange={(e) => setCaption(e.target.value)} placeholder={id ? 'Teks caption' : 'Caption text'} className={input + ' mt-0 w-56'} />}
            <button type="button" className={primaryBtn} onClick={addSegment}>{geometry === 'caption' ? (id ? 'Tambah caption' : 'Add caption') : (id ? 'Tambah segmen' : 'Add segment')} (Enter)</button></>}
          {geometry === 'bbox' && t.schema.allow_tracks && t.can_edit && <label className="flex items-center gap-1">Track ID<input value={track} maxLength={40} onChange={(e) => setTrack(e.target.value)} className={input + ' mt-0 w-24'} /></label>}
        </div>
        {t.schema.coverage && <div className="flex flex-wrap items-center gap-2 text-xs" role="status">
          <span>{gaps.length ? (id ? `${gaps.length} bagian belum dijelaskan` : `${gaps.length} intervals not explained yet`) : (id ? 'Seluruh waktu sudah dijelaskan.' : 'Every moment is explained.')}</span>
          {gaps.length > 0 && t.can_edit && <button type="button" className={secondaryBtn} onClick={nextGap}>{id ? 'Buka bagian berikutnya' : 'Open next interval'}</button>}
          {hand && <span>{hand === 'left' ? (id ? 'Tangan kiri' : 'Left hand') : (id ? 'Tangan kanan' : 'Right hand')}</span>}</div>}
        <div className="relative h-10 cursor-pointer rounded-lg bg-[var(--egvox-bg-subtle)]" role="slider" aria-label={id ? 'Linimasa' : 'Timeline'} aria-valuemin={range.start} aria-valuemax={range.end} aria-valuenow={Math.round(now)} tabIndex={0}
          onClick={(e) => { const r = e.currentTarget.getBoundingClientRect(); seek(range.start + ((e.clientX - r.left) / r.width) * span); }}>
          {(geometry === 'segment' ? data.segments || [] : geometry === 'caption' ? (data.captions || []).map((c, i) => ({ ...c, id: String(i), label: '' })) : []).map((s) => <div key={s.id} title={labelName(s.label)}
            onClick={(e) => { e.stopPropagation(); setSelected(s.id); seek(s.start_ms); }} className="absolute top-1 h-8 rounded opacity-80"
            style={{ left: pct(s.start_ms), width: `calc(${pct(s.end_ms)} - ${pct(s.start_ms)})`, background: s.label ? color(s.label) : '#027F86', outline: selected === s.id ? '2px solid currentColor' : undefined }} />)}
          {(data.boxes || []).map((b) => <div key={b.id} className="absolute top-0 h-2 w-0.5" style={{ left: pct(b.frame_ms), background: color(b.label) }} />)}
          {gaps.map((g) => <div key={(g.hand || '') + g.start} className={'pointer-events-none absolute h-1 bg-amber-500 ' + (g.hand === 'left' ? 'top-0' : 'bottom-0')} style={{ left: pct(g.start), width: `calc(${pct(g.end)} - ${pct(g.start)})` }} />)}
          {mark.in !== null && <div className="absolute top-0 h-full w-0.5 bg-emerald-600" style={{ left: pct(mark.in) }} />}
          {mark.out !== null && <div className="absolute top-0 h-full w-0.5 bg-red-600" style={{ left: pct(mark.out) }} />}
          <div className="absolute top-0 h-full w-0.5 bg-[var(--egvox-text-primary)]" style={{ left: pct(now) }} />
        </div>
        <p className="text-[11px] text-[var(--egvox-text-muted)]">{id ? 'Pintasan: Spasi putar/jeda · ←/→ frame (Shift = 1 dtk) · [ / ] titik masuk/keluar · Enter tambah · 1–9 pilih label · Delete hapus · Ctrl/⌘+S simpan.' : 'Shortcuts: Space play/pause · ←/→ frame (Shift = 1 s) · [ / ] in/out points · Enter add · 1–9 select label · Delete remove · Ctrl/⌘+S save.'}</p>
      </section>
      <aside className="space-y-4">
        <section className={card}><h2 className="text-sm font-semibold">{id ? 'Label' : 'Labels'}</h2>
          <div className="mt-2 space-y-1">{t.schema.labels.map((l, i) => <label key={l.key} className="flex items-center gap-2 text-sm"><input type="radio" name="label" checked={label === l.key} onChange={() => setLabel(l.key)} disabled={!t.can_edit} />
            <span className="inline-block h-3 w-3 rounded" style={{ background: COLORS[i % COLORS.length] }} />{id ? l.name_id : l.name_en}<span className="ml-auto text-[10px] text-[var(--egvox-text-muted)]">{i < 9 ? i + 1 : ''}</span></label>)}</div>
          {geometry === 'classification' && t.can_edit && <button type="button" className={secondaryBtn + ' mt-2'} onClick={() => label && update({ ...data, classifications: [...(data.classifications || []), { label, attributes: {} }] })}>{id ? 'Tambah klasifikasi' : 'Add classification'}</button>}</section>
        {sel && t.schema.attributes.length > 0 && <section className={card}><h2 className="text-sm font-semibold">{id ? 'Atribut item terpilih' : 'Selected item attributes'}</h2>
          <div className="mt-2 space-y-2">{t.schema.attributes.map((a) => { const v = (sel.attributes || {})[a.key]; return <label key={a.key} className="block text-xs font-semibold">{a.key}{a.required ? ' *' : ''}
            {a.type === 'enum' ? <select disabled={!t.can_edit} value={String(v ?? '')} onChange={(e) => setAttr(a.key, e.target.value)} className={input}><option value="">—</option>{a.options.map((o) => <option key={o}>{o}</option>)}</select>
              : a.type === 'boolean' ? <input type="checkbox" disabled={!t.can_edit} checked={v === true} onChange={(e) => setAttr(a.key, e.target.checked)} className="ml-2" />
              : <input disabled={!t.can_edit} type={a.type === 'number' ? 'number' : 'text'} value={v === undefined || v === null ? '' : String(v)} onChange={(e) => setAttr(a.key, a.type === 'number' ? (e.target.value === '' ? '' : Number(e.target.value)) : e.target.value)} className={input} />}</label>; })}</div></section>}
        <section className={card}>
          <div className="flex gap-1 text-xs">{(['items', 'history', 'preview'] as const).map((k) => <button key={k} type="button" onClick={() => setTab(k)} className={'rounded-lg px-2 py-1 font-semibold ' + (tab === k ? 'bg-[#027F86] text-white' : 'border')}>
            {k === 'items' ? (id ? 'Item' : 'Items') + ` (${items.length})` : k === 'history' ? (id ? 'Riwayat versi' : 'Version history') : (id ? 'Pratinjau ekspor' : 'Export preview')}</button>)}</div>
          {tab === 'items' && <ul className="mt-2 max-h-72 space-y-1 overflow-auto text-xs">{items.map((it, i) => { const key = it.id ?? String(i);
            return <li key={key} className={'flex items-center justify-between gap-2 rounded px-1 ' + (selected === key ? 'bg-[var(--egvox-bg-subtle)]' : '')}>
              <button type="button" className="text-left" onClick={() => { setSelected(key); if (it.start_ms !== undefined) seek(it.start_ms); if (it.frame_ms !== undefined) seek(it.frame_ms); }}>
                {it.label ? labelName(it.label) : ''}{it.start_ms !== undefined && it.end_ms !== undefined ? ` ${clock(it.start_ms)}–${clock(it.end_ms)}` : ''}{it.frame_ms !== undefined ? ` @${clock(it.frame_ms)}${it.track_id ? ' #' + it.track_id : ''}` : ''}{it.text ? ` “${it.text.slice(0, 40)}”` : ''}</button>
              {t.can_edit && <button type="button" aria-label={id ? 'Hapus' : 'Remove'} onClick={() => remove(key)} className="text-red-700">×</button>}</li>; })}
            {!items.length && <li className="text-[var(--egvox-text-muted)]">{id ? 'Belum ada anotasi.' : 'No annotations yet.'}</li>}</ul>}
          {tab === 'history' && <ul className="mt-2 space-y-2 text-xs">{t.submissions.map((s) => { const rv = t.reviews.find((r) => r.submission_id === s.id); return <li key={s.id}>
            <span className="font-semibold">v{s.version}</span> · {s.item_count} item · {new Date(s.created_at).toLocaleString()} <span className="font-mono text-[10px]">{s.data_sha256.slice(0, 10)}…</span>
            {rv && <span className="block">{rv.decision}{rv.reason_codes.length ? ' · ' + rv.reason_codes.join(', ') : ''}{rv.notes ? ' — ' + rv.notes : ''}</span>}</li>; })}
            {!t.submissions.length && <li className="text-[var(--egvox-text-muted)]">{id ? 'Belum ada submission.' : 'No submissions yet.'}</li>}</ul>}
          {tab === 'preview' && <pre className="mt-2 max-h-72 overflow-auto rounded bg-[var(--egvox-bg-subtle)] p-2 text-[10px]">{JSON.stringify(data, null, 1)}</pre>}
        </section>
        {hints.length > 0 && t.can_edit && <section className="rounded-xl border border-amber-300 bg-amber-50 p-3 text-xs text-amber-900"><p className="font-semibold">{id ? 'Validasi skema' : 'Schema validation'}</p><ul className="mt-1 list-disc pl-4">{hints.slice(0, 10).map((h) => <li key={h}>{h}</li>)}</ul></section>}
        {t.can_edit && <div className="flex gap-2"><button type="button" className={secondaryBtn} onClick={() => void save()}>{id ? 'Simpan draft' : 'Save draft'}</button>
          <button type="button" className={primaryBtn} onClick={() => void submit()}>{id ? 'Kirim untuk review' : 'Submit for review'}</button></div>}
        {t.can_review && latest && <section className={card + ' space-y-2'}><h2 className="text-sm font-semibold">{id ? 'Review' : 'Review'} v{latest.version}</h2>
          <select value={review.decision} onChange={(e) => setReview({ ...review, decision: e.target.value, codes: [] })} className={input}>
            <option value="accepted">{id?'diterima':'accepted'}</option><option value="revision_requested" disabled={t.revision_count >= t.revision_limit}>{id?'revisi diminta':'revision requested'}{t.revision_count >= t.revision_limit ? (id ? ' (batas revisi)' : ' (revision limit)') : ''}</option><option value="rejected">{id?'ditolak':'rejected'}</option></select>
          {review.decision !== 'accepted' && <div className="text-xs">{reason_codes.filter((c) => c.decisions.includes(review.decision)).map((c) => <label key={c.code} className="flex items-center gap-2"><input type="checkbox" checked={review.codes.includes(c.code)}
            onChange={(e) => setReview({ ...review, codes: e.target.checked ? [...review.codes, c.code] : review.codes.filter((x) => x !== c.code) })} />{id ? c.label_id : c.label_en}</label>)}</div>}
          {review.decision !== 'accepted' && <textarea value={review.notes} minLength={10} maxLength={4000} onChange={(e) => setReview({ ...review, notes: e.target.value })} placeholder={id ? 'Catatan bukti (min. 10 karakter)' : 'Evidence notes (min. 10 characters)'} className={input + ' min-h-16'} />}
          <button type="button" className={primaryBtn} disabled={review.decision !== 'accepted' && (!review.codes.length || review.notes.trim().length < 10)} onClick={() => void sendReview()}>{id ? 'Simpan review' : 'Save review'}</button></section>}
        {t.acceptance && <p className="rounded-xl border border-emerald-200 bg-emerald-50 p-3 text-xs text-emerald-900">{id ? 'Diterima' : 'Accepted'} · {t.acceptance.payment_status} · {formatMinor(t.acceptance.net_minor, t.acceptance.currency, locale)} net{t.acceptance.payment_status_reason ? ' · ' + t.acceptance.payment_status_reason : ''}</p>}
      </aside>
    </div>
  </main>;
};

// --------------------------------------------------------------------------------------------------- task lists
type TaskRow = { id: string; status: string; start_ms: number; end_ms: number; due_at: string | null; revision_count: number; revision_limit: number; project_title: string;
  service_type: string; media_title: string | null; role: string; payment_status: string | null; net_minor: number | null; currency: string | null };
export const FreelancerAnnotationView: React.FC = () => {
  const { locale } = useAppState(); const id = locale === 'id';
  const [items, setItems] = useState<TaskRow[] | null>(null); const [error, setError] = useState('');
  useEffect(() => { let active = true; void egvoxApi<{ items: TaskRow[] }>('/freelancer/annotation-tasks').then((r) => { if (active) setItems(r.items || []); }).catch((e) => { if (active) setError(errorText(e, (id?'Tidak dapat memuat tugas':'Unable to load tasks'))); }); return () => { active = false; }; }, [id]);
  return <section className={card}><h2 className="font-bold">{id ? 'Tugas anotasi' : 'Annotation tasks'}</h2>
    <p className="mt-1 text-xs text-[var(--egvox-text-muted)]">{id ? 'Tugas dari Work Order annotator yang sudah didanai. Pekerjaan anotasi dioptimalkan untuk desktop/tablet.' : 'Tasks from funded annotator Work Orders. Annotation work is optimized for desktop/tablet.'}</p>
    <Notice error={error} />{items === null ? (!error && <LoadingBlock />) : <div className="mt-2 divide-y divide-[var(--egvox-border-default)]">{items.map((t) => <div key={t.id} className="flex flex-wrap items-center justify-between gap-2 py-2 text-sm">
      <span><span className="font-semibold">{t.project_title}</span><span className="block text-xs text-[var(--egvox-text-muted)]">{t.media_title || '—'} · {clock(t.start_ms)}–{clock(t.end_ms)} · {t.role === 'annotator' ? (id ? 'annotator' : 'annotator') : 'reviewer'} · {id ? 'revisi' : 'revisions'} {t.revision_count}/{t.revision_limit}{t.due_at ? ' · ' + new Date(t.due_at).toLocaleDateString() : ''}</span>
        {t.payment_status && <span className="block text-xs">{t.payment_status}{t.net_minor ? ' · ' + formatMinor(t.net_minor, t.currency || 'USD', locale) + ' net' : ''}</span>}</span>
      <span className="flex items-center gap-2"><StatusPill value={t.status} /><Link href={'/annotation/tasks/' + t.id} className={secondaryBtn}>{id ? 'Buka workspace' : 'Open workspace'}</Link></span></div>)}
      {!items.length && <p className="py-3 text-sm text-[var(--egvox-text-muted)]">{id ? 'Belum ada tugas anotasi.' : 'No annotation tasks yet.'}</p>}</div>}</section>;
};

// ------------------------------------------------------------------------------------------------ vendor console
type ProjRow = { id: string; project_id: string; project_title: string; title: string; service_type: string; status: string; tasks: number; finalized: number; in_review: number };
type ProjDetail = { id: string; title: string; status: string; service_type: string; schema_name: string; schema: { version: number; definition: SchemaDef }; can_manage: boolean;
  tasks: { id: string; status: string; media_title: string | null; start_ms: number; end_ms: number; annotator_work_order_id: string | null; reviewer_type: string | null; payment_status: string | null; revision_count: number; revision_limit: number }[];
  eligible_media: { version_id: string; title: string; version: number; duration_ms: number | null; work_order_code: string }[];
  annotator_work_orders: { id: string; code: string; public_handle: string | null; milestones: { sequence: number; title: string }[] }[];
  qa_work_orders: { id: string; code: string; public_handle: string | null }[]; exports: { id: string; format: string; task_count: number; item_count: number; content_sha256: string; created_at: string }[];
  summary: Record<string, number> };

const SchemaBuilder: React.FC<{ projectId: string; types: ServiceType[]; onDone: () => void }> = ({ projectId, types, onDone }) => {
  const { locale } = useAppState(); const id = locale === 'id';
  const active = types.filter((t) => t.active);
  const [form, setForm] = useState({ name: '', service_type: '', allow_tracks: false, min_items: 1, coverage: '' as '' | 'range' | 'per_hand' });
  const [labels, setLabels] = useState<Label[]>([{ key: '', name_en: '', name_id: '' }]); const [attrs, setAttrs] = useState<{ key: string; type: Attr['type']; options: string; required: boolean }[]>([]);
  const [error, setError] = useState('');
  const geometry = types.find((t) => t.code === form.service_type)?.geometry;
  const coverage = geometry === 'segment' ? form.coverage : '';
  return <form className="grid gap-2 rounded-xl border border-[var(--egvox-border-default)] p-3" onSubmit={async (e) => { e.preventDefault(); setError('');
    const own = labels.filter((l) => l.key); const ownAttrs = attrs.filter((a) => a.key && !(coverage === 'per_hand' && a.key === 'hand'));
    try { await post('/vendor/projects/' + projectId + '/annotation-schemas', { name: form.name, service_type: form.service_type, definition: {
      ...(coverage ? { coverage } : {}), labels: coverage ? [...own, ...COVERAGE_LABELS.filter((c) => !own.some((l) => l.key === c.key))] : own,
      attributes: [...(coverage === 'per_hand' ? [{ key: 'hand', type: 'enum' as const, options: 'left,right,both', required: true }] : []), ...ownAttrs].map((a) => ({ key: a.key, type: a.type, options: a.type === 'enum' ? a.options.split(',').map((x) => x.trim()).filter(Boolean) : [], required: a.required })),
      allow_tracks: form.allow_tracks, min_items: form.min_items } }); onDone(); } catch (err) { setError(errorText(err, (id?'Tidak dapat menerbitkan skema':'Unable to publish schema'))); } }}>
    <h3 className="text-sm font-semibold">{id ? 'Pembuat skema anotasi' : 'Annotation schema builder'}</h3><Notice error={error} />
    <div className="grid gap-2 md:grid-cols-3"><input required minLength={3} placeholder={id ? 'Nama skema' : 'Schema name'} value={form.name} onChange={(e) => setForm({ ...form, name: e.target.value })} className={input} />
      <select required value={form.service_type} onChange={(e) => setForm({ ...form, service_type: e.target.value })} className={input}><option value="">{id ? 'Jenis layanan' : 'Service type'}</option>{active.map((t) => <option key={t.code} value={t.code}>{id ? t.label_id : t.label_en}</option>)}</select>
      <label className="flex items-center gap-2 text-xs">{id ? 'Minimal item' : 'Minimum items'}<input type="number" min={1} max={5000} value={form.min_items} onChange={(e) => setForm({ ...form, min_items: Number(e.target.value) || 1 })} className={input + ' mt-0 w-20'} /></label></div>
    {geometry === 'segment' && <label className="grid gap-1 text-xs">{id ? 'Cakupan waktu' : 'Time coverage'}<select value={form.coverage} onChange={(e) => setForm({ ...form, coverage: e.target.value as typeof form.coverage })} className={input}>
      <option value="">{id ? 'Hanya aksi yang ditandai' : 'Only the marked actions'}</option><option value="range">{id ? 'Setiap saat harus dijelaskan' : 'Every moment must be explained'}</option>
      <option value="per_hand">{id ? 'Setiap saat harus dijelaskan, per tangan' : 'Every moment must be explained, per hand'}</option></select>
      {coverage && <span className="text-[var(--egvox-text-muted)]">{id ? 'Label untuk tanpa gerakan, tidak bisa diamati, dan gerakan lain ditambahkan otomatis.' : 'Labels for no movement, not observable and other movement are added automatically.'}</span>}</label>}
    {geometry === 'bbox' && <label className="flex items-center gap-2 text-xs"><input type="checkbox" checked={form.allow_tracks} onChange={(e) => setForm({ ...form, allow_tracks: e.target.checked })} />{id ? 'Identitas track objek (pelacakan)' : 'Object track identities (tracking)'}</label>}
    {geometry !== 'caption' && <fieldset className="text-xs"><legend className="font-semibold">{id ? 'Label' : 'Labels'}</legend>{labels.map((l, i) => <div key={i} className="mt-1 grid gap-1 md:grid-cols-3">
      <input placeholder={id?'kunci (snake_case)':'key (snake_case)'} pattern="[a-z0-9_]{1,60}" value={l.key} onChange={(e) => setLabels(labels.map((x, j) => j === i ? { ...x, key: e.target.value } : x))} className={input + ' mt-0'} />
      <input placeholder={id ? 'Nama (EN)' : 'Name (EN)'} value={l.name_en} onChange={(e) => setLabels(labels.map((x, j) => j === i ? { ...x, name_en: e.target.value } : x))} className={input + ' mt-0'} />
      <input placeholder={id ? 'Nama (ID)' : 'Name (ID)'} value={l.name_id} onChange={(e) => setLabels(labels.map((x, j) => j === i ? { ...x, name_id: e.target.value } : x))} className={input + ' mt-0'} /></div>)}
      <button type="button" className={secondaryBtn + ' mt-1'} onClick={() => setLabels([...labels, { key: '', name_en: '', name_id: '' }])}>{id ? '+ Label' : '+ Label'}</button></fieldset>}
    <fieldset className="text-xs"><legend className="font-semibold">{id ? 'Atribut' : 'Attributes'}</legend>{attrs.map((a, i) => <div key={i} className="mt-1 grid gap-1 md:grid-cols-4">
      <input placeholder="key" pattern="[a-z0-9_]{1,60}" value={a.key} onChange={(e) => setAttrs(attrs.map((x, j) => j === i ? { ...x, key: e.target.value } : x))} className={input + ' mt-0'} />
      <select value={a.type} onChange={(e) => setAttrs(attrs.map((x, j) => j === i ? { ...x, type: e.target.value as Attr['type'] } : x))} className={input + ' mt-0'}>{['enum', 'text', 'number', 'boolean'].map((k) => <option key={k}>{k}</option>)}</select>
      <input placeholder={id ? 'opsi, dipisah koma' : 'options, comma separated'} disabled={a.type !== 'enum'} value={a.options} onChange={(e) => setAttrs(attrs.map((x, j) => j === i ? { ...x, options: e.target.value } : x))} className={input + ' mt-0'} />
      <label className="flex items-center gap-1"><input type="checkbox" checked={a.required} onChange={(e) => setAttrs(attrs.map((x, j) => j === i ? { ...x, required: e.target.checked } : x))} />{id ? 'wajib' : 'required'}</label></div>)}
      <button type="button" className={secondaryBtn + ' mt-1'} onClick={() => setAttrs([...attrs, { key: '', type: 'enum', options: '', required: false }])}>{id ? '+ Atribut' : '+ Attribute'}</button></fieldset>
    <div><button className={primaryBtn}>{id ? 'Terbitkan skema v1' : 'Publish schema v1'}</button></div></form>;
};

export const VendorAnnotationView: React.FC = () => {
  const { locale } = useAppState(); const id = locale === 'id'; const { items: types } = useServiceTypes();
  const [org, setOrg] = useState<{ id: string } | null>(null); const [rows, setRows] = useState<ProjRow[] | null>(null); const [projects, setProjects] = useState<{ id: string; title: string }[]>([]);
  const [listing, setListing] = useState(''); const [schemas, setSchemas] = useState<{ id: string; name: string; service_type: string; current_version: number }[]>([]);
  const [newProj, setNewProj] = useState({ title: '', schema_id: '', instructions: '', revision_limit: 1, review_sla_hours: 48 }); const [builder, setBuilder] = useState(false);
  const [open, setOpen] = useState(''); const [detail, setDetail] = useState<ProjDetail | null>(null); const [sel, setSel] = useState<string[]>([]); const [media, setMedia] = useState<string[]>([]);
  const [segment, setSegment] = useState(''); const [assign, setAssign] = useState({ wo: '', milestone: 1 }); const [qaWo, setQaWo] = useState('');
  const [error, setError] = useState(''); const [notice, setNotice] = useState(''); const [queue, setQueue] = useState<{ id: string; project_title: string; media_title: string | null; status: string; overdue: boolean }[]>([]);
  const loadRows = useCallback(async (orgId: string) => { const r = await egvoxApi<{ items: ProjRow[]; projects: { id: string; title: string }[] }>('/vendor/organizations/' + orgId + '/annotation-projects');
    const q = await egvoxApi<{ items: { id: string; project_title: string; media_title: string | null; status: string; overdue: boolean }[] }>('/annotation/review-queue?scope=mine'); return { r, q: q.items || [] }; }, []);
  useEffect(() => { let active = true; void (async () => { try { const v = await activeVendorOrg(); if (!active) return; if (!v) { setRows([]); return; } setOrg(v); const d = await loadRows(v.id);
    if (active) { setRows(d.r.items || []); setProjects(d.r.projects || []); setListing(d.r.projects?.[0]?.id || ''); setQueue(d.q); } } catch (e) { if (active) setError(errorText(e, (id?'Tidak dapat memuat anotasi':'Unable to load annotation'))); } })(); return () => { active = false; }; }, [id, loadRows]);
  const loadSchemas = useCallback(async (pid: string) => (await egvoxApi<{ items: { id: string; name: string; service_type: string; current_version: number }[] }>('/vendor/projects/' + pid + '/annotation-schemas')).items || [], []);
  useEffect(() => { if (!listing) return; let active = true; void loadSchemas(listing).then((s) => { if (active) setSchemas(s); }).catch(() => undefined); return () => { active = false; }; }, [listing, loadSchemas]);
  const loadDetail = useCallback(async (pid: string) => setDetail(await egvoxApi<ProjDetail>('/annotation/projects/' + pid)), []);
  const act = async (fn: () => Promise<unknown>, ok: string) => { setError(''); setNotice(''); try { await fn(); setNotice(ok); if (org) { const d = await loadRows(org.id); setRows(d.r.items || []); setQueue(d.q); } if (open) await loadDetail(open); } catch (e) { setError(errorText(e, (id?'Aksi gagal':'Action failed'))); } };
  if (rows === null && !error) return <LoadingBlock />;
  const tasksReady = detail?.tasks.filter((t) => t.status === 'ready') || [];
  return <div className="space-y-5">
    <section className={card}><h2 className="font-bold">{id ? 'Anotasi (opsional)' : 'Annotation (optional)'}</h2>
      <p className="mt-1 text-xs text-[var(--egvox-text-muted)]">{id ? 'Pesan anotasi atas video yang sudah diterima QA. Rekrut annotator lewat penawaran privat; tugas hanya dapat diberikan ke Work Order annotator yang sudah didanai. Reviewer harus independen dari annotator.' : 'Order annotation on QA-accepted video. Recruit annotators through private offers; tasks can only be assigned to funded annotator Work Orders. Reviewers must be independent of the annotator.'}</p>
      <Notice error={error} notice={notice} />
      <label className="mt-3 block text-xs font-semibold">{id ? 'Proyek' : 'Project'}<select value={listing} onChange={(e) => setListing(e.target.value)} className={input}>{projects.map((p) => <option key={p.id} value={p.id}>{p.title}</option>)}</select></label>
      {listing && <div className="mt-3 space-y-3">
        <div className="flex flex-wrap items-center gap-2 text-xs">{schemas.map((s) => <span key={s.id} className="rounded-lg border px-2 py-1">{s.name} · {s.service_type} · v{s.current_version}</span>)}
          <button type="button" className={secondaryBtn} onClick={() => setBuilder(!builder)}>{builder ? (id ? 'Tutup pembuat skema' : 'Close schema builder') : (id ? '+ Skema baru' : '+ New schema')}</button></div>
        {builder && <SchemaBuilder projectId={listing} types={types} onDone={() => { setBuilder(false); setNotice(id ? 'Skema diterbitkan.' : 'Schema published.'); void loadSchemas(listing).then(setSchemas); }} />}
        {schemas.length > 0 && <form className="grid gap-2 md:grid-cols-5" onSubmit={(e) => { e.preventDefault(); void act(() => post('/vendor/projects/' + listing + '/annotation-projects', newProj), id ? 'Proyek anotasi dibuat.' : 'Annotation project created.'); }}>
          <input required minLength={3} placeholder={id ? 'Judul proyek anotasi' : 'Annotation project title'} value={newProj.title} onChange={(e) => setNewProj({ ...newProj, title: e.target.value })} className={input} />
          <select required value={newProj.schema_id} onChange={(e) => setNewProj({ ...newProj, schema_id: e.target.value })} className={input}><option value="">{id ? 'Skema' : 'Schema'}</option>{schemas.map((s) => <option key={s.id} value={s.id}>{s.name} v{s.current_version}</option>)}</select>
          <label className="text-xs">{id ? 'Batas revisi' : 'Revision limit'}<input type="number" min={0} max={10} value={newProj.revision_limit} onChange={(e) => setNewProj({ ...newProj, revision_limit: Number(e.target.value) })} className={input} /></label>
          <label className="text-xs">{id ? 'SLA review (jam)' : 'Review SLA (hours)'}<input type="number" min={1} max={720} value={newProj.review_sla_hours} onChange={(e) => setNewProj({ ...newProj, review_sla_hours: Number(e.target.value) })} className={input} /></label>
          <div className="flex items-end"><button className={primaryBtn}>{id ? 'Buat proyek' : 'Create project'}</button></div>
          <textarea placeholder={id ? 'Instruksi/SOP anotasi' : 'Annotation instructions/SOP'} maxLength={20000} value={newProj.instructions} onChange={(e) => setNewProj({ ...newProj, instructions: e.target.value })} className={input + ' md:col-span-5'} /></form>}
      </div>}</section>
    <section className={card}><h3 className="text-sm font-semibold">{id ? 'Proyek anotasi' : 'Annotation projects'}</h3>
      <div className="mt-2 divide-y divide-[var(--egvox-border-default)]">{(rows || []).map((p) => <div key={p.id} className="flex flex-wrap items-center justify-between gap-2 py-2 text-sm">
        <span><span className="font-semibold">{p.title}</span><span className="block text-xs text-[var(--egvox-text-muted)]">{p.project_title} · {p.service_type} · {p.tasks} {id ? 'tugas' : 'tasks'} · {p.finalized} {id ? 'selesai' : 'finalized'} · {p.in_review} {id ? 'dalam review' : 'in review'}</span></span>
        <span className="flex items-center gap-2"><StatusPill value={p.status} /><button type="button" className={secondaryBtn} onClick={() => { const next = open === p.id ? '' : p.id; setOpen(next); setDetail(null); setSel([]); setMedia([]); if (next) void loadDetail(next).catch((e) => setError(errorText(e, (id?'Tidak dapat memuat project':'Unable to load project')))); }}>{id ? 'Kelola' : 'Manage'}</button></span></div>)}
        {!rows?.length && <p className="py-3 text-sm text-[var(--egvox-text-muted)]">{id ? 'Belum ada proyek anotasi.' : 'No annotation projects yet.'}</p>}</div></section>
    {open && (detail ? <section className={card + ' space-y-4'}>
      <div className="flex flex-wrap items-center justify-between gap-2"><h3 className="font-bold">{detail.title} · {detail.schema_name} v{detail.schema.version}</h3>
        <span className="flex flex-wrap gap-2">{(['csv', 'jsonl', 'json'] as const).map((f) => <button key={f} type="button" className={secondaryBtn} onClick={() => void act(async () => { await downloadExport(detail.id, f); }, id ? 'Ekspor diunduh.' : 'Export downloaded.')}>{id ? 'Ekspor' : 'Export'} {f.toUpperCase()}</button>)}</span></div>
      <p className="text-xs text-[var(--egvox-text-muted)]">{Object.entries(detail.summary).map(([k, v]) => `${k.replace('_', ' ')} ${v}`).join(' · ')}</p>
      {detail.can_manage && <form className="grid gap-2 rounded-xl border border-[var(--egvox-border-default)] p-3" onSubmit={(e) => { e.preventDefault(); void act(() => post('/annotation/projects/' + detail.id + '/tasks', { media_version_ids: media, segment_seconds: segment ? Number(segment) : null }), id ? 'Tugas dibuat.' : 'Tasks created.'); }}>
        <h4 className="text-sm font-semibold">{id ? 'Segmentasi tugas dari media yang diterima QA' : 'Segment tasks from QA-accepted media'}</h4>
        <div className="max-h-40 overflow-auto text-xs">{detail.eligible_media.map((m) => <label key={m.version_id} className="flex items-center gap-2"><input type="checkbox" checked={media.includes(m.version_id)} onChange={(e) => setMedia(e.target.checked ? [...media, m.version_id] : media.filter((x) => x !== m.version_id))} />{m.title} v{m.version} · {m.duration_ms ? Math.round(m.duration_ms / 1000) + ' s' : '—'} · {m.work_order_code}</label>)}
          {!detail.eligible_media.length && <p className="text-[var(--egvox-text-muted)]">{id ? 'Belum ada media yang diterima QA.' : 'No QA-accepted media yet.'}</p>}</div>
        <div className="flex flex-wrap items-end gap-2"><label className="text-xs">{id ? 'Durasi segmen (detik, kosong = seluruh klip)' : 'Segment length (seconds, empty = whole clip)'}<input type="number" min={5} max={3600} value={segment} onChange={(e) => setSegment(e.target.value)} className={input + ' w-40'} /></label>
          <button className={primaryBtn} disabled={!media.length}>{id ? 'Buat tugas' : 'Create tasks'}</button></div></form>}
      {detail.can_manage && tasksReady.length > 0 && <form className="grid gap-2 md:grid-cols-4" onSubmit={(e) => { e.preventDefault(); void act(() => post('/annotation/projects/' + detail.id + '/assign', { task_ids: sel.length ? sel : tasksReady.map((t) => t.id), annotator_work_order_id: assign.wo, milestone_sequence: assign.milestone }), id ? 'Tugas ditugaskan.' : 'Tasks assigned.'); }}>
        <label className="text-xs font-semibold md:col-span-2">{id ? 'Work Order annotator (didanai)' : 'Annotator Work Order (funded)'}<select required value={assign.wo} onChange={(e) => setAssign({ ...assign, wo: e.target.value })} className={input}><option value="">—</option>{detail.annotator_work_orders.map((w) => <option key={w.id} value={w.id}>{w.code}{w.public_handle ? ' · ' + w.public_handle : ''}</option>)}</select></label>
        <label className="text-xs font-semibold">Milestone<select value={assign.milestone} onChange={(e) => setAssign({ ...assign, milestone: Number(e.target.value) })} className={input}>{(detail.annotator_work_orders.find((w) => w.id === assign.wo)?.milestones || [{ sequence: 1, title: '' }]).map((m) => <option key={m.sequence} value={m.sequence}>{m.sequence}. {m.title}</option>)}</select></label>
        <div className="flex items-end"><button className={secondaryBtn}>{sel.length ? (id ? `Tugaskan ${sel.length} terpilih` : `Assign ${sel.length} selected`) : (id ? `Tugaskan semua siap (${tasksReady.length})` : `Assign all ready (${tasksReady.length})`)}</button></div></form>}
      {detail.can_manage && <div className="flex flex-wrap items-end gap-2 text-xs">
        <button type="button" className={secondaryBtn} onClick={() => void act(() => post('/annotation/projects/' + detail.id + '/reviewer', { task_ids: (sel.length ? sel : detail.tasks.filter((t) => !t.reviewer_type).map((t) => t.id)), reviewer_type: 'vendor_reviewer' }), id ? 'Anda menjadi reviewer.' : 'You are now the reviewer.')}>{id ? 'Saya sebagai reviewer' : 'Review myself'}</button>
        {detail.qa_work_orders.length > 0 && <><select value={qaWo} onChange={(e) => setQaWo(e.target.value)} className={input + ' mt-0 w-56'}><option value="">{id ? 'Work Order QA Specialist' : 'QA Specialist Work Order'}</option>{detail.qa_work_orders.map((w) => <option key={w.id} value={w.id}>{w.code}{w.public_handle ? ' · ' + w.public_handle : ''}</option>)}</select>
          <button type="button" className={secondaryBtn} disabled={!qaWo} onClick={() => void act(() => post('/annotation/projects/' + detail.id + '/reviewer', { task_ids: (sel.length ? sel : detail.tasks.filter((t) => !t.reviewer_type).map((t) => t.id)), reviewer_type: 'qa_specialist', qa_work_order_id: qaWo }), id ? 'QA Specialist ditugaskan.' : 'QA Specialist assigned.')}>{id ? 'Tugaskan QA Specialist' : 'Assign QA Specialist'}</button></>}</div>}
      <div className="max-h-96 overflow-auto"><table className="w-full text-left text-xs"><thead><tr className="text-[var(--egvox-text-muted)]"><th className="py-1" /><th>{id ? 'Media' : 'Media'}</th><th>{id ? 'Rentang' : 'Range'}</th><th>Status</th><th>{id ? 'Reviewer' : 'Reviewer'}</th><th>{id ? 'Pembayaran' : 'Payment'}</th><th /></tr></thead>
        <tbody>{detail.tasks.map((t) => <tr key={t.id} className="border-t border-[var(--egvox-border-default)]"><td className="py-1"><input type="checkbox" aria-label={id ? 'Pilih tugas' : 'Select task'} checked={sel.includes(t.id)} onChange={(e) => setSel(e.target.checked ? [...sel, t.id] : sel.filter((x) => x !== t.id))} /></td>
          <td>{t.media_title || '—'}</td><td className="font-mono">{clock(t.start_ms)}–{clock(t.end_ms)}</td><td><StatusPill value={t.status} /></td><td>{t.reviewer_type?.replace('_', ' ') || '—'}</td><td>{t.payment_status || '—'}</td>
          <td><Link href={'/annotation/tasks/' + t.id} className="font-semibold text-[#027F86]">{id ? 'Buka' : 'Open'}</Link></td></tr>)}</tbody></table>
        {!detail.tasks.length && <p className="py-2 text-xs text-[var(--egvox-text-muted)]">{id ? 'Belum ada tugas.' : 'No tasks yet.'}</p>}</div>
      {detail.exports.length > 0 && <ul className="text-xs">{detail.exports.map((x) => <li key={x.id}>{new Date(x.created_at).toLocaleString()} · {x.format} · {x.task_count} {id ? 'tugas' : 'tasks'} · {x.item_count} item · <span className="font-mono">{x.content_sha256.slice(0, 12)}…</span></li>)}</ul>}
    </section> : <LoadingBlock />)}
    <section className={card}><h3 className="text-sm font-semibold">{id ? 'Antrean review saya' : 'My review queue'}</h3>
      <div className="mt-2 divide-y divide-[var(--egvox-border-default)]">{queue.map((q) => <div key={q.id} className="flex items-center justify-between gap-2 py-2 text-sm"><span>{q.project_title} · {q.media_title || '—'}{q.overdue ? <span className="ml-2 text-xs font-semibold text-red-700">{id ? 'Lewat SLA' : 'Overdue'}</span> : null}</span>
        <span className="flex items-center gap-2"><StatusPill value={q.status} /><Link href={'/annotation/tasks/' + q.id} className={secondaryBtn}>{id ? 'Review' : 'Review'}</Link></span></div>)}
        {!queue.length && <p className="py-2 text-xs text-[var(--egvox-text-muted)]">{id ? 'Tidak ada tugas untuk direview.' : 'Nothing to review.'}</p>}</div></section>
  </div>;
};

// ---------------------------------------------------------------------------------------------- operations
export const AdminAnnotationView: React.FC = () => {
  const { locale } = useAppState(); const id = locale === 'id';
  const [types, setTypes] = useState<ServiceType[]>([]); const [overview, setOverview] = useState<Record<string, number> | null>(null);
  const [queue, setQueue] = useState<{ id: string; project_title: string; media_title: string | null; status: string; reviewer_type: string | null; overdue: boolean }[]>([]); const [error, setError] = useState(''); const [notice, setNotice] = useState('');
  const fetchAll = useCallback(async () => { const [t, o, q] = await Promise.all([egvoxApi<{ items: ServiceType[] }>('/annotation/service-types'), egvoxApi<Record<string, number>>('/admin/annotation/overview'),
    egvoxApi<{ items: { id: string; project_title: string; media_title: string | null; status: string; reviewer_type: string | null; overdue: boolean }[] }>('/annotation/review-queue?scope=platform')]); return { t: t.items || [], o, q: q.items || [] }; }, []);
  useEffect(() => { let active = true; void fetchAll().then((d) => { if (active) { setTypes(d.t); setOverview(d.o); setQueue(d.q); } }).catch((e) => { if (active) setError(errorText(e, (id?'Tidak dapat memuat operasi anotasi':'Unable to load annotation operations'))); }); return () => { active = false; }; }, [id, fetchAll]);
  const act = async (fn: () => Promise<unknown>, ok: string) => { setError(''); setNotice(''); try { await fn(); setNotice(ok); const d = await fetchAll(); setTypes(d.t); setOverview(d.o); setQueue(d.q); } catch (e) { setError(errorText(e, (id?'Aksi gagal':'Action failed'))); } };
  return <div className="space-y-5">
    <section className={card}><h1 className="text-xl font-bold">{id ? 'Operasi anotasi' : 'Annotation operations'}</h1>
      {overview && <div className="mt-3 grid gap-3 sm:grid-cols-4">{Object.entries(overview).map(([k, v]) => <div key={k} className="rounded-xl border border-[var(--egvox-border-default)] p-3"><p className="text-[11px] text-[var(--egvox-text-muted)]">{k.replaceAll('_', ' ')}</p><p className="text-lg font-bold tabular-nums">{v}</p></div>)}</div>}</section>
    <Notice error={error} notice={notice} />
    <section className={card}><h2 className="font-bold">{id ? 'Jenis layanan anotasi' : 'Annotation service types'}</h2>
      <p className="mt-1 text-xs text-[var(--egvox-text-muted)]">{id ? 'Aktifkan hanya jenis yang memiliki skema, alat, dan kompetensi reviewer (PRD §8.1). Pose belum memiliki alat keypoint.' : 'Activate only types with schema, tools and reviewer competence (PRD §8.1). Pose has no keypoint tool yet.'}</p>
      <div className="mt-2 divide-y divide-[var(--egvox-border-default)]">{types.map((t) => <div key={t.code} className="flex items-center justify-between gap-2 py-1.5 text-sm"><span>{id ? t.label_id : t.label_en} <span className="text-xs text-[var(--egvox-text-muted)]">· {t.geometry}</span></span>
        <span className="flex items-center gap-2"><StatusPill value={t.active ? 'active' : 'inactive'} /><button type="button" className={secondaryBtn} disabled={['keypoint', 'review'].includes(t.geometry)}
          onClick={() => void act(() => egvoxApi('/admin/annotation/service-types/' + t.code, { method: 'PATCH', body: JSON.stringify({ active: !t.active }) }), id ? 'Jenis layanan diperbarui.' : 'Service type updated.')}>{t.active ? (id ? 'Nonaktifkan' : 'Deactivate') : (id ? 'Aktifkan' : 'Activate')}</button></span></div>)}</div></section>
    <section className={card}><h2 className="font-bold">{id ? 'Tugas menunggu review' : 'Tasks awaiting review'}</h2>
      <div className="mt-2 divide-y divide-[var(--egvox-border-default)]">{queue.map((q) => <div key={q.id} className="flex items-center justify-between gap-2 py-2 text-sm"><span>{q.project_title} · {q.media_title || '—'} · {q.reviewer_type?.replace('_', ' ') || (id ? 'belum ada reviewer' : 'no reviewer')}{q.overdue ? <span className="ml-2 text-xs font-semibold text-red-700">{id ? 'Lewat SLA' : 'Overdue'}</span> : null}</span><StatusPill value={q.status} /></div>)}
        {!queue.length && <p className="py-2 text-xs text-[var(--egvox-text-muted)]">{id ? 'Tidak ada tugas dalam review.' : 'No tasks in review.'}</p>}</div></section>
  </div>;
};
