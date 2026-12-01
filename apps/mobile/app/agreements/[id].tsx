import { useCallback, useEffect, useState } from 'react';
import { Stack, router, useLocalSearchParams } from 'expo-router';
import { useApi } from '../../src/api';
import { Body, Button, Card, H2, Loading, Notice, Pill, Screen, formatMinor } from '../../src/ui';
import { useI18n } from '../../src/i18n';

type Agreement = { id: string; status: string; terms_sha256: string; offer_version: number; viewer_role: 'recruiter' | 'freelancer'; recruiter_confirmed_at: string | null; freelancer_confirmed_at: string | null; work_order_id: string | null; terms: Record<string, unknown>; fees: { currency: string; freelancer_net_minor: number; recruiter_total_minor: number } };

export default function AgreementScreen() {
  const { id } = useLocalSearchParams<{ id: string }>();
  const api = useApi(); const { t } = useI18n();
  const [a, setA] = useState<Agreement | null>(null); const [error, setError] = useState('');
  const load = useCallback(async () => { try { setA(await api<Agreement>('/agreements/' + id)); } catch (e) { setError(e instanceof Error ? e.message : t('Agreement not found', 'Perjanjian tidak ditemukan')); } }, [api, id, t]);
  useEffect(() => { void load(); }, [load]);
  if (!a) return <Screen><Notice error={error} />{!error && <Loading />}</Screen>;
  const mine = a.viewer_role === 'freelancer' ? a.freelancer_confirmed_at : a.recruiter_confirmed_at;
  return <Screen title={t('Agreement', 'Perjanjian')} subtitle={t('Offer v', 'Penawaran v') + a.offer_version}>
    <Stack.Screen options={{ title: t('Agreement', 'Perjanjian') }} /><Pill value={a.status} /><Notice error={error} />
    <Card><Body>{String(a.terms.scope || '')}</Body><Body muted>SHA-256 {a.terms_sha256}</Body>
      <Body>{a.viewer_role === 'freelancer' ? t('Net payout ', 'Pembayaran neto ') + formatMinor(a.fees.freelancer_net_minor, a.fees.currency) : t('Recruiter total ', 'Total perekrut ') + formatMinor(a.fees.recruiter_total_minor, a.fees.currency)}</Body></Card>
    <Card><H2>{t('Confirmation', 'Konfirmasi')}</H2><Body>{t('Recruiter', 'Perekrut')}: {a.recruiter_confirmed_at ? t('confirmed', 'terkonfirmasi') : t('pending', 'tertunda')} · Freelancer: {a.freelancer_confirmed_at ? t('confirmed', 'terkonfirmasi') : t('pending', 'tertunda')}</Body>
      {a.status === 'signature_pending' && !mine ? <Button label={t('I confirm these terms', 'Saya mengonfirmasi ketentuan ini')} onPress={async () => { try { await api('/agreements/' + a.id + '/confirm', { method: 'POST', body: {}, idempotent: true }); await load(); } catch (e) { setError(e instanceof Error ? e.message : t('Confirmation failed', 'Konfirmasi gagal')); } }} /> : null}
      {a.work_order_id ? <Button label={t('Open Work Order', 'Buka Work Order')} onPress={() => router.push(`/work-orders/${a.work_order_id}` as never)} /> : null}</Card>
  </Screen>;
}
