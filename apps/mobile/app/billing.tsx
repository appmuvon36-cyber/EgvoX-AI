// Phase 08 (ADR-0003): Vendor Recruitment Balance on the same FastAPI contracts as the Web PWA /billing page.
// The payment region (International = Stripe/USD, Indonesia = Midtrans/IDR) is bound server-side to the organization.
import { useCallback, useEffect, useState } from 'react';
import { Stack } from 'expo-router';
import { Linking, View } from 'react-native';
import { useApi } from '../src/api';
import { useProfile } from '../src/profile';
import { Body, Button, Card, Empty, Field, H2, Loading, Notice, Pill, Screen, formatMinor, toMinor } from '../src/ui';
import { useI18n } from '../src/i18n';

type Profile = { region: 'international' | 'indonesia'; provider: 'stripe' | 'midtrans'; currency: 'USD' | 'IDR'; provider_configured: boolean; notice: string };
type Balance = { available_minor: number; reserved_minor: number; committed_minor: number; pending_topups_minor: number; pending_note: string };
type Topup = { id: string; provider_order_id: string; currency: string; amount_minor: number; status: string; created_at: string };
type Invoice = { id: string; number: string; currency: string; total_minor: number; issued_at: string };

export default function Billing() {
  const api = useApi(); const { profile: me } = useProfile(); const orgId = me?.vendorOrgId; const { t } = useI18n();
  const [p, setP] = useState<Profile | null>(null); const [b, setB] = useState<Balance | null>(null); const [topups, setTopups] = useState<Topup[]>([]); const [invoices, setInvoices] = useState<Invoice[]>([]);
  const [amount, setAmount] = useState(''); const [error, setError] = useState(''); const [notice, setNotice] = useState(''); const [busy, setBusy] = useState(false); const [refreshing, setRefreshing] = useState(false);
  const load = useCallback(async () => {
    if (!orgId) return;
    try {
      const prof = await api<Profile>('/payments/billing-profile?organization_id=' + orgId); const base = '/payments/' + prof.region;
      const [bal, t, i] = await Promise.all([api<Balance>(base + '/balance?organization_id=' + orgId), api<{ items: Topup[] }>(base + '/topups?organization_id=' + orgId), api<{ items: Invoice[] }>(base + '/invoices?organization_id=' + orgId)]);
      setP(prof); setB(bal); setTopups(t.items || []); setInvoices(i.items || []); setError('');
    } catch (e) { setError(e instanceof Error ? e.message : t('Unable to load billing', 'Tidak dapat memuat penagihan')); }
  }, [api, orgId, t]);
  useEffect(() => { void load(); }, [load]);
  const topup = async () => {
    if (!p || !orgId) return; const minor = toMinor(amount, p.currency);
    if (minor === null) { setError(p.currency === 'IDR' ? t('Enter whole rupiah.', 'Masukkan rupiah penuh.') : t('Invalid amount.', 'Nominal tidak valid.')); return; }
    setBusy(true); setError('');
    try {
      const r = await api<{ checkout_url: string | null; notice: string }>('/payments/' + p.region + '/topups?organization_id=' + orgId, { method: 'POST', body: { amount_minor: minor }, idempotent: true });
      setNotice(r.notice); setAmount(''); if (r.checkout_url) await Linking.openURL(r.checkout_url); await load();
    } catch (e) { setError(e instanceof Error ? e.message : t('Top-up failed', 'Top-up gagal')); } finally { setBusy(false); }
  };
  if (!me) return <Screen><Loading /></Screen>;
  if (!orgId) return <Screen title={t('Billing', 'Penagihan')}><Empty text={t('Billing is available to Vendor organizations only.', 'Penagihan hanya tersedia untuk organisasi Vendor.')} /></Screen>;
  const cur = p?.currency || 'USD';
  const stat = (label: string, v: number) => <View key={label} style={{ flexDirection: 'row', justifyContent: 'space-between' }}><Body>{label}</Body><Body>{formatMinor(v, cur)}</Body></View>;
  return <Screen title="Recruitment Balance" subtitle={p ? (p.region === 'indonesia' ? 'Indonesia · Midtrans · IDR' : 'International · Stripe · USD') : undefined} refreshing={refreshing} onRefresh={async () => { setRefreshing(true); await load(); setRefreshing(false); }}>
    <Stack.Screen options={{ title: t('Billing', 'Penagihan') }} />
    <Notice error={error} notice={notice} />
    {!p ? <Loading /> : <>
      <Card><H2>{t('Balance', 'Saldo')}</H2>{b ? <>{stat(t('Available (settled)', 'Tersedia (settle)'), b.available_minor)}{stat(t('Reserved for offers', 'Direservasi untuk penawaran'), b.reserved_minor)}{stat(t('Committed to Work Orders', 'Dikomit ke Work Order'), b.committed_minor)}{stat(t('Pending top-ups (not funds)', 'Top-up tertunda (bukan dana)'), b.pending_topups_minor)}<Body muted>{b.pending_note}</Body></> : <Loading />}</Card>
      <Card><H2>{t('Top up via ', 'Top up melalui ')}{p.provider === 'stripe' ? 'Stripe' : 'Midtrans'}</H2>
        {!p.provider_configured ? <Body muted>{t('The payment provider for this region is not configured yet. Top-ups are disabled; no payment is simulated.', 'Penyedia pembayaran untuk wilayah ini belum dikonfigurasi. Top-up dinonaktifkan; tidak ada pembayaran yang disimulasikan.')}</Body> : <>
          <Field label={`${t('Amount', 'Nominal')} (${cur})${cur === 'IDR' ? t(' — whole rupiah, min. 50,000', ' — rupiah penuh, min. 50.000') : t(' — min. 10.00', ' — min. 10.00')}`} value={amount} onChangeText={setAmount} keyboardType="decimal-pad" />
          <Button label={busy ? '…' : t('Continue to payment', 'Lanjut ke pembayaran')} disabled={busy || !amount} onPress={() => void topup()} />
          <Body muted>{t("The balance updates only after the provider's verified settlement notification. Returning from the payment page does not add funds.", 'Saldo hanya bertambah setelah notifikasi settlement terverifikasi dari penyedia. Kembali dari halaman pembayaran tidak menambah dana.')}</Body></>}
        <Body muted>{p.notice}</Body></Card>
      <Card><H2>{t('Top-ups', 'Top-up')}</H2>{topups.length ? topups.map((t) => <View key={t.id} style={{ flexDirection: 'row', justifyContent: 'space-between', alignItems: 'center', marginTop: 6 }}><Body>{formatMinor(t.amount_minor, t.currency)} · {new Date(t.created_at).toLocaleDateString()}</Body><Pill value={t.status} /></View>) : <Body muted>{t('No top-ups yet.', 'Belum ada top-up.')}</Body>}</Card>
      <Card><H2>{t('Invoices / receipts', 'Faktur / kuitansi')}</H2>{invoices.length ? invoices.map((i) => <Body key={i.id}>{i.number} · {formatMinor(i.total_minor, i.currency)}</Body>) : <Body muted>{t('Invoices are issued after verified settlement.', 'Faktur diterbitkan setelah settlement terverifikasi.')}</Body>}</Card>
    </>}
  </Screen>;
}
