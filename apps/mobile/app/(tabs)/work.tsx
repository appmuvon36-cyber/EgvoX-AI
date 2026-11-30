import { useCallback, useEffect, useState } from 'react';
import { router } from 'expo-router';
import { useApi } from '../../src/api';
import { useProfile } from '../../src/profile';
import { Body, Card, Empty, H2, Loading, Notice, Pill, Screen } from '../../src/ui';

type WorkOrder = { id: string; code: string; status: string; project_title: string; vendor_name: string; freelancer_handle: string | null; current_terms_version: number };

export default function Work() {
  const api = useApi(); const { profile } = useProfile();
  const [items, setItems] = useState<WorkOrder[] | null>(null); const [error, setError] = useState('');
  const vendor = !!profile && !profile.personas.includes('freelancer') && !!profile.vendorOrgId;
  const load = useCallback(async () => { if (!profile) return; try { setItems((await api<{ items: WorkOrder[] }>(vendor ? '/work-orders?organization_id=' + profile.vendorOrgId : '/work-orders')).items); } catch (e) { setError(e instanceof Error ? e.message : 'Unable to load Work Orders'); } }, [api, profile, vendor]);
  useEffect(() => { void load(); }, [load]);
  return <Screen title="Work Orders" subtitle="Created from agreements confirmed by both parties.">
    <Notice error={error} />
    {!items ? <Loading /> : items.length === 0 ? <Empty text="No Work Orders yet." /> : items.map((w) => <Card key={w.id} onPress={() => router.push(`/work-orders/${w.id}` as never)}><Pill value={w.status} /><H2>{w.code} · {w.project_title}</H2><Body muted>{vendor ? w.freelancer_handle : w.vendor_name} · terms v{w.current_terms_version}</Body></Card>)}
  </Screen>;
}
