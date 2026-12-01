import { useCallback, useEffect, useState } from 'react';
import { Stack, useLocalSearchParams } from 'expo-router';
import { Linking, View } from 'react-native';
import { config } from '../../src/config';
import { useApi } from '../../src/api';
import { Body, Button, Card, H2, Loading, Notice, Pill, Screen, formatMinor } from '../../src/ui';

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
  const api = useApi();
  const [w, setW] = useState<Detail | null>(null); const [error, setError] = useState(''); const [media, setMedia] = useState<MediaRegistry | null>(null); const [capture, setCapture] = useState<CaptureState | null>(null); const [notice, setNotice] = useState(''); const [qa, setQa] = useState<QaState | null>(null);
  const load = useCallback(async () => { try { setW(await api<Detail>('/work-orders/' + id)); setMedia(await api<MediaRegistry>('/work-orders/' + id + '/media').catch(() => null)); setCapture(await api<CaptureState>('/work-orders/' + id + '/capture').catch(() => null)); setQa(await api<QaState>('/work-orders/' + id + '/qa').catch(() => null)); } catch (e) { setError(e instanceof Error ? e.message : 'Work Order not found'); } }, [api, id]);
  useEffect(() => { void load(); }, [load]);
  const decide = async (changeId: string, decision: string) => { try { await api('/change-requests/' + changeId + '/decide', { method: 'POST', body: { decision, reason: '' }, idempotent: true }); await load(); } catch (e) { setError(e instanceof Error ? e.message : 'Decision failed'); } };
  if (!w) return <Screen><Notice error={error} />{!error && <Loading />}</Screen>;
  return <Screen title={w.code} subtitle={`${w.project_title} · ${w.vendor_name}`}>
    <Stack.Screen options={{ title: 'Work Order' }} /><Pill value={w.status} /><View style={{ height: 12 }} />
    <Notice error={error} /><Notice error={w.funding_notice} />
    <Card><H2>Milestones · terms v{w.current_terms_version}</H2>{w.milestones.map((m) => <View key={m.id} style={{ flexDirection: 'row', justifyContent: 'space-between' }}><Body>{m.sequence}. {m.title}</Body><Body>{formatMinor(m.amount_minor, m.currency)}</Body></View>)}</Card>
    <Card><H2>Change Requests</H2>{w.change_requests.length === 0 ? <Body muted>None. Propose changes in the Web PWA.</Body> : w.change_requests.map((c) => <View key={c.id} style={{ marginBottom: 8 }}><Pill value={c.status} /><Body>{c.change_type} · {c.requested_role}: {c.reason}</Body>
      {c.status === 'proposed' && c.requested_role !== w.viewer_role ? <View style={{ flexDirection: 'row', gap: 8 }}><View style={{ flex: 1 }}><Button label="Accept" onPress={() => void decide(c.id, 'accept')} /></View><View style={{ flex: 1 }}><Button variant="secondary" label="Reject" onPress={() => void decide(c.id, 'reject')} /></View></View> : null}</View>)}</Card>
    <Card><H2>Capture specification</H2>
      {capture === null ? <Body muted>Capture specification is unavailable.</Body> : !capture.binding ? <Body muted>No capture specification is bound yet. Capture and upload open once it is bound and acknowledged.</Body> : <>
        <Body>{capture.binding.spec_title} · v{capture.binding.spec_version}{capture.binding.sop_version ? ` · SOP v${capture.binding.sop_version}` : ''}</Body>
        {Object.entries(capture.binding.fields).filter(([, f]) => f.requirement !== 'not_applicable').map(([k, f]) => <View key={k} style={{ flexDirection: 'row', justifyContent: 'space-between' }}><Body muted>{k.replace(/_/g, ' ')} ({f.requirement})</Body><Body muted>{Array.isArray(f.value) ? f.value.join(', ') : f.value === null ? '—' : String(f.value)}</Body></View>)}
        {capture.binding.sop_body ? <View style={{ marginTop: 8 }}><Body>{capture.binding.sop_title}</Body><Body muted>{capture.binding.sop_body}</Body></View> : null}
        {capture.viewer_role === 'contributor' && !capture.acknowledged && capture.statement ? <View style={{ marginTop: 8 }}><Body muted>{capture.statement}</Body>
          <Button label="I acknowledge this version" onPress={async () => { try { await api('/work-orders/' + id + '/capture-acknowledgement', { method: 'POST', body: { binding_version: capture.binding?.binding_version, accept_statement: true } }); setNotice('Specification acknowledged.'); await load(); } catch (e) { setError(e instanceof Error ? e.message : 'Acknowledgement failed'); } }} /></View>
          : <Pill value={capture.acknowledged ? 'acknowledged' : 'awaiting acknowledgement'} />}
        {capture.sessions.map((s) => <View key={s.id} style={{ flexDirection: 'row', justifyContent: 'space-between', alignItems: 'center', marginTop: 6 }}><Body muted>{s.title} · {s.media_count} files</Body><Pill value={s.status} /></View>)}
      </>}
      {notice ? <Notice notice={notice} /> : null}</Card>
    <Card><H2>Private media</H2><Body muted>Raw video is stored privately, verified (SHA-256), scanned, then reviewed. Upload from the Web PWA; native upload arrives with Phase 18.</Body>
      {media === null ? <Body muted>Media status is unavailable.</Body> : media.items.length === 0 ? <Body muted>No files yet.</Body> : media.items.map((f) => <View key={f.id} style={{ marginTop: 8 }}>
        <Body>{f.title}</Body>{f.versions.slice(0, 3).map((v) => <View key={v.id} style={{ flexDirection: 'row', justifyContent: 'space-between', alignItems: 'center', marginTop: 4 }}>
          <Body muted>v{v.version} · {(v.size_bytes / 1e6).toFixed(1)} MB{v.status_reason && v.status === 'rejected' ? ' · ' + v.status_reason.replace(/_/g, ' ') : ''}</Body><Pill value={v.status} /></View>)}</View>)}
      <Button variant="secondary" label="Open media in Web PWA" onPress={() => void Linking.openURL(config.webUrl + '/work-orders/' + id + '#media')} /></Card>
    <Card><H2>Data QA & acceptance</H2>
      {qa === null ? <Body muted>QA status is unavailable.</Body> : <>
        <Body muted>Accepted units {(qa.totals.accepted_units_milli / 1000).toLocaleString()} · net released {formatMinor(qa.totals.released_net_minor, qa.work_order.currency)} · revision limit {qa.terms.revision_limit}</Body>
        {qa.reviews.length === 0 ? <Body muted>No review batches yet. Submit validated files for review from the Web PWA.</Body> : qa.reviews.map((r) => <View key={r.id} style={{ flexDirection: 'row', justifyContent: 'space-between', alignItems: 'center', marginTop: 6 }}>
          <Body muted>Milestone {r.milestone_sequence} · {r.accepted} accepted · {r.rework} rework · {r.rejected} rejected{r.pending ? ` · ${r.pending} pending` : ''}{r.overdue ? ' · overdue' : ''}</Body><Pill value={r.status} /></View>)}
        {qa.acceptance_records.map((a) => <View key={a.id} style={{ flexDirection: 'row', justifyContent: 'space-between', alignItems: 'center', marginTop: 6 }}>
          <Body muted>{a.kind === 'dispute_adjustment' ? 'Dispute adjustment' : 'Batch acceptance'} · {a.direction === 'reversal' ? '−' : ''}{formatMinor(a.net_minor, a.currency)} net{a.payment_status_reason ? ' · ' + a.payment_status_reason : ''}</Body><Pill value={a.payment_status} /></View>)}
        {qa.disputes.map((d) => <View key={d.id} style={{ marginTop: 8 }}><View style={{ flexDirection: 'row', justifyContent: 'space-between', alignItems: 'center' }}><Body muted>Dispute · {d.category.replace(/_/g, ' ')} · {d.opener_role}{d.decision_outcome ? ' · ' + d.decision_outcome : ''}</Body><Pill value={d.status} /></View>
          {d.status === 'decision_proposed' && (qa.viewer_role === 'contributor' || qa.viewer_role === 'organization') ? <Button label="Accept proposed decision" onPress={async () => { try { await api('/qa/disputes/' + d.id + '/respond', { method: 'POST', body: { action: 'accept', statement: '' } }); setNotice('Decision accepted.'); await load(); } catch (e) { setError(e instanceof Error ? e.message : 'Response failed'); } }} /> : null}</View>)}
        <Button variant="secondary" label="Review details in Web PWA" onPress={() => void Linking.openURL(config.webUrl + '/work-orders/' + id + '#qa')} /></>}</Card>
  </Screen>;
}
