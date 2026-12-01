import { useCallback, useEffect, useState } from 'react';
import { Linking } from 'react-native';
import { Stack } from 'expo-router';
import { useApi } from '../src/api';
import { useI18n } from '../src/i18n';
import { Body, Button, Card, Empty, H2, Loading, Notice, Pill, Screen, formatMinor } from '../src/ui';

// PRD §8.4: mobile supports task notifications, simple status and review follow-up; labeling happens on desktop/tablet.
type Task = { id: string; status: string; start_ms: number; end_ms: number; due_at: string | null; project_title: string; media_title: string | null; role: string;
  revision_count: number; revision_limit: number; payment_status: string | null; net_minor: number | null; currency: string | null };

export default function AnnotationTasks() {
  const api = useApi(); const { t, webUrl } = useI18n();
  const [items, setItems] = useState<Task[] | null>(null); const [error, setError] = useState('');
  const load = useCallback(async () => { try { setItems((await api<{ items: Task[] }>('/freelancer/annotation-tasks')).items); } catch (e) { setError(e instanceof Error ? e.message : t('Unable to load tasks', 'Tidak dapat memuat tugas')); } }, [api, t]);
  useEffect(() => { void load(); }, [load]);
  const sec = (ms: number) => Math.round(ms / 1000) + 's';
  return <Screen title={t('Annotation tasks', 'Tugas anotasi')} subtitle={t('Status and payouts. Labeling is done in the desktop workspace.', 'Status dan pembayaran. Pelabelan dilakukan di workspace desktop.')}>
    <Stack.Screen options={{ title: t('Annotation', 'Anotasi') }} /><Notice error={error} />
    {!items ? <Loading /> : items.length === 0 ? <Empty text={t('No annotation tasks yet.', 'Belum ada tugas anotasi.')} /> : items.map((x) => <Card key={x.id}>
      <Pill value={x.status} /><H2>{x.project_title}</H2>
      <Body muted>{x.media_title || '—'} · {sec(x.start_ms)}–{sec(x.end_ms)} · {x.role === 'annotator' ? t('annotator', 'annotator') : t('reviewer', 'reviewer')} · {t('revisions', 'revisi')} {x.revision_count}/{x.revision_limit}</Body>
      {x.payment_status ? <Body>{x.payment_status}{x.net_minor ? ' · ' + formatMinor(x.net_minor, x.currency || 'USD') + ' net' : ''}</Body> : null}
      <Button variant="secondary" label={t('Open in desktop workspace', 'Buka di workspace desktop')} onPress={() => void Linking.openURL(webUrl('/annotation/tasks/' + x.id))} /></Card>)}
  </Screen>;
}
