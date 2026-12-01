import { useCallback, useEffect, useState } from 'react';
import { Stack } from 'expo-router';
import { useApi } from '../src/api';
import { Body, Button, Card, Empty, H2, Loading, Notice, Pill, Screen } from '../src/ui';
import { useI18n } from '../src/i18n';

type App = { id: string; status: string; project_title: string; vendor_name: string; vendor_reason: string | null };
const WITHDRAWABLE = ['submitted', 'viewed', 'shortlisted', 'screening_invited', 'qualified'];

export default function Applications() {
  const api = useApi(); const { t } = useI18n();
  const [items, setItems] = useState<App[] | null>(null); const [error, setError] = useState('');
  const load = useCallback(async () => { try { setItems((await api<{ items: App[] }>('/freelancer/project-applications')).items); } catch (e) { setError(e instanceof Error ? e.message : t('Unable to load applications', 'Tidak dapat memuat pengajuan')); } }, [api, t]);
  useEffect(() => { void load(); }, [load]);
  return <Screen title={t('My Applications', 'Pengajuan Saya')}><Stack.Screen options={{ title: t('Applications', 'Pengajuan') }} /><Notice error={error} />
    {!items ? <Loading /> : items.length === 0 ? <Empty text={t('No applications yet.', 'Belum ada pengajuan.')} /> : items.map((a) => <Card key={a.id}><Pill value={a.status} /><H2>{a.project_title}</H2><Body muted>{a.vendor_name}</Body>{a.vendor_reason ? <Body>{a.vendor_reason}</Body> : null}
      {WITHDRAWABLE.includes(a.status) ? <Button variant="secondary" label={t('Withdraw', 'Tarik')} onPress={async () => { try { await api('/applications/' + a.id + '/withdraw', { method: 'POST', body: {} }); await load(); } catch (e) { setError(e instanceof Error ? e.message : t('Withdraw failed', 'Gagal menarik')); } }} /> : null}</Card>)}
  </Screen>;
}
