import { useCallback, useEffect, useState } from 'react';
import { Linking } from 'react-native';
import { router, Stack } from 'expo-router';
import { useApi } from '../src/api';
import { useI18n } from '../src/i18n';
import { Body, Button, Card, Empty, H2, Loading, Notice, Pill, Screen } from '../src/ui';

// Phase 14: enterprise users follow their data requests, proposals and contracts. Submitting requests, deciding proposals
// and signing contracts open the Web workspace (document review is desktop-first); no chat is offered.
type Org = { id: string; kind: string; legal_name: string };
type Row = { id: string; code: string; status: string; use_case: string; proposal_status: string | null; contract_status: string | null; updated_at: string };

export default function EnterpriseRequests() {
  const api = useApi(); const { t, webUrl } = useI18n();
  const [org, setOrg] = useState<Org | null>(null); const [items, setItems] = useState<Row[] | null>(null); const [error, setError] = useState('');
  const load = useCallback(async () => {
    try {
      const orgs = await api<{ items: Org[] }>('/organizations'); const ent = (orgs.items || []).find((o) => o.kind === 'enterprise') || null; setOrg(ent);
      if (!ent) { setItems([]); return; }
      await api('/organizations/' + ent.id + '/context', { method: 'POST', body: {} });
      setItems((await api<{ items: Row[] }>(`/enterprise/organizations/${ent.id}/requests`)).items);
    } catch (e) { setError(e instanceof Error ? e.message : t('Unable to load enterprise requests', 'Tidak dapat memuat permintaan enterprise')); setItems([]); }
  }, [api, t]);
  useEffect(() => { void load(); }, [load]);
  return <Screen title={t('Enterprise requests', 'Permintaan enterprise')} subtitle={org ? org.legal_name : t('No enterprise organization selected.', 'Belum ada organisasi enterprise.')}>
    <Stack.Screen options={{ title: t('Enterprise', 'Enterprise') }} /><Notice error={error} />
    {!items ? <Loading /> : items.length === 0 ? <Empty text={t('No requests yet.', 'Belum ada permintaan.')} /> : items.map((r) => <Card key={r.id}>
      <Pill value={r.status} /><H2>{r.code}</H2><Body muted>{r.use_case.slice(0, 120)}</Body>
      {r.proposal_status ? <Body>{t('Proposal', 'Proposal')}: {r.proposal_status}</Body> : null}
      {r.contract_status ? <Body>{t('Contract', 'Kontrak')}: {r.contract_status}</Body> : null}
      <Button variant="secondary" label={t('Review on the web', 'Tinjau di web')} onPress={() => void Linking.openURL(webUrl('/workspace?tab=proposals'))} /></Card>)}
    {org ? <Button variant="secondary" label={t('Official Project production', 'Produksi Official Project')} onPress={() => router.push('/production')} /> : null}
    {org ? <Button label={t('New request on the web', 'Permintaan baru di web')} onPress={() => void Linking.openURL(webUrl('/workspace?tab=proposals'))} /> : null}
  </Screen>;
}
