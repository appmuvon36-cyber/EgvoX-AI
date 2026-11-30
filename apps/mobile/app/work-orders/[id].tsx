import { useCallback, useEffect, useState } from 'react';
import { Stack, useLocalSearchParams } from 'expo-router';
import { View } from 'react-native';
import { useApi } from '../../src/api';
import { Body, Button, Card, H2, Loading, Notice, Pill, Screen, formatMinor } from '../../src/ui';

type Detail = { id: string; code: string; status: string; project_title: string; vendor_name: string; viewer_role: string; funding_notice: string; current_terms_version: number;
  milestones: { id: string; sequence: number; title: string; due_at: string | null; amount_minor: number; currency: string }[];
  change_requests: { id: string; requested_role: string; change_type: string; reason: string; status: string }[] };

export default function WorkOrderDetail() {
  const { id } = useLocalSearchParams<{ id: string }>();
  const api = useApi();
  const [w, setW] = useState<Detail | null>(null); const [error, setError] = useState('');
  const load = useCallback(async () => { try { setW(await api<Detail>('/work-orders/' + id)); } catch (e) { setError(e instanceof Error ? e.message : 'Work Order not found'); } }, [api, id]);
  useEffect(() => { void load(); }, [load]);
  const decide = async (changeId: string, decision: string) => { try { await api('/change-requests/' + changeId + '/decide', { method: 'POST', body: { decision, reason: '' }, idempotent: true }); await load(); } catch (e) { setError(e instanceof Error ? e.message : 'Decision failed'); } };
  if (!w) return <Screen><Notice error={error} />{!error && <Loading />}</Screen>;
  return <Screen title={w.code} subtitle={`${w.project_title} · ${w.vendor_name}`}>
    <Stack.Screen options={{ title: 'Work Order' }} /><Pill value={w.status} /><View style={{ height: 12 }} />
    <Notice error={error} /><Notice error={w.funding_notice} />
    <Card><H2>Milestones · terms v{w.current_terms_version}</H2>{w.milestones.map((m) => <View key={m.id} style={{ flexDirection: 'row', justifyContent: 'space-between' }}><Body>{m.sequence}. {m.title}</Body><Body>{formatMinor(m.amount_minor, m.currency)}</Body></View>)}</Card>
    <Card><H2>Change Requests</H2>{w.change_requests.length === 0 ? <Body muted>None. Propose changes in the Web PWA.</Body> : w.change_requests.map((c) => <View key={c.id} style={{ marginBottom: 8 }}><Pill value={c.status} /><Body>{c.change_type} · {c.requested_role}: {c.reason}</Body>
      {c.status === 'proposed' && c.requested_role !== w.viewer_role ? <View style={{ flexDirection: 'row', gap: 8 }}><View style={{ flex: 1 }}><Button label="Accept" onPress={() => void decide(c.id, 'accept')} /></View><View style={{ flex: 1 }}><Button variant="secondary" label="Reject" onPress={() => void decide(c.id, 'reject')} /></View></View> : null}</View>)}</Card>
  </Screen>;
}
