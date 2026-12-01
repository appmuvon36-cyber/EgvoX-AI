import { useEffect, useState } from 'react';
import { Stack, useLocalSearchParams } from 'expo-router';
import { useApi } from '../../src/api';
import { Body, Button, Card, Field, H2, Loading, Notice, Pill, Screen } from '../../src/ui';
import { useI18n } from '../../src/i18n';

type Project = { id: string; title: string; summary: string; description: string; activity_category: string; vendor_name: string; vendor_country: string; acceptance_criteria: string[]; applications_open: boolean; deadline: string | null };

export default function ProjectDetail() {
  const { slug } = useLocalSearchParams<{ slug: string }>();
  const api = useApi(); const { t } = useI18n();
  const [p, setP] = useState<Project | null>(null); const [error, setError] = useState(''); const [notice, setNotice] = useState('');
  const [capability, setCapability] = useState(''); const [availability, setAvailability] = useState(''); const [equipment, setEquipment] = useState(''); const [experience, setExperience] = useState('');
  useEffect(() => { api<Project>('/public/projects/' + encodeURIComponent(String(slug)), { auth: false }).then(setP).catch((e) => setError(e instanceof Error ? e.message : t('Project not found', 'Proyek tidak ditemukan'))); }, [api, slug, t]);
  const apply = async () => { if (!p) return; setError(''); try {
    await api('/projects/' + p.id + '/express-interest', { method: 'POST', body: { capability_summary: capability, availability: availability ? { summary: availability } : {}, equipment: equipment ? { summary: equipment } : {}, experience_summary: experience } });
    setNotice(t('Application submitted. It is not a price bid and not an offer.', 'Pengajuan terkirim. Ini bukan penawaran harga dan bukan offer.'));
  } catch (e) { setError(e instanceof Error ? e.message : t('Application failed', 'Pengajuan gagal')); } };
  if (!p) return <Screen><Notice error={error} />{!error && <Loading />}</Screen>;
  return <Screen title={p.title} subtitle={`${p.vendor_name} · ${p.vendor_country}`}>
    <Stack.Screen options={{ title: t('Project', 'Proyek') }} />
    <Card><Pill value={p.activity_category} /><Body>{p.description}</Body></Card>
    <Card><H2>{t('Acceptance criteria', 'Kriteria penerimaan')}</H2>{p.acceptance_criteria.map((a) => <Body key={a}>• {a}</Body>)}</Card>
    <Notice error={error} notice={notice} />
    {p.applications_open && !notice ? <Card><H2>{t('Apply / Express interest', 'Ajukan / Nyatakan minat')}</H2><Body muted>{t('No price or bid. Describe capability, availability and equipment.', 'Tanpa harga atau tawaran. Jelaskan kapabilitas, ketersediaan, dan peralatan.')}</Body>
      <Field label={t('Capability summary', 'Ringkasan kapabilitas')} value={capability} onChangeText={setCapability} multiline />
      <Field label={t('Availability', 'Ketersediaan')} value={availability} onChangeText={setAvailability} />
      <Field label={t('Equipment', 'Peralatan')} value={equipment} onChangeText={setEquipment} />
      <Field label={t('Experience', 'Pengalaman')} value={experience} onChangeText={setExperience} multiline />
      <Button label={t('Submit application', 'Kirim pengajuan')} onPress={apply} disabled={capability.trim().length < 10} /></Card> : null}
  </Screen>;
}
