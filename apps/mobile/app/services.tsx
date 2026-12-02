// Phase 18 freelancer service management (Master PRD Phase 18; Scenario A): create, edit, submit for moderation and archive
// price-free capability listings through the same FastAPI contracts as the Web PWA. Prices are never part of a listing.
import { useCallback, useEffect, useState } from 'react';
import { View } from 'react-native';
import { Stack } from 'expo-router';
import { useApi } from '../src/api';
import { useI18n } from '../src/i18n';
import { useProfile } from '../src/profile';
import { Body, Button, Card, Empty, Field, H2, Loading, Notice, Pill, Screen } from '../src/ui';

type Listing = { id: string; slug: string; role_id: string; title: string; summary: string; description: string; service_scope: string; exclusions: string;
  capacity_units: number; capacity_period: 'day' | 'week' | 'month'; availability_status: 'available' | 'limited' | 'unavailable'; sla_response_hours: number;
  status: string; review_reason: string | null };
type Form = Omit<Listing, 'id' | 'slug' | 'status' | 'review_reason' | 'capacity_units' | 'sla_response_hours'> & { capacity_units: string; sla_response_hours: string };
const ROLES = ['freelancer_contributor', 'freelancer_annotator', 'freelancer_qa_specialist'] as const;
const EMPTY: Form = { role_id: 'freelancer_contributor', title: '', summary: '', description: '', service_scope: '', exclusions: '', capacity_units: '10',
  capacity_period: 'week', availability_status: 'available', sla_response_hours: '24' };
const slugify = (s: string) => (s.toLowerCase().normalize('NFKD').replace(/[^a-z0-9]+/g, '-').replace(/^-+|-+$/g, '').slice(0, 100) || 'service') + '-' + Date.now().toString(36);

