import { useCallback, useEffect, useState } from 'react';
import { router } from 'expo-router';
import { useApi } from '../../src/api';
import { useProfile } from '../../src/profile';
import { Body, Card, Empty, H2, Loading, Notice, Pill, Screen } from '../../src/ui';
import { useI18n } from '../../src/i18n';

type WorkOrder = { id: string; code: string; status: string; project_title: string; vendor_name: string; freelancer_handle: string | null; current_terms_version: number };

export default function Work() {
  const api = useApi(); const { profile } = useProfile(); const { t } = useI18n();
  const [items, setItems] = useState<WorkOrder[] | null>(null); const [error, setError] = useState('');
  const vendor = !!profile && !profile.personas.includes('freelancer') && !!profile.vendorOrgId;
  const load = useCallback(async () => { if (!profile) return; try { setItems((await api<{ items: WorkOrder[] }>(vendor ? '/work-orders?organization_id=' + profile.vendorOrgId : '/work-orders')).items); } catch (e) { setError(e instanceof Error ? e.message : t('Unable to load Work Orders', 'Tidak dapat memuat Work Order')); } }, [api, profile, vendor, t]);
  useEffect(() => { void load(); }, [load]);
  return <Screen title={t('Work Orders', 'Work Order')} subtitle={t('Created from agreements confirmed by both parties.', 'Dibuat dari perjanjian yang dikonfirmasi kedua pihak.')}>
    <Notice error={error} />
    {!items ? <Loading /> : items.length === 0 ? <Empty text={t('No Work Orders yet.', 'Belum ada Work Order.')} /> : items.map((w) => <Card key={w.id} onPress={() => router.push(`/work-orders/${w.id}` as never)}><Pill value={w.status} /><H2>{w.code} · {w.project_title}</H2><Body muted>{vendor ? w.freelancer_handle : w.vendor_name} · {t('terms', 'ketentuan')} v{w.current_terms_version}</Body></Card>)}
  </Screen>;
}
