import { useCallback, useEffect, useState } from 'react';
import { Linking } from 'react-native';
import { Stack } from 'expo-router';
import { useApi } from '../src/api';
import { useI18n } from '../src/i18n';
import { Body, Button, Card, Empty, Field, H2, Loading, Notice, Pill, Screen } from '../src/ui';

// Phase 17: self-service privacy requests (access, correction, deletion, restriction, objection, portability, consent
// withdrawal) against the same FastAPI contracts as the Web PWA. Export downloads open the Web workspace (file handling).
type Req = { id: string; code: string; request_type: string; status: string; due_at: string; extended_due_at: string | null; outcome_summary: string | null; export_id: string | null };
const TYPES: [string, string, string][] = [['access', 'Access to my data', 'Akses ke data saya'], ['deletion', 'Delete my account and data', 'Hapus akun dan data saya'],
  ['correction', 'Correct my data', 'Koreksi data saya'], ['portability', 'Data portability (export)', 'Portabilitas data (ekspor)'], ['restriction', 'Restrict processing', 'Batasi pemrosesan'],
  ['objection', 'Object to processing', 'Keberatan atas pemrosesan'], ['consent_withdrawal', 'Withdraw consent', 'Tarik persetujuan']];

export default function Privacy() {
  const api = useApi(); const { t, id, webUrl, locale } = useI18n();
  const [items, setItems] = useState<Req[] | null>(null); const [notice, setNotice] = useState(''); const [error, setError] = useState(''); const [ok, setOk] = useState('');
  const [type, setType] = useState('access'); const [description, setDescription] = useState('');
  const load = useCallback(async () => {
    try { const r = await api<{ items: Req[]; notice: string }>('/privacy/requests'); setItems(r.items); setNotice(r.notice); }
    catch (e) { setError(e instanceof Error ? e.message : t('Unable to load privacy requests', 'Tidak dapat memuat permintaan privasi')); setItems([]); }
  }, [api, t]);
  useEffect(() => { void load(); }, [load]);
  const submit = async () => { setError(''); setOk(''); try { await api('/privacy/requests', { method: 'POST', body: { request_type: type, jurisdiction: 'ID_PDP', description } }); setDescription(''); setOk(t('Request submitted.', 'Permintaan dikirim.')); await load(); }
    catch (e) { setError(e instanceof Error ? e.message : t('Request failed', 'Permintaan gagal')); } };
  const withdraw = async (rid: string) => { try { await api(`/privacy/requests/${rid}/withdraw`, { method: 'POST', body: {} }); await load(); } catch (e) { setError(e instanceof Error ? e.message : t('Action failed', 'Aksi gagal')); } };
  return <Screen title={t('Privacy & my data', 'Privasi & data saya')} subtitle={notice}>
    <Stack.Screen options={{ title: t('Privacy', 'Privasi') }} /><Notice error={error} notice={ok} />
    <Card><H2>{t('New request', 'Permintaan baru')}</H2>
      {TYPES.map(([v, en, idn]) => <Button key={v} variant={type === v ? 'primary' : 'secondary'} label={id ? idn : en} onPress={() => setType(v)} />)}
      <Field label={t('Describe your request', 'Jelaskan permintaan Anda')} value={description} onChangeText={setDescription} multiline />
      <Button label={t('Submit privacy request', 'Kirim permintaan privasi')} disabled={description.trim().length < 10} onPress={() => void submit()} /></Card>
    {!items ? <Loading /> : items.length === 0 ? <Empty text={t('No privacy requests yet.', 'Belum ada permintaan privasi.')} /> : items.map((r) => <Card key={r.id}>
      <Pill value={r.status} /><H2>{r.code}</H2>
      <Body muted>{(TYPES.find((x) => x[0] === r.request_type) || [r.request_type, r.request_type, r.request_type])[id ? 2 : 1]} · {t('due', 'tenggat')} {new Date(r.extended_due_at || r.due_at).toLocaleDateString(locale)}</Body>
      {r.outcome_summary ? <Body>{r.outcome_summary}</Body> : null}
      {r.export_id ? <Button variant="secondary" label={t('Download my data on the web', 'Unduh data saya di web')} onPress={() => void Linking.openURL(webUrl('/workspace?tab=settings'))} /> : null}
      {['received', 'identity_verification', 'awaiting_subject'].includes(r.status) ? <Button variant="secondary" label={t('Withdraw', 'Tarik')} onPress={() => void withdraw(r.id)} /> : null}</Card>)}
  </Screen>;
}