export default function MyServices() {
  const api = useApi(); const { t } = useI18n(); const { profile } = useProfile();
  const [items, setItems] = useState<Listing[] | null>(null); const [error, setError] = useState(''); const [notice, setNotice] = useState('');
  const [editing, setEditing] = useState<string | 'new' | null>(null); const [form, setForm] = useState<Form>(EMPTY); const [busy, setBusy] = useState(false);
  const load = useCallback(async () => { try { setItems((await api<{ items: Listing[] }>('/freelancer/services')).items); } catch (e) { setError(e instanceof Error ? e.message : t('Unable to load your services', 'Tidak dapat memuat layanan Anda')); setItems([]); } }, [api, t]);
  useEffect(() => { void load(); }, [load]);
  const myRoles = ROLES.filter((r) => profile?.roles.includes(r));
  const roleLabel = (r: string) => r === 'freelancer_contributor' ? 'Video Contributor' : r === 'freelancer_annotator' ? 'Data Annotator' : 'QA Specialist';
  const run = async (fn: () => Promise<unknown>, ok: string) => { setBusy(true); setError(''); setNotice(''); try { await fn(); setNotice(ok); setEditing(null); await load(); } catch (e) { setError(e instanceof Error ? e.message : t('The request failed', 'Permintaan gagal')); } finally { setBusy(false); } };
  const body = () => ({ title: form.title.trim(), summary: form.summary.trim(), description: form.description.trim(), service_scope: form.service_scope.trim(), exclusions: form.exclusions.trim(),
    capacity_units: Number(form.capacity_units), capacity_period: form.capacity_period, availability_status: form.availability_status, sla_response_hours: Number(form.sla_response_hours) });
  const save = () => editing === 'new'
    ? run(() => api('/freelancer/services', { method: 'POST', body: { ...body(), slug: slugify(form.title), role_id: form.role_id } }), t('Draft saved. Submit it for moderation when ready.', 'Draft disimpan. Kirim untuk moderasi bila sudah siap.'))
    : run(() => api('/freelancer/services/' + editing, { method: 'PATCH', body: body() }), t('Changes saved.', 'Perubahan disimpan.'));
  const set = (k: keyof Form) => (v: string) => setForm({ ...form, [k]: v });
  const choice = <K extends keyof Form>(k: K, options: readonly string[], label: (o: string) => string) => <View style={{ flexDirection: 'row', flexWrap: 'wrap', gap: 6, marginBottom: 8 }}>
    {options.map((o) => <View key={o} style={{ minWidth: 96 }}><Button variant={form[k] === o ? 'primary' : 'secondary'} label={label(o)} onPress={() => setForm({ ...form, [k]: o })} /></View>)}</View>;
  return <Screen title={t('My services', 'Layanan saya')} subtitle={t('Public listings never show prices. Commercial terms stay in private offers.', 'Listing publik tidak pernah menampilkan harga. Ketentuan komersial tetap di penawaran privat.')}>
    <Stack.Screen options={{ title: t('My services', 'Layanan saya') }} /><Notice error={error} notice={notice} />
    {editing ? <Card><H2>{editing === 'new' ? t('New service listing', 'Listing layanan baru') : t('Edit listing', 'Ubah listing')}</H2>
      {editing === 'new' ? <><Body muted>{t('Persona', 'Persona')}</Body>{choice('role_id', myRoles.length ? myRoles : ROLES, roleLabel)}</> : null}
      <Field label={t('Title', 'Judul')} value={form.title} onChangeText={set('title')} />
      <Field label={t('Summary (20–500 characters)', 'Ringkasan (20–500 karakter)')} value={form.summary} onChangeText={set('summary')} multiline />
      <Field label={t('Description', 'Deskripsi')} value={form.description} onChangeText={set('description')} multiline />
      <Field label={t('Service scope', 'Cakupan layanan')} value={form.service_scope} onChangeText={set('service_scope')} multiline />
      <Field label={t('Exclusions (optional)', 'Pengecualian (opsional)')} value={form.exclusions} onChangeText={set('exclusions')} multiline />
      <Field label={t('Capacity units', 'Unit kapasitas')} value={form.capacity_units} onChangeText={set('capacity_units')} keyboardType="number-pad" />
      {choice('capacity_period', ['day', 'week', 'month'] as const, (o) => o === 'day' ? t('per day', 'per hari') : o === 'week' ? t('per week', 'per minggu') : t('per month', 'per bulan'))}
      {choice('availability_status', ['available', 'limited', 'unavailable'] as const, (o) => o === 'available' ? t('Available', 'Tersedia') : o === 'limited' ? t('Limited', 'Terbatas') : t('Unavailable', 'Tidak tersedia'))}
      <Field label={t('Response time (hours)', 'Waktu respons (jam)')} value={form.sla_response_hours} onChangeText={set('sla_response_hours')} keyboardType="number-pad" />
      <Button disabled={busy} label={t('Save', 'Simpan')} onPress={() => void save()} /><Button variant="secondary" label={t('Cancel', 'Batal')} onPress={() => setEditing(null)} /></Card>
      : <Button label={t('New service listing', 'Listing layanan baru')} onPress={() => { setForm({ ...EMPTY, role_id: myRoles[0] || 'freelancer_contributor' }); setEditing('new'); }} />}
    {!items ? <Loading /> : items.length === 0 ? <Empty text={t('No service listings yet.', 'Belum ada listing layanan.')} /> : items.map((l) => <Card key={l.id}>
      <Pill value={l.status} /><H2>{l.title}</H2><Body muted>{roleLabel(l.role_id)} · {l.capacity_units}/{l.capacity_period}</Body><Body>{l.summary}</Body>
      {l.review_reason ? <Body muted>{t('Moderator note', 'Catatan moderator')}: {l.review_reason}</Body> : null}
      {['draft', 'changes_requested'].includes(l.status) ? <>
        <Button variant="secondary" label={t('Edit', 'Ubah')} onPress={() => { setForm({ ...l, capacity_units: String(l.capacity_units), sla_response_hours: String(l.sla_response_hours) }); setEditing(l.id); }} />
        <Button disabled={busy} label={t('Submit for moderation', 'Kirim untuk moderasi')} onPress={() => void run(() => api('/freelancer/services/' + l.id + '/submit', { method: 'POST', body: {} }), t('Submitted for moderation.', 'Dikirim untuk moderasi.'))} /></> : null}
      {l.status !== 'archived' ? <Button variant="accent" disabled={busy} label={t('Archive', 'Arsipkan')} onPress={() => void run(() => api('/freelancer/services/' + l.id + '/archive', { method: 'POST', body: {} }), t('Listing archived.', 'Listing diarsipkan.'))} /> : null}
    </Card>)}
  </Screen>;
}
