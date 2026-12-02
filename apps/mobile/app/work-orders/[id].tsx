import { useCallback, useEffect, useState } from 'react';
import { Stack, useLocalSearchParams } from 'expo-router';
import { Linking, View } from 'react-native';
import { statusLabel } from '../../../../packages/i18n/status-labels';
import { useI18n } from '../../src/i18n';
import { useApi } from '../../src/api';
import { Body, Button, Card, H2, Loading, Notice, Pill, Screen, formatMinor } from '../../src/ui';
import { MediaUploader } from '../../src/MediaUploader';

type Detail = { id: string; code: string; status: string; project_title: string; vendor_name: string; viewer_role: string; funding_notice: string; current_terms_version: number;
  milestones: { id: string; sequence: number; title: string; due_at: string | null; amount_minor: number; currency: string }[];
  change_requests: { id: string; requested_role: string; change_type: string; reason: string; status: string }[] };

type CaptureState = { viewer_role: string; acknowledged: boolean; statement: string | null; binding: { binding_version: number; spec_title: string; spec_version: number; sop_version: number | null; sop_title: string | null; sop_body: string | null; fields: Record<string, { requirement: string; value: unknown }> } | null;
  sessions: { id: string; title: string; status: string; media_count: number }[] };
type QaState = { viewer_role: string; work_order: { currency: string }; terms: { revision_limit: number; unit_basis: string };
  totals: { accepted_units_milli: number; released_net_minor: number };
  reviews: { id: string; milestone_sequence: number; status: string; overdue: boolean; items: number; accepted: number; rework: number; rejected: number; pending: number }[];
  acceptance_records: { id: string; kind: string; direction: string; gross_minor: number; net_minor: number; currency: string; payment_status: string; payment_status_reason: string | null }[];
  disputes: { id: string; category: string; opener_role: string; status: string; decision_outcome: string | null; appeal_count: number }[] };
type MediaRegistry = { items: { id: string; title: string; versions: { id: string; version: number; size_bytes: number; status: string; status_reason: string | null }[] }[] };

