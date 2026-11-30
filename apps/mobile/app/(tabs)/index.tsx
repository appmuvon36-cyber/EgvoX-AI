import { useCallback, useEffect, useState } from 'react';
import { router } from 'expo-router';
import { View } from 'react-native';
import { useApi } from '../../src/api';
import { useProfile } from '../../src/profile';
import { Body, Card, H2, Loading, Notice, Screen } from '../../src/ui';
import { font } from '../../src/theme';
import { Text } from 'react-native';

type Stat = { label: string; value: number | null; href: string };

export default function Home() {
  const api = useApi();
  const { profile, error } = useProfile();
  const [stats, setStats] = useState<Stat[] | null>(null); const [refreshing, setRefreshing] = useState(false);
  const load = useCallback(async () => {
    if (!profile) return;
    const count = async (path: string, keep?: (x: Record<string, unknown>) => boolean) => { try { const r = await api<{ items: Record<string, unknown>[] }>(path); return (keep ? r.items.filter(keep) : r.items).length; } catch { return null; } };
    if (profile.personas.includes('freelancer')) {
      setStats([
        { label: 'Applications', value: await count('/freelancer/project-applications'), href: '/applications' },
        { label: 'Pending screenings', value: await count('/freelancer/screening-invitations', (x) => x.status === 'pending'), href: '/screening' },
        { label: 'Open offers', value: await count('/recruitment/inbox', (x) => ['sent', 'viewed'].includes(String(x.status))), href: '/(tabs)/offers' },
        { label: 'Work Orders', value: await count('/work-orders'), href: '/(tabs)/work' },
      ]);
    } else if (profile.vendorOrgId) {
      const org = profile.vendorOrgId;
      setStats([
        { label: 'Active offers', value: await count('/recruitment/offers?organization_id=' + org, (x) => ['draft', 'sent', 'viewed', 'countered'].includes(String(x.status))), href: '/(tabs)/offers' },
        { label: 'Work Orders', value: await count('/work-orders?organization_id=' + org), href: '/(tabs)/work' },
      ]);
    } else setStats([]);
  }, [api, profile]);
  useEffect(() => { void load(); }, [load]);
  return <Screen title={profile?.me?.display_name || 'EgvoX Workspace'} subtitle={profile ? profile.personas.join(' · ') || 'No workspace role yet' : undefined} refreshing={refreshing} onRefresh={async () => { setRefreshing(true); await load(); setRefreshing(false); }}>
    <Notice error={error} />
    {!stats ? <Loading /> : <View style={{ flexDirection: 'row', flexWrap: 'wrap', gap: 12 }}>{stats.map((s) => <View key={s.label} style={{ width: '47%' }}><Card onPress={() => router.push(s.href as never)}><Body muted>{s.label}</Body><Text style={{ fontSize: font.xxl, fontWeight: '700' }}>{s.value ?? '—'}</Text></Card></View>)}</View>}
    {profile && profile.personas.includes('enterprise') && <Card><H2>Enterprise</H2><Body>Enterprise programs are managed by EgvoX through Official Projects (Phase 14–16). Enterprises do not recruit freelancers directly.</Body></Card>}
    {profile && !profile.personas.length && <Card><H2>Finish onboarding</H2><Body>Choose your freelancer roles or create a Vendor organization in the Web PWA onboarding.</Body></Card>}
  </Screen>;
}
