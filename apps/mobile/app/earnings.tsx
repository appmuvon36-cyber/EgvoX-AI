// Phase 08 (ADR-0003): freelancer payouts. International = Stripe Connect onboarding; Indonesia = Midtrans Iris beneficiary.
// Payable amounts come only from accepted milestones (Phase 11); nothing is shown as payable before that.
import { useCallback, useEffect, useState } from 'react';
import { Stack } from 'expo-router';
import { Linking, View } from 'react-native';
import { useApi } from '../src/api';
import { Body, Button, Card, Field, H2, Loading, Notice, Pill, Screen, formatMinor } from '../src/ui';
import { useI18n } from '../src/i18n';

type Region = 'international' | 'indonesia';
type Account = { id: string; status: string; display_hint: string };
type Eligibility = { payable_minor: number; payout_pending_minor: number; currency: string; reason: string | null };

export default function Earnings() {
  const api = useApi(); const { t } = useI18n();
  const [region, setRegion] = useState<Region>('international'); const [accounts, setAccounts] = useState<Account[] | null>(null); const [configured, setConfigured] = useState(false);
  const [elig, setElig] = useState<Eligibility | null>(null); const [bank, setBank] = useState({ account_name: '', bank_code: '', account_number: '' });
  const [error, setError] = useState(''); const [notice, setNotice] = useState('');
  const load = useCallback(async (r: Region) => {
    try {
      const [a, e] = await Promise.all([api<{ items: Account[]; provider_configured: boolean }>('/payments/' + r + '/payout-accounts'), api<Eligibility>('/payments/' + r + '/payouts/eligibility')]);
      setAccounts(a.items || []); setConfigured(a.provider_configured); setElig(e); setError('');
    } catch (err) { setError(err instanceof Error ? err.message : t('Unable to load earnings', 'Tidak dapat memuat pendapatan')); }
  }, [api, t]);
  useEffect(() => { void load(region); }, [load, region]);
  const switchRegion = (r: Region) => { if (r !== region) { setAccounts(null); setElig(null); setRegion(r); } };
  const onboard = async () => { try { const r = await api<{ onboarding_url: string }>('/payments/international/payout-accounts/onboarding', { method: 'POST', body: {} }); await Linking.openURL(r.onboarding_url); } catch (e) { setError(e instanceof Error ? e.message : t('Onboarding failed', 'Onboarding gagal')); } };
  const saveBank = async () => { setError(''); try { await api('/payments/indonesia/payout-accounts/beneficiary', { method: 'POST', body: bank }); setNotice(t('Payout account saved with Midtrans Iris.', 'Rekening payout tersimpan di Midtrans Iris.')); await load(region); } catch (e) { setError(e instanceof Error ? e.message : t('Unable to save payout account', 'Tidak dapat menyimpan rekening payout')); } };
  return <Screen title={t('Earnings & Payouts', 'Pendapatan & Payout')} subtitle={t('Service, admin and transaction fees are borne by the freelancer and deducted from the gross amount.', 'Biaya layanan, admin, dan transaksi ditanggung freelancer dan dipotong dari nilai bruto.')}>
    <Stack.Screen options={{ title: t('Earnings', 'Pendapatan') }} />
    <View style={{ flexDirection: 'row', gap: 8 }}>{(['international', 'indonesia'] as const).map((r) => <View key={r} style={{ flex: 1 }}><Button variant={region === r ? 'primary' : 'secondary'} label={r === 'international' ? 'Stripe · USD' : 'Midtrans · IDR'} onPress={() => switchRegion(r)} /></View>)}</View>
    <Notice error={error} notice={notice} />
    {!elig || !accounts ? <Loading /> : <>
      <Card><H2>{t('Payable', 'Dapat dicairkan')}</H2><Body>{formatMinor(elig.payable_minor, elig.currency)}</Body>{elig.reason ? <Body muted>{elig.reason}</Body> : null}</Card>
      <Card><H2>{t('Payout account', 'Rekening payout')}</H2>
        {accounts.map((a) => <View key={a.id} style={{ flexDirection: 'row', justifyContent: 'space-between', alignItems: 'center' }}><Body>{a.display_hint}</Body><Pill value={a.status} /></View>)}
        {!configured ? <Body muted>{region === 'international' ? 'Stripe' : 'Midtrans Iris'}{t(' is not configured yet; payout setup is unavailable.', ' belum dikonfigurasi; pengaturan payout tidak tersedia.')}</Body>
          : region === 'international' ? <Button label={accounts.length ? t('Continue Stripe onboarding', 'Lanjutkan onboarding Stripe') : t('Set up Stripe payouts', 'Atur payout Stripe')} onPress={() => void onboard()} />
          : <><Field label={t('Account holder name', 'Nama pemilik rekening')} value={bank.account_name} onChangeText={(v) => setBank({ ...bank, account_name: v })} />
            <Field label={t('Bank code (e.g. bca, mandiri)', 'Kode bank (mis. bca, mandiri)')} value={bank.bank_code} autoCapitalize="none" onChangeText={(v) => setBank({ ...bank, bank_code: v.toLowerCase() })} />
            <Field label={t('Account number', 'Nomor rekening')} value={bank.account_number} keyboardType="number-pad" onChangeText={(v) => setBank({ ...bank, account_number: v })} />
            <Button label={t('Save payout account', 'Simpan rekening payout')} disabled={bank.account_name.length < 3 || bank.bank_code.length < 2 || bank.account_number.length < 6} onPress={() => void saveBank()} />
            <Body muted>{t('Bank details are stored by Midtrans Iris; EgvoX keeps only a masked hint.', 'Data bank disimpan oleh Midtrans Iris; EgvoX hanya menyimpan petunjuk yang disamarkan.')}</Body></>}
      </Card></>}
  </Screen>;
}
