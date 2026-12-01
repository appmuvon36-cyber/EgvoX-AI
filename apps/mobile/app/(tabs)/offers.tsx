import { useCallback, useEffect, useState } from 'react';
import { router } from 'expo-router';
import { useApi } from '../../src/api';
import { useProfile } from '../../src/profile';
import { Body, Card, Empty, H2, Loading, Notice, Pill, Screen, formatMinor } from '../../src/ui';
import { useI18n } from '../../src/i18n';

type Offer = { id: string; status: string; current_version: number; currency: string; project_title: string; vendor_name: string; latest_version?: { recruiter_total_minor: number; freelancer_net_minor: number } };

export default function Offers() {
  const api = useApi(); const { profile } = useProfile(); const { t } = useI18n();
  const [items, setItems] = useState<Offer[] | null>(null); const [error, setError] = useState('');
  const vendor = !!profile && !profile.personas.includes('freelancer') && !!profile.vendorOrgId;
  const load = useCallback(async () => {
    if (!profile) return;
    try { setItems((await api<{ items: Offer[] }>(vendor ? '/recruitment/offers?organization_id=' + profile.vendorOrgId : '/recruitment/inbox')).items); }
    catch (e) { setError(e instanceof Error ? e.message : t('Unable to load offers', 'Tidak dapat memuat penawaran')); }
  }, [api, profile, vendor, t]);
  useEffect(() => { void load(); }, [load]);
  return <Screen title={vendor ? t('Private Offers', 'Penawaran Privat') : t('Recruitment Inbox', 'Kotak Masuk Rekrutmen')} subtitle={t('Private offers only. No chat — structured counteroffers and clarifications.', 'Hanya penawaran privat. Tanpa chat — counteroffer dan klarifikasi terstruktur.')}>
    <Notice error={error} />
    {!items ? <Loading /> : items.length === 0 ? <Empty text={t('No private offers yet.', 'Belum ada penawaran privat.')} /> : items.map((o) => <Card key={o.id} onPress={() => router.push(`/offers/${o.id}` as never)}>
      <Pill value={o.status} /><H2>{o.project_title}</H2>
      <Body muted>{o.vendor_name} · v{o.current_version}{o.latest_version ? ' · ' + (vendor ? t('total ', 'total ') + formatMinor(o.latest_version.recruiter_total_minor, o.currency) : 'net ' + formatMinor(o.latest_version.freelancer_net_minor, o.currency)) : ''}</Body></Card>)}
  </Screen>;
}
