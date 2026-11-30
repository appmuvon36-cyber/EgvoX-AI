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
type MediaRegistry = { items: { id: string; title: string; versions: { id: string; version: number; size_bytes: number; status: string; status_reason: string | null }[] }[] };

export default function WorkOrderDetail() {
  const { id } = useLocalSearchParams<{ id: string }>();
  const api = useApi();
  const [w, setW] = useState<Detail | null>(null); const [error, setError] = useState(''); const [media, setMedia] = useState<MediaRegistry | null>(null); const [capture, setCapture] = useState<CaptureState | null>(null); const [notice, setNotice] = useState('');
  const load = useCallback(async () => { try { setW(await api<Detail>('/work-orders/' + id)); setMedia(await api<MediaRegistry>('/work-orders/' + id + '/media').catch(() => null)); setCapture(await api<CaptureState>('/work-orders/' + id + '/capture').catch(() => null)); } catch (e) { setError(e instanceof Error ? e.message : 'Work Order not found'); } }, [api, id]);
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
  </Screen>;
}
