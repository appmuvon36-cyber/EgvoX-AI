import { useEffect, useState } from 'react';
import { Stack, useLocalSearchParams } from 'expo-router';
import { useApi } from '../../src/api';
import { Body, Button, Card, Field, H2, Loading, Notice, Pill, Screen } from '../../src/ui';

type Project = { id: string; title: string; summary: string; description: string; activity_category: string; vendor_name: string; vendor_country: string; acceptance_criteria: string[]; applications_open: boolean; deadline: string | null };

export default function ProjectDetail() {
  const { slug } = useLocalSearchParams<{ slug: string }>();
  const api = useApi();
  const [p, setP] = useState<Project | null>(null); const [error, setError] = useState(''); const [notice, setNotice] = useState('');
  const [capability, setCapability] = useState(''); const [availability, setAvailability] = useState(''); const [equipment, setEquipment] = useState(''); const [experience, setExperience] = useState('');
  useEffect(() => { api<Project>('/public/projects/' + encodeURIComponent(String(slug)), { auth: false }).then(setP).catch((e) => setError(e instanceof Error ? e.message : 'Project not found')); }, [api, slug]);
  const apply = async () => { if (!p) return; setError(''); try {
    await api('/projects/' + p.id + '/express-interest', { method: 'POST', body: { capability_summary: capability, availability: availability ? { summary: availability } : {}, equipment: equipment ? { summary: equipment } : {}, experience_summary: experience } });
    setNotice('Application submitted. It is not a price bid and not an offer.');
  } catch (e) { setError(e instanceof Error ? e.message : 'Application failed'); } };
  if (!p) return <Screen><Notice error={error} />{!error && <Loading />}</Screen>;
  return <Screen title={p.title} subtitle={`${p.vendor_name} · ${p.vendor_country}`}>
    <Stack.Screen options={{ title: 'Project' }} />
    <Card><Pill value={p.activity_category} /><Body>{p.description}</Body></Card>
    <Card><H2>Acceptance criteria</H2>{p.acceptance_criteria.map((a) => <Body key={a}>• {a}</Body>)}</Card>
    <Notice error={error} notice={notice} />
    {p.applications_open && !notice ? <Card><H2>Apply / Express interest</H2><Body muted>No price or bid. Describe capability, availability and equipment.</Body>
      <Field label="Capability summary" value={capability} onChangeText={setCapability} multiline />
      <Field label="Availability" value={availability} onChangeText={setAvailability} />
      <Field label="Equipment" value={equipment} onChangeText={setEquipment} />
      <Field label="Experience" value={experience} onChangeText={setExperience} multiline />
      <Button label="Submit application" onPress={apply} disabled={capability.trim().length < 10} /></Card> : null}
  </Screen>;
}
