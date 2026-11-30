import { useCallback, useEffect, useState } from 'react';
import { router } from 'expo-router';
import { View } from 'react-native';
import { useApi } from '../../src/api';
import { Body, Button, Card, Empty, Field, H2, Loading, Notice, Pill, Screen } from '../../src/ui';

type Project = { id: string; slug: string; title: string; summary: string; activity_category: string; vendor_name: string; applications_open: boolean };
type Service = { id: string; slug: string; title: string; summary: string; role_id: string; public_handle: string; country_code: string; availability_status: string };

export default function Catalog() {
  const api = useApi();
  const [mode, setMode] = useState<'projects' | 'services'>('projects');
  const [q, setQ] = useState(''); const [projects, setProjects] = useState<Project[] | null>(null); const [services, setServices] = useState<Service[] | null>(null); const [error, setError] = useState('');
  const load = useCallback(async () => {
    setError('');
    const query = q.trim() ? '?q=' + encodeURIComponent(q.trim()) : '';
    try {
      if (mode === 'projects') setProjects((await api<{ items: Project[] }>('/public/projects' + query, { auth: false })).items);
      else setServices((await api<{ items: Service[] }>('/public/services' + query, { auth: false })).items);
    } catch (e) { setError(e instanceof Error ? e.message : 'Unable to load catalog'); }
  }, [api, mode, q]);
  useEffect(() => { void load(); }, [load]);
  const items = mode === 'projects' ? projects : services;
  return <Screen title={mode === 'projects' ? 'Project Catalog' : 'Freelancer Catalog'} subtitle="Published listings only. Commercial terms are never public.">
    <View style={{ flexDirection: 'row', gap: 8 }}><View style={{ flex: 1 }}><Button label="Projects" variant={mode === 'projects' ? 'primary' : 'secondary'} onPress={() => setMode('projects')} /></View><View style={{ flex: 1 }}><Button label="Freelancers" variant={mode === 'services' ? 'primary' : 'secondary'} onPress={() => setMode('services')} /></View></View>
    <View style={{ marginTop: 12 }}><Field label="Search" value={q} onChangeText={setQ} onSubmitEditing={() => void load()} returnKeyType="search" /></View>
    <Notice error={error} />
    {!items ? <Loading /> : items.length === 0 ? <Empty text="No published listings yet." /> : mode === 'projects'
      ? (projects || []).map((p) => <Card key={p.id} onPress={() => router.push(`/projects/${p.slug}` as never)}><Pill value={p.activity_category} /><H2>{p.title}</H2><Body>{p.summary}</Body><Body muted>{p.vendor_name} · {p.applications_open ? 'Applications open' : 'Applications closed'}</Body></Card>)
      : (services || []).map((s) => <Card key={s.id}><Pill value={s.role_id.replace('freelancer_', '')} /><H2>{s.title}</H2><Body>{s.summary}</Body><Body muted>{s.public_handle} · {s.country_code} · {s.availability_status}</Body><Body muted>Vendors recruit from Discovery in the Web PWA workspace.</Body></Card>)}
  </Screen>;
}
