import { useCallback, useEffect, useState } from 'react';
import { router } from 'expo-router';
import { Pressable, ScrollView, Text, View } from 'react-native';
import { useApi } from '../../src/api';
import { Body, Button, Card, Empty, Field, H2, Loading, Notice, Pill, Screen } from '../../src/ui';
import { useI18n } from '../../src/i18n';
import { colors } from '../../src/theme';

type Domain = { slug: string; label_en: string; label_id: string };

type Project = { id: string; slug: string; title: string; summary: string; activity_category: string; vendor_name: string; applications_open: boolean };
type Service = { id: string; slug: string; title: string; summary: string; role_id: string; public_handle: string; country_code: string; availability_status: string };

export default function Catalog() {
  const api = useApi(); const { t, id } = useI18n();
  const [country, setCountry] = useState(''); const [domain, setDomain] = useState<Domain | null>(null); const [domains, setDomains] = useState<Domain[]>([]);
  useEffect(() => { api<{ items: Domain[] }>('/global/activity-taxonomy', { auth: false }).then((r) => setDomains(r.items)).catch(() => setDomains([])); }, [api]);
  const [mode, setMode] = useState<'projects' | 'services'>('projects');
  const [q, setQ] = useState(''); const [projects, setProjects] = useState<Project[] | null>(null); const [services, setServices] = useState<Service[] | null>(null); const [error, setError] = useState('');
  const load = useCallback(async () => {
    setError('');
    const p = new URLSearchParams();
    if (q.trim()) p.set('q', q.trim());
    if (/^[A-Za-z]{2}$/.test(country.trim())) p.set('country', country.trim().toUpperCase());
    if (domain) { if (mode === 'projects') p.set('category', domain.label_en); else p.set('activity_domain', domain.slug); }
    const query = p.toString() ? '?' + p.toString() : '';
    try {
      if (mode === 'projects') setProjects((await api<{ items: Project[] }>('/public/projects' + query, { auth: false })).items);
      else setServices((await api<{ items: Service[] }>('/public/services' + query, { auth: false })).items);
    } catch (e) { setError(e instanceof Error ? e.message : t('Unable to load catalog', 'Tidak dapat memuat katalog')); }
  }, [api, mode, q, t, country, domain]);
  useEffect(() => { void load(); }, [load]);
  const items = mode === 'projects' ? projects : services;
  return <Screen title={mode === 'projects' ? t('Project Catalog', 'Katalog Proyek') : t('Freelancer Catalog', 'Katalog Freelancer')} subtitle={t('Published listings only. Commercial terms are never public.', 'Hanya listing yang terbit. Ketentuan komersial tidak pernah publik.')}>
    <View style={{ flexDirection: 'row', gap: 8 }}><View style={{ flex: 1 }}><Button label={t('Projects', 'Proyek')} variant={mode === 'projects' ? 'primary' : 'secondary'} onPress={() => setMode('projects')} /></View><View style={{ flex: 1 }}><Button label={t('Freelancers', 'Freelancer')} variant={mode === 'services' ? 'primary' : 'secondary'} onPress={() => setMode('services')} /></View></View>
    <View style={{ marginTop: 12 }}><Field label={t('Search', 'Cari')} value={q} onChangeText={setQ} onSubmitEditing={() => void load()} returnKeyType="search" /></View>
    <View style={{ marginTop: 8 }}><Field label={t('Country (ISO code, e.g. ID, US)', 'Negara (kode ISO, mis. ID, US)')} value={country} maxLength={2} autoCapitalize="characters" onChangeText={setCountry} /></View>
    {domains.length ? <ScrollView horizontal showsHorizontalScrollIndicator={false} style={{ marginTop: 8 }} contentContainerStyle={{ gap: 6 }}>
      {[null, ...domains].map((d) => { const on = (d?.slug || '') === (domain?.slug || ''); return <Pressable key={d?.slug || 'all'} accessibilityRole="button" accessibilityState={{ selected: on }} onPress={() => setDomain(d)}
        style={{ paddingHorizontal: 12, paddingVertical: 6, borderRadius: 999, borderWidth: 1, borderColor: colors.brand, backgroundColor: on ? colors.brand : 'transparent' }}>
        <Text style={{ color: on ? '#fff' : colors.brand, fontSize: 12 }}>{d ? (id ? d.label_id : d.label_en) : t('All activities', 'Semua aktivitas')}</Text></Pressable>; })}
    </ScrollView> : null}
    <Notice error={error} />
    {!items ? <Loading /> : items.length === 0 ? <Empty text={q || country || domain ? t('No results for this search.', 'Tidak ada hasil untuk pencarian ini.') : t('No published listings yet.', 'Belum ada listing yang terbit.')} /> : mode === 'projects'
      ? (projects || []).map((p) => <Card key={p.id} onPress={() => router.push(`/projects/${p.slug}` as never)}><Pill value={p.activity_category} /><H2>{p.title}</H2><Body>{p.summary}</Body><Body muted>{p.vendor_name} · {p.applications_open ? t('Applications open', 'Pengajuan dibuka') : t('Applications closed', 'Pengajuan ditutup')}</Body></Card>)
      : (services || []).map((s) => <Card key={s.id}><Pill value={s.role_id.replace('freelancer_', '')} /><H2>{s.title}</H2><Body>{s.summary}</Body><Body muted>{s.public_handle} · {s.country_code} · {s.availability_status}</Body><Body muted>{t('Vendors recruit from Discovery in the Web PWA workspace.', 'Vendor merekrut melalui Discovery di workspace Web PWA.')}</Body></Card>)}
  </Screen>;
}
