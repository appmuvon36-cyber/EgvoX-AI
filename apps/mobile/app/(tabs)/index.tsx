import { useCallback, useEffect, useState } from 'react';
import { router } from 'expo-router';
import { Linking, View } from 'react-native';
import { useApi } from '../../src/api';
import { useProfile } from '../../src/profile';
import { Body, Button, Card, H2, Loading, Notice, Screen } from '../../src/ui';
import { font } from '../../src/theme';
import { Text } from 'react-native';
import { useI18n } from '../../src/i18n';
import { GettingStartedBanner } from '../../src/GettingStartedBanner';

type Stat = { label: string; value: number | null; href: string };

export default function Home() {
  const api = useApi();
  const { profile, error } = useProfile(); const { t, webUrl } = useI18n();
  const [stats, setStats] = useState<Stat[] | null>(null); const [refreshing, setRefreshing] = useState(false);
  const load = useCallback(async () => {
    if (!profile) return;
    const count = async (path: string, keep?: (x: Record<string, unknown>) => boolean) => { try { const r = await api<{ items: Record<string, unknown>[] }>(path); return (keep ? r.items.filter(keep) : r.items).length; } catch { return null; } };
    if (profile.personas.includes('freelancer')) {
      setStats([
        { label: t('Applications', 'Pengajuan'), value: await count('/freelancer/project-applications'), href: '/applications' },
        { label: t('Pending screenings', 'Screening tertunda'), value: await count('/freelancer/screening-invitations', (x) => x.status === 'pending'), href: '/screening' },
        { label: t('Open offers', 'Penawaran terbuka'), value: await count('/recruitment/inbox', (x) => ['sent', 'viewed'].includes(String(x.status))), href: '/(tabs)/offers' },
        { label: t('Work Orders', 'Work Order'), value: await count('/work-orders'), href: '/(tabs)/work' },
      ]);
    } else if (profile.vendorOrgId) {
      const org = profile.vendorOrgId;
      setStats([
        { label: t('Active offers', 'Penawaran aktif'), value: await count('/recruitment/offers?organization_id=' + org, (x) => ['draft', 'sent', 'viewed', 'countered'].includes(String(x.status))), href: '/(tabs)/offers' },
        { label: t('Work Orders', 'Work Order'), value: await count('/work-orders?organization_id=' + org), href: '/(tabs)/work' },
      ]);
    } else setStats([]);
  }, [api, profile, t]);
  useEffect(() => { void load(); }, [load]);
  return <Screen title={profile?.me?.display_name || t('EgvoX Workspace', 'Workspace EgvoX')} subtitle={profile ? profile.personas.map((p) => p === 'vendor' ? 'Vendor' : p === 'enterprise' ? 'Enterprise' : 'Freelancer').join(' · ') || t('No workspace role yet', 'Belum ada peran workspace') : undefined} refreshing={refreshing} onRefresh={async () => { setRefreshing(true); await load(); setRefreshing(false); }}>
    <Notice error={error} />
    {profile && profile.personas.length ? <GettingStartedBanner key={profile.personas[0] + (profile.vendorOrgId || '')} persona={profile.personas[0]} organizationId={profile.personas[0] === 'vendor' ? profile.vendorOrgId : null} hasName={!!profile.me?.display_name?.trim()} /> : null}
    {!stats ? <Loading /> : <View style={{ flexDirection: 'row', flexWrap: 'wrap', gap: 12 }}>{stats.map((s) => <View key={s.label} style={{ width: '47%' }}><Card onPress={() => router.push(s.href as never)}><Body muted>{s.label}</Body><Text style={{ fontSize: font.xxl, fontWeight: '700' }}>{s.value ?? '—'}</Text></Card></View>)}</View>}
    {profile && profile.personas.includes('enterprise') && <Card><H2>Enterprise</H2><Body>{t('Enterprise programs are managed by EgvoX through Official Projects. Enterprises do not recruit freelancers directly.', 'Program enterprise dikelola EgvoX melalui Official Project. Enterprise tidak merekrut freelancer secara langsung.')}</Body></Card>}
    {profile && !profile.personas.length && <Card><H2>{t('Finish onboarding', 'Selesaikan onboarding')}</H2><Body>{t('Choose your freelancer roles or create a Vendor organization in the Web PWA onboarding.', 'Pilih peran freelancer Anda atau buat organisasi Vendor di onboarding Web PWA.')}</Body>
      <Button label={t('Open onboarding', 'Buka onboarding')} onPress={() => void Linking.openURL(webUrl('/workspace'))} /></Card>}
  </Screen>;
}