export default function WorkOrderDetail() {
  const { id } = useLocalSearchParams<{ id: string }>();
  const api = useApi(); const { t, webUrl, locale } = useI18n();
  const [w, setW] = useState<Detail | null>(null); const [error, setError] = useState(''); const [media, setMedia] = useState<MediaRegistry | null>(null); const [capture, setCapture] = useState<CaptureState | null>(null); const [notice, setNotice] = useState(''); const [qa, setQa] = useState<QaState | null>(null);
  const load = useCallback(async () => { try { setW(await api<Detail>('/work-orders/' + id)); setMedia(await api<MediaRegistry>('/work-orders/' + id + '/media').catch(() => null)); setCapture(await api<CaptureState>('/work-orders/' + id + '/capture').catch(() => null)); setQa(await api<QaState>('/work-orders/' + id + '/qa').catch(() => null)); } catch (e) { setError(e instanceof Error ? e.message : t('Work Order not found', 'Work Order tidak ditemukan')); } }, [api, id, t]);
  useEffect(() => { void load(); }, [load]);
  const decide = async (changeId: string, decision: string) => { try { await api('/change-requests/' + changeId + '/decide', { method: 'POST', body: { decision, reason: '' }, idempotent: true }); await load(); } catch (e) { setError(e instanceof Error ? e.message : t('Decision failed', 'Keputusan gagal')); } };
  if (!w) return <Screen><Notice error={error} />{!error && <Loading />}</Screen>;
  return <Screen title={w.code} subtitle={`${w.project_title} · ${w.vendor_name}`}>
    <Stack.Screen options={{ title: 'Work Order' }} /><Pill value={w.status} /><View style={{ height: 12 }} />
    <Notice error={error} /><Notice error={w.status === 'funding_confirmed' || w.status === 'active' ? undefined : t('Funding is not confirmed. Work must not start on unfunded milestones.', 'Pendanaan belum dikonfirmasi. Pekerjaan tidak boleh dimulai pada milestone yang belum didanai.')} notice={w.status === 'funding_confirmed' || w.status === 'active' ? t('Funded from provider-settled Recruitment Balance committed to this Work Order.', 'Didanai dari Recruitment Balance yang sudah settle dan dikomit ke Work Order ini.') : undefined} />
    <Card><H2>Milestone · {t('terms', 'ketentuan')} v{w.current_terms_version}</H2>{w.milestones.map((m) => <View key={m.id} style={{ flexDirection: 'row', justifyContent: 'space-between' }}><Body>{m.sequence}. {m.title}</Body><Body>{formatMinor(m.amount_minor, m.currency)}</Body></View>)}</Card>
    <Card><H2>Change Requests</H2>{w.change_requests.length === 0 ? <Body muted>{t('None. Propose changes in the Web PWA.', 'Tidak ada. Ajukan perubahan di Web PWA.')}</Body> : w.change_requests.map((c) => <View key={c.id} style={{ marginBottom: 8 }}><Pill value={c.status} /><Body>{c.change_type} · {c.requested_role}: {c.reason}</Body>
      {c.status === 'proposed' && c.requested_role !== w.viewer_role ? <View style={{ flexDirection: 'row', gap: 8 }}><View style={{ flex: 1 }}><Button label={t('Accept', 'Setujui')} onPress={() => void decide(c.id, 'accept')} /></View><View style={{ flex: 1 }}><Button variant="secondary" label={t('Reject', 'Tolak')} onPress={() => void decide(c.id, 'reject')} /></View></View> : null}</View>)}</Card>
    <Card><H2>{t('Capture specification', 'Spesifikasi capture')}</H2>
      {capture === null ? <Body muted>{t('Capture specification is unavailable.', 'Spesifikasi capture tidak tersedia.')}</Body> : !capture.binding ? <Body muted>{t('No capture specification is bound yet. Capture and upload open once it is bound and acknowledged.', 'Belum ada spesifikasi capture yang terikat. Capture dan unggah dibuka setelah spesifikasi diikat dan diakui.')}</Body> : <>
        <Body>{capture.binding.spec_title} · v{capture.binding.spec_version}{capture.binding.sop_version ? ` · SOP v${capture.binding.sop_version}` : ''}</Body>
        {Object.entries(capture.binding.fields).filter(([, f]) => f.requirement !== 'not_applicable').map(([k, f]) => <View key={k} style={{ flexDirection: 'row', justifyContent: 'space-between' }}><Body muted>{k.replace(/_/g, ' ')} ({statusLabel(f.requirement, locale)})</Body><Body muted>{Array.isArray(f.value) ? f.value.join(', ') : f.value === null ? '—' : String(f.value)}</Body></View>)}
        {capture.binding.sop_body ? <View style={{ marginTop: 8 }}><Body>{capture.binding.sop_title}</Body><Body muted>{capture.binding.sop_body}</Body></View> : null}
        {capture.viewer_role === 'contributor' && !capture.acknowledged && capture.statement ? <View style={{ marginTop: 8 }}><Body muted>{capture.statement}</Body>
          <Button label={t('I acknowledge this version', 'Saya mengakui versi ini')} onPress={async () => { try { await api('/work-orders/' + id + '/capture-acknowledgement', { method: 'POST', body: { binding_version: capture.binding?.binding_version, accept_statement: true } }); setNotice(t('Specification acknowledged.', 'Spesifikasi diakui.')); await load(); } catch (e) { setError(e instanceof Error ? e.message : t('Acknowledgement failed', 'Pengakuan gagal')); } }} /></View>
          : <Pill value={capture.acknowledged ? 'acknowledged' : 'awaiting acknowledgement'} />}
        {capture.sessions.map((s) => <View key={s.id} style={{ flexDirection: 'row', justifyContent: 'space-between', alignItems: 'center', marginTop: 6 }}><Body muted>{s.title} · {s.media_count} file</Body><Pill value={s.status} /></View>)}
      </>}
      {notice ? <Notice notice={notice} /> : null}</Card>
    <Card><H2>{t('Private media', 'Media privat')}</H2><Body muted>{t('Raw video is stored privately, verified (SHA-256), scanned, then reviewed. Never share it outside EgvoX.', 'Video mentah disimpan secara privat, diverifikasi (SHA-256), dipindai, lalu direview. Jangan bagikan di luar EgvoX.')}</Body>
      {w.viewer_role === 'freelancer' ? (w.status === 'funding_confirmed' || w.status === 'active') && capture?.acknowledged
        ? <><MediaUploader workOrderId={id} onDone={() => void load()} />
          {(media?.items || []).filter((f) => f.versions[0]?.status === 'rework_required').map((f) => <MediaUploader key={f.id} workOrderId={id} replaceFor={{ id: f.id, title: f.title }} onDone={() => void load()} />)}</>
        : <Body muted>{t('Upload opens once funding is confirmed and you have acknowledged the capture specification.', 'Unggah dibuka setelah pendanaan dikonfirmasi dan Anda mengakui spesifikasi capture.')}</Body> : null}
      {media === null ? <Body muted>{t('Media status is unavailable.', 'Status media tidak tersedia.')}</Body> : media.items.length === 0 ? <Body muted>{t('No files yet.', 'Belum ada file.')}</Body> : media.items.map((f) => <View key={f.id} style={{ marginTop: 8 }}>
        <Body>{f.title}</Body>{f.versions.slice(0, 3).map((v) => <View key={v.id} style={{ flexDirection: 'row', justifyContent: 'space-between', alignItems: 'center', marginTop: 4 }}>
          <Body muted>v{v.version} · {(v.size_bytes / 1e6).toFixed(1)} MB{v.status_reason && v.status === 'rejected' ? ' · ' + v.status_reason.replace(/_/g, ' ') : ''}</Body><Pill value={v.status} /></View>)}</View>)}
      <Button variant="secondary" label={t('Open media in Web PWA', 'Buka media di Web PWA')} onPress={() => void Linking.openURL(webUrl('/work-orders/' + id + '#media'))} /></Card>
    <Card><H2>{t('Data QA & acceptance', 'Data QA & penerimaan')}</H2>
      {qa === null ? <Body muted>{t('QA status is unavailable.', 'Status QA tidak tersedia.')}</Body> : <>
        <Body muted>{t('Accepted units', 'Unit diterima')} {(qa.totals.accepted_units_milli / 1000).toLocaleString()} · {t('net released', 'neto dirilis')} {formatMinor(qa.totals.released_net_minor, qa.work_order.currency)} · {t('revision limit', 'batas revisi')} {qa.terms.revision_limit}</Body>
        {qa.reviews.length === 0 ? <Body muted>{t('No review batches yet. Submit validated files for review from the Web PWA.', 'Belum ada batch review. Kirim file tervalidasi untuk review dari Web PWA.')}</Body> : qa.reviews.map((r) => <View key={r.id} style={{ flexDirection: 'row', justifyContent: 'space-between', alignItems: 'center', marginTop: 6 }}>
          <Body muted>Milestone {r.milestone_sequence} · {r.accepted} {t('accepted', 'diterima')} · {r.rework} rework · {r.rejected} {t('rejected', 'ditolak')}{r.pending ? ` · ${r.pending} ${t('pending', 'tertunda')}` : ''}{r.overdue ? ' · ' + t('overdue', 'lewat SLA') : ''}</Body><Pill value={r.status} /></View>)}
        {qa.acceptance_records.map((a) => <View key={a.id} style={{ flexDirection: 'row', justifyContent: 'space-between', alignItems: 'center', marginTop: 6 }}>
          <Body muted>{a.kind === 'dispute_adjustment' ? t('Dispute adjustment', 'Penyesuaian sengketa') : t('Batch acceptance', 'Penerimaan batch')} · {a.direction === 'reversal' ? '−' : ''}{formatMinor(a.net_minor, a.currency)} net{a.payment_status_reason ? ' · ' + a.payment_status_reason : ''}</Body><Pill value={a.payment_status} /></View>)}
        {qa.disputes.map((d) => <View key={d.id} style={{ marginTop: 8 }}><View style={{ flexDirection: 'row', justifyContent: 'space-between', alignItems: 'center' }}><Body muted>{t('Dispute', 'Sengketa')} · {statusLabel(d.category, locale)} · {statusLabel(d.opener_role, locale)}{d.decision_outcome ? ' · ' + statusLabel(d.decision_outcome, locale) : ''}</Body><Pill value={d.status} /></View>
          {d.status === 'decision_proposed' && (qa.viewer_role === 'contributor' || qa.viewer_role === 'organization') ? <Button label={t('Accept proposed decision', 'Terima usulan keputusan')} onPress={async () => { try { await api('/qa/disputes/' + d.id + '/respond', { method: 'POST', body: { action: 'accept', statement: '' } }); setNotice(t('Decision accepted.', 'Keputusan diterima.')); await load(); } catch (e) { setError(e instanceof Error ? e.message : t('Response failed', 'Gagal mengirim tanggapan')); } }} /> : null}</View>)}
        <Button variant="secondary" label={t('Review details in Web PWA', 'Lihat detail di Web PWA')} onPress={() => void Linking.openURL(webUrl('/work-orders/' + id + '#qa'))} /></>}</Card>
  </Screen>;
}
