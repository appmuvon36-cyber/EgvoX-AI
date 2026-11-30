// Phase 08 (ADR-0003): Vendor Recruitment Balance on the same FastAPI contracts as the Web PWA /billing page.
// The payment region (International = Stripe/USD, Indonesia = Midtrans/IDR) is bound server-side to the organization.
import { useCallback, useEffect, useState } from 'react';
import { Stack } from 'expo-router';
import { Linking, View } from 'react-native';
import { useApi } from '../src/api';
import { useProfile } from '../src/profile';
import { Body, Button, Card, Empty, Field, H2, Loading, Notice, Pill, Screen, formatMinor, toMinor } from '../src/ui';

type Profile = { region: 'international' | 'indonesia'; provider: 'stripe' | 'midtrans'; currency: 'USD' | 'IDR'; provider_configured: boolean; notice: string };
type Balance = { available_minor: number; reserved_minor: number; committed_minor: number; pending_topups_minor: number; pending_note: string };
type Topup = { id: string; provider_order_id: string; currency: string; amount_minor: number; status: string; created_at: string };
type Invoice = { id: string; number: string; currency: string; total_minor: number; issued_at: string };

export default function Billing() {
  const api = useApi(); const { profile: me } = useProfile(); const orgId = me?.vendorOrgId;
  const [p, setP] = useState<Profile | null>(null); const [b, setB] = useState<Balance | null>(null); const [topups, setTopups] = useState<Topup[]>([]); const [invoices, setInvoices] = useState<Invoice[]>([]);
  const [amount, setAmount] = useState(''); const [error, setError] = useState(''); const [notice, setNotice] = useState(''); const [busy, setBusy] = useState(false); const [refreshing, setRefreshing] = useState(false);
  const load = useCallback(async () => {
    if (!orgId) return;
    try {
      const prof = await api<Profile>('/payments/billing-profile?organization_id=' + orgId); const base = '/payments/' + prof.region;
      const [bal, t, i] = await Promise.all([api<Balance>(base + '/balance?organization_id=' + orgId), api<{ items: Topup[] }>(base + '/topups?organization_id=' + orgId), api<{ items: Invoice[] }>(base + '/invoices?organization_id=' + orgId)]);
      setP(prof); setB(bal); setTopups(t.items || []); setInvoices(i.items || []); setError('');
    } catch (e) { setError(e instanceof Error ? e.message : 'Unable to load billing'); }
  }, [api, orgId]);
  useEffect(() => { void load(); }, [load]);
  const topup = async () => {
    if (!p || !orgId) return; const minor = toMinor(amount, p.currency);
    if (minor === null) { setError(p.currency === 'IDR' ? 'Enter whole rupiah.' : 'Invalid amount.'); return; }
    setBusy(true); setError('');
    try {
      const r = await api<{ checkout_url: string | null; notice: string }>('/payments/' + p.region + '/topups?organization_id=' + orgId, { method: 'POST', body: { amount_minor: minor }, idempotent: true });
      setNotice(r.notice); setAmount(''); if (r.checkout_url) await Linking.openURL(r.checkout_url); await load();
    } catch (e) { setError(e instanceof Error ? e.message : 'Top-up failed'); } finally { setBusy(false); }
  };
  if (!me) return <Screen><Loading /></Screen>;
  if (!orgId) return <Screen title="Billing"><Empty text="Billing is available to Vendor organizations only." /></Screen>;
  const cur = p?.currency || 'USD';
  const stat = (label: string, v: number) => <View key={label} style={{ flexDirection: 'row', justifyContent: 'space-between' }}><Body>{label}</Body><Body>{formatMinor(v, cur)}</Body></View>;
  return <Screen title="Recruitment Balance" subtitle={p ? (p.region === 'indonesia' ? 'Indonesia · Midtrans · IDR' : 'International · Stripe · USD') : undefined} refreshing={refreshing} onRefresh={async () => { setRefreshing(true); await load(); setRefreshing(false); }}>
    <Stack.Screen options={{ title: 'Billing' }} />
    <Notice error={error} notice={notice} />
    {!p ? <Loading /> : <>
      <Card><H2>Balance</H2>{b ? <>{stat('Available (settled)', b.available_minor)}{stat('Reserved for offers', b.reserved_minor)}{stat('Committed to Work Orders', b.committed_minor)}{stat('Pending top-ups (not funds)', b.pending_topups_minor)}<Body muted>{b.pending_note}</Body></> : <Loading />}</Card>
      <Card><H2>Top up via {p.provider === 'stripe' ? 'Stripe' : 'Midtrans'}</H2>
        {!p.provider_configured ? <Body muted>The payment provider for this region is not configured yet. Top-ups are disabled; no payment is simulated.</Body> : <>
          <Field label={`Amount (${cur})${cur === 'IDR' ? ' — whole rupiah, min. 50,000' : ' — min. 10.00'}`} value={amount} onChangeText={setAmount} keyboardType="decimal-pad" />
          <Button label={busy ? '…' : 'Continue to payment'} disabled={busy || !amount} onPress={() => void topup()} />
          <Body muted>The balance updates only after the provider's verified settlement notification. Returning from the payment page does not add funds.</Body></>}
        <Body muted>{p.notice}</Body></Card>
      <Card><H2>Top-ups</H2>{topups.length ? topups.map((t) => <View key={t.id} style={{ flexDirection: 'row', justifyContent: 'space-between', alignItems: 'center', marginTop: 6 }}><Body>{formatMinor(t.amount_minor, t.currency)} · {new Date(t.created_at).toLocaleDateString()}</Body><Pill value={t.status} /></View>) : <Body muted>No top-ups yet.</Body>}</Card>
      <Card><H2>Invoices / receipts</H2>{invoices.length ? invoices.map((i) => <Body key={i.id}>{i.number} · {formatMinor(i.total_minor, i.currency)}</Body>) : <Body muted>Invoices are issued after verified settlement.</Body>}</Card>
    </>}
  </Screen>;
}
