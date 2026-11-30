import { useCallback, useEffect, useState } from 'react';
import { Stack, router, useLocalSearchParams } from 'expo-router';
import { View } from 'react-native';
import { useApi } from '../../src/api';
import { Body, Button, Card, Field, H2, Loading, Notice, Pill, Screen, formatMinor } from '../../src/ui';

type Version = { version_number: number; author_role: string; terms: Record<string, any>; currency: string; freelancer_gross_minor: number; platform_fee_minor: number; platform_fee_payer: string; admin_fee_minor?: number | null; transaction_fee_minor?: number | null; processing_fee_minor: number; withholding_minor: number; recruiter_total_minor: number; freelancer_net_minor: number };
type Offer = { id: string; status: string; current_version: number; currency: string; project_title: string; vendor_name: string; viewer_role: 'recruiter' | 'freelancer'; latest_version?: Version;
  clarifications: { id: string; asked_role: string; topic: string; question: string; answer: string | null }[]; agreement: { id: string } | null; eligibility_checks?: { result: string; reasons: string[] }[] };

export default function OfferDetail() {
  const { id } = useLocalSearchParams<{ id: string }>();
  const api = useApi();
  const [o, setO] = useState<Offer | null>(null); const [error, setError] = useState(''); const [notice, setNotice] = useState('');
  const [question, setQuestion] = useState(''); const [reason, setReason] = useState(''); const [revisions, setRevisions] = useState(''); const [answer, setAnswer] = useState<Record<string, string>>({});
  const load = useCallback(async () => { try { setO(await api<Offer>('/recruitment/offers/' + id)); } catch (e) { setError(e instanceof Error ? e.message : 'Offer not found'); } }, [api, id]);
  useEffect(() => { void load(); }, [load]);
  const act = async (path: string, body: unknown = {}, idempotent = false, ok = '') => { setError(''); setNotice(''); try { await api('/recruitment/offers/' + id + path, { method: 'POST', body, idempotent }); setNotice(ok); await load(); } catch (e) { setError(e instanceof Error ? e.message : 'Action failed'); } };
  if (!o) return <Screen><Notice error={error} />{!error && <Loading />}</Screen>;
  const v = o.latest_version; const t = v?.terms || {}; const recruiter = o.viewer_role === 'recruiter';
  const row = (label: string, amount: number) => <View key={label} style={{ flexDirection: 'row', justifyContent: 'space-between' }}><Body>{label}</Body><Body>{formatMinor(amount, o.currency)}</Body></View>;
  return <Screen title={o.project_title} subtitle={`${o.vendor_name} · v${o.current_version}`}>
    <Stack.Screen options={{ title: 'Offer' }} />
    <Pill value={o.status} /><View style={{ height: 12 }} />
    <Notice error={error} notice={notice} />
    {recruiter && o.eligibility_checks?.[0]?.result === 'failed' ? <Notice error={'Last send blocked (fail-closed): ' + o.eligibility_checks[0].reasons.join(', ')} /> : null}
    <Card><H2>Terms · v{v?.version_number} ({v?.author_role})</H2><Body>{String(t.scope || '')}</Body><Body muted>{String(t.volume)} {String(t.units)} · {String(t.price_basis)} · deadline {t.deadline ? new Date(String(t.deadline)).toLocaleDateString() : '—'} · revisions {String(t.revision_limit)}</Body>
      {(t.milestones || []).map((m: { title: string; amount_minor: number }, i: number) => <View key={i}>{row(m.title, m.amount_minor)}</View>)}</Card>
    {v ? <Card><H2>Fee disclosure</H2>{row('Gross (paid by recruiter)', v.freelancer_gross_minor)}{v.platform_fee_payer === 'freelancer' ? <>{row('EgvoX service fee', v.platform_fee_minor)}{row('Admin fee', v.admin_fee_minor ?? 0)}{row('Transaction fee', v.transaction_fee_minor ?? 0)}</> : <>{row(`Platform fee (${v.platform_fee_payer})`, v.platform_fee_minor)}{row('Processing fee', v.processing_fee_minor)}</>}{row('Tax / withholding', v.withholding_minor)}{row('Recruiter total', v.recruiter_total_minor)}{row('Freelancer net', v.freelancer_net_minor)}{v.platform_fee_payer === 'freelancer' ? <Body muted>All fees are borne by the freelancer and deducted from the gross amount.</Body> : null}</Card> : null}
    <Card><H2>Actions</H2>
      {recruiter && o.status === 'draft' ? <Button label="Send binding offer" onPress={() => void act('/send', {}, true, 'Offer sent.')} /> : null}
      {recruiter && o.status === 'countered' ? <Button label="Accept counteroffer" onPress={() => void act('/accept', {}, true, 'Counteroffer accepted.')} /> : null}
      {recruiter && ['draft', 'sent', 'viewed', 'countered'].includes(o.status) ? <Button variant="secondary" label="Withdraw offer" onPress={() => void act('/withdraw', { reason: 'Withdrawn by recruiter' }, false, 'Offer withdrawn.')} /> : null}
      {!recruiter && ['sent', 'viewed'].includes(o.status) ? <>
        <Button label="Accept offer" onPress={() => void act('/accept', {}, true, 'Offer accepted. Confirm the agreement.')} />
        <Button variant="secondary" label="Reject" onPress={() => void act('/reject', { reason: 'Declined by freelancer' }, false, 'Offer rejected.')} />
        <View style={{ marginTop: 12 }}><Body muted>Counteroffer (revision limit). Price and milestone counters are available in the Web PWA.</Body>
          <Field label="New revision limit" value={revisions} onChangeText={setRevisions} keyboardType="number-pad" />
          <Field label="Reason" value={reason} onChangeText={setReason} />
          <Button variant="secondary" label="Submit counteroffer" disabled={!revisions || reason.trim().length < 5} onPress={() => void act('/counteroffers', { revision_limit: Number(revisions), reason }, false, 'Counteroffer submitted.')} /></View></> : null}
      {o.agreement ? <Button label="Open agreement" onPress={() => router.push(`/agreements/${o.agreement?.id}` as never)} /> : null}
      {recruiter ? <Body muted>Offer authoring and revisions are done in the Web PWA (ADR-0002).</Body> : null}
    </Card>
    <Card><H2>Structured clarifications</H2>
      {o.clarifications.map((c) => <View key={c.id} style={{ marginBottom: 8 }}><Body>[{c.topic}] {c.question}</Body>{c.answer ? <Body muted>→ {c.answer}</Body> : c.asked_role !== o.viewer_role ? <>
        <Field label="Answer" value={answer[c.id] || ''} onChangeText={(x) => setAnswer({ ...answer, [c.id]: x })} />
        <Button variant="secondary" label="Answer" onPress={async () => { try { await api('/recruitment/clarifications/' + c.id + '/answer', { method: 'POST', body: { answer: answer[c.id] || '' } }); await load(); } catch (e) { setError(e instanceof Error ? e.message : 'Answer failed'); } }} /></> : null}</View>)}
      {['sent', 'viewed', 'countered'].includes(o.status) ? <><Field label="Question (scope)" value={question} onChangeText={setQuestion} /><Button variant="secondary" label="Request clarification" disabled={question.trim().length < 5} onPress={async () => { await act('/clarifications', { topic: 'scope', question }); setQuestion(''); }} /></> : null}
    </Card>
  </Screen>;
}
