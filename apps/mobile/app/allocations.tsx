import { useCallback, useEffect, useState } from 'react';
import { Stack } from 'expo-router';
import { useApi } from '../src/api';
import { useI18n } from '../src/i18n';
import { Body, Button, Card, Empty, Field, H2, Loading, Notice, Pill, Screen } from '../src/ui';

// Phase 15: restricted EgvoX Official Project capacity invitations. Answering is a simple structured response
// (confirm or decline with a reason); invitations are non-binding and carry no commercial terms.
type Item = { id: string; status: string; capacity_units: number; capacity_period: string; message: string; expires_at: string; project_code: string;
  work_package_code: string; work_package_title: string; scope: string; due_date: string | null };

export default function Allocations() {
  const api = useApi(); const { t } = useI18n();
  const [items, setItems] = useState<Item[] | null>(null); const [notice, setNotice] = useState(''); const [error, setError] = useState(''); const [reason, setReason] = useState<Record<string, string>>({});
  const load = useCallback(async () => { try { setItems((await api<{ items: Item[] }>('/freelancer/allocations')).items); } catch (e) { setError(e instanceof Error ? e.message : t('Unable to load invitations', 'Tidak dapat memuat undangan')); setItems([]); } }, [api, t]);
  useEffect(() => { void load(); }, [load]);
  const respond = async (id: string, decision: 'accepted' | 'declined') => { setError(''); try { await api(`/freelancer/allocations/${id}/respond`, { method: 'POST', body: { decision, reason: reason[id] || '' } });
    setNotice(decision === 'accepted' ? t('Capacity confirmed.', 'Kapasitas dikonfirmasi.') : t('Invitation declined.', 'Undangan ditolak.')); await load(); }
    catch (e) { setError(e instanceof Error ? e.message : t('Response failed', 'Tanggapan gagal')); } };
  return <Screen title={t('Official Project invitations', 'Undangan Official Project')} subtitle={t('Non-binding capacity confirmations from EgvoX.', 'Konfirmasi kapasitas tidak mengikat dari EgvoX.')}>
    <Stack.Screen options={{ title: t('Invitations', 'Undangan') }} /><Notice error={error} notice={notice} />
    {!items ? <Loading /> : items.length === 0 ? <Empty text={t('No invitations.', 'Belum ada undangan.')} /> : items.map((a) => <Card key={a.id}>
      <Pill value={a.status} /><H2>{a.project_code} · {a.work_package_code}</H2><Body>{a.work_package_title}</Body><Body muted>{a.scope}</Body>
      <Body muted>{a.capacity_units}/{a.capacity_period}{a.due_date ? ` · ${a.due_date}` : ''} · {t('reply by', 'jawab sebelum')} {new Date(a.expires_at).toLocaleDateString()}</Body>
      {a.message ? <Body>{a.message}</Body> : null}
      {a.status === 'invited' ? <>
        <Button label={t('Confirm capacity', 'Konfirmasi kapasitas')} onPress={() => void respond(a.id, 'accepted')} />
        <Field label={t('Reason to decline', 'Alasan menolak')} value={reason[a.id] || ''} onChangeText={(v) => setReason({ ...reason, [a.id]: v })} />
        <Button variant="secondary" label={t('Decline', 'Tolak')} disabled={(reason[a.id] || '').trim().length < 3} onPress={() => void respond(a.id, 'declined')} /></> : null}
    </Card>)}
  </Screen>;
}
