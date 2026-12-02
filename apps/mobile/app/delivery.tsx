import { useCallback, useEffect, useState } from 'react';
import { Linking } from 'react-native';
import { Stack } from 'expo-router';
import { useApi } from '../src/api';
import { useI18n, formatDateTime } from '../src/i18n';
import { Body, Button, Card, Empty, H2, Loading, Notice, Pill, Screen } from '../src/ui';

// Phase 13: mobile shows rights-review status of accepted media and the user's dataset download grants. Package building,
// manifests and acceptance are desktop operations (PRD §14.4.3); they open in the Web workspace.
type RightsItem = { media_version_id: string; title: string; version: number; work_order_code: string; media_status: string; declaration_status: string | null; review_notes: string | null };
type GrantItem = { id: string; package_id: string; title: string; version: number; package_status: string; expires_at: string; max_downloads: number; downloads_used: number; status: string };

export default function Delivery() {
  const api = useApi(); const { t, webUrl } = useI18n();
  const [rights, setRights] = useState<RightsItem[] | null>(null); const [grants, setGrants] = useState<GrantItem[] | null>(null); const [error, setError] = useState('');
  const load = useCallback(async () => {
    try { const [r, g] = await Promise.all([api<{ items: RightsItem[] }>('/freelancer/rights/media'), api<{ items: GrantItem[] }>('/delivery/grants')]); setRights(r.items); setGrants(g.items); }
    catch (e) { setError(e instanceof Error ? e.message : t('Unable to load deliveries', 'Tidak dapat memuat pengiriman')); setRights([]); setGrants([]); }
  }, [api, t]);
  useEffect(() => { void load(); }, [load]);
  return <Screen title={t('Rights & deliveries', 'Hak & pengiriman')} subtitle={t('Rights review status and dataset download access.', 'Status review hak dan akses unduhan dataset.')}>
    <Stack.Screen options={{ title: t('Deliveries', 'Pengiriman') }} /><Notice error={error} />
    <H2>{t('Rights & consent of accepted media', 'Hak & persetujuan media yang diterima')}</H2>
    {!rights ? <Loading /> : rights.length === 0 ? <Empty text={t('No QA-accepted media yet.', 'Belum ada media yang diterima QA.')} /> : rights.map((x) => <Card key={x.media_version_id}>
      <Pill value={x.declaration_status || 'pending'} /><H2>{x.title} · v{x.version}</H2>
      <Body muted>{x.work_order_code} · {x.media_status}</Body>
      {x.declaration_status === 'rejected' && x.review_notes ? <Body>{t('Reviewer notes', 'Catatan reviewer')}: {x.review_notes}</Body> : null}
      {!x.declaration_status || ['rejected', 'revoked', 'superseded'].includes(x.declaration_status) ?
        <Button variant="secondary" label={t('Declare rights on the web', 'Deklarasikan hak di web')} onPress={() => void Linking.openURL(webUrl('/workspace?tab=delivery'))} /> : null}</Card>)}
    <H2>{t('Dataset download grants', 'Grant unduhan dataset')}</H2>
    {!grants ? <Loading /> : grants.length === 0 ? <Empty text={t('No download grants.', 'Belum ada grant unduhan.')} /> : grants.map((g) => <Card key={g.id}>
      <Pill value={g.status} /><H2>{g.title} · v{g.version}</H2>
      <Body muted>{g.package_status} · {g.downloads_used}/{g.max_downloads} · {t('expires', 'kedaluwarsa')} {formatDateTime(g.expires_at)}</Body>
      <Button variant="secondary" label={t('Open package on the web', 'Buka paket di web')} onPress={() => void Linking.openURL(webUrl('/workspace?tab=delivery'))} /></Card>)}
  </Screen>;
}
