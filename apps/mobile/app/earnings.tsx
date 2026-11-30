// Phase 08 (ADR-0003): freelancer payouts. International = Stripe Connect onboarding; Indonesia = Midtrans Iris beneficiary.
// Payable amounts come only from accepted milestones (Phase 11); nothing is shown as payable before that.
import { useCallback, useEffect, useState } from 'react';
import { Stack } from 'expo-router';
import { Linking, View } from 'react-native';
import { useApi } from '../src/api';
import { Body, Button, Card, Field, H2, Loading, Notice, Pill, Screen, formatMinor } from '../src/ui';

type Region = 'international' | 'indonesia';
type Account = { id: string; status: string; display_hint: string };
type Eligibility = { payable_minor: number; payout_pending_minor: number; currency: string; reason: string | null };

export default function Earnings() {
  const api = useApi();
  const [region, setRegion] = useState<Region>('international'); const [accounts, setAccounts] = useState<Account[] | null>(null); const [configured, setConfigured] = useState(false);
  const [elig, setElig] = useState<Eligibility | null>(null); const [bank, setBank] = useState({ account_name: '', bank_code: '', account_number: '' });
  const [error, setError] = useState(''); const [notice, setNotice] = useState('');
  const load = useCallback(async (r: Region) => {
    try {
      const [a, e] = await Promise.all([api<{ items: Account[]; provider_configured: boolean }>('/payments/' + r + '/payout-accounts'), api<Eligibility>('/payments/' + r + '/payouts/eligibility')]);
      setAccounts(a.items || []); setConfigured(a.provider_configured); setElig(e); setError('');
    } catch (err) { setError(err instanceof Error ? err.message : 'Unable to load earnings'); }
  }, [api]);
  useEffect(() => { void load(region); }, [load, region]);
  const switchRegion = (r: Region) => { if (r !== region) { setAccounts(null); setElig(null); setRegion(r); } };
  const onboard = async () => { try { const r = await api<{ onboarding_url: string }>('/payments/international/payout-accounts/onboarding', { method: 'POST', body: {} }); await Linking.openURL(r.onboarding_url); } catch (e) { setError(e instanceof Error ? e.message : 'Onboarding failed'); } };
  const saveBank = async () => { setError(''); try { await api('/payments/indonesia/payout-accounts/beneficiary', { method: 'POST', body: bank }); setNotice('Payout account saved with Midtrans Iris.'); await load(region); } catch (e) { setError(e instanceof Error ? e.message : 'Unable to save payout account'); } };
  return <Screen title="Earnings & Payouts" subtitle="Service, admin and transaction fees are borne by the freelancer and deducted from the gross amount.">
    <Stack.Screen options={{ title: 'Earnings' }} />
    <View style={{ flexDirection: 'row', gap: 8 }}>{(['international', 'indonesia'] as const).map((r) => <View key={r} style={{ flex: 1 }}><Button variant={region === r ? 'primary' : 'secondary'} label={r === 'international' ? 'Stripe · USD' : 'Midtrans · IDR'} onPress={() => switchRegion(r)} /></View>)}</View>
    <Notice error={error} notice={notice} />
    {!elig || !accounts ? <Loading /> : <>
      <Card><H2>Payable</H2><Body>{formatMinor(elig.payable_minor, elig.currency)}</Body>{elig.reason ? <Body muted>{elig.reason}</Body> : null}</Card>
      <Card><H2>Payout account</H2>
        {accounts.map((a) => <View key={a.id} style={{ flexDirection: 'row', justifyContent: 'space-between', alignItems: 'center' }}><Body>{a.display_hint}</Body><Pill value={a.status} /></View>)}
        {!configured ? <Body muted>{region === 'international' ? 'Stripe' : 'Midtrans Iris'} is not configured yet; payout setup is unavailable.</Body>
          : region === 'international' ? <Button label={accounts.length ? 'Continue Stripe onboarding' : 'Set up Stripe payouts'} onPress={() => void onboard()} />
          : <><Field label="Account holder name" value={bank.account_name} onChangeText={(v) => setBank({ ...bank, account_name: v })} />
            <Field label="Bank code (e.g. bca, mandiri)" value={bank.bank_code} autoCapitalize="none" onChangeText={(v) => setBank({ ...bank, bank_code: v.toLowerCase() })} />
            <Field label="Account number" value={bank.account_number} keyboardType="number-pad" onChangeText={(v) => setBank({ ...bank, account_number: v })} />
            <Button label="Save payout account" disabled={bank.account_name.length < 3 || bank.bank_code.length < 2 || bank.account_number.length < 6} onPress={() => void saveBank()} />
            <Body muted>Bank details are stored by Midtrans Iris; EgvoX keeps only a masked hint.</Body></>}
      </Card></>}
  </Screen>;
}
