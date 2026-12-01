import { useCallback, useEffect, useState } from 'react';
import { Stack, router, useLocalSearchParams } from 'expo-router';
import { View } from 'react-native';
import { useApi } from '../../src/api';
import { Body, Button, Card, Field, H2, Loading, Notice, Pill, Screen, formatMinor } from '../../src/ui';
import { useI18n } from '../../src/i18n';

type Version = { version_number: number; author_role: string; terms: Record<string, any>; currency: string; freelancer_gross_minor: number; platform_fee_minor: number; platform_fee_payer: string; admin_fee_minor?: number | null; transaction_fee_minor?: number | null; processing_fee_minor: number; withholding_minor: number; recruiter_total_minor: number; freelancer_net_minor: number };
type Offer = { id: string; status: string; current_version: number; currency: string; project_title: string; vendor_name: string; viewer_role: 'recruiter' | 'freelancer'; latest_version?: Version;
  clarifications: { id: string; asked_role: string; topic: string; question: string; answer: string | null }[]; agreement: { id: string } | null; eligibility_checks?: { result: string; reasons: string[] }[] };

export default function OfferDetail() {
  const { id } = useLocalSearchParams<{ id: string }>();
  const api = useApi(); const { t: tr } = useI18n();
  const [o, setO] = useState<Offer | null>(null); const [error, setError] = useState(''); const [notice, setNotice] = useState('');
  const [question, setQuestion] = useState(''); const [reason, setReason] = useState(''); const [revisions, setRevisions] = useState(''); const [answer, setAnswer] = useState<Record<string, string>>({});
  const load = useCallback(async () => { try { setO(await api<Offer>('/recruitment/offers/' + id)); } catch (e) { setError(e instanceof Error ? e.message : tr('Offer not found', 'Penawaran tidak ditemukan')); } }, [api, id, tr]);
  useEffect(() => { void load(); }, [load]);
  const act = async (path: string, body: unknown = {}, idempotent = false, ok = '') => { setError(''); setNotice(''); try { await api('/recruitment/offers/' + id + path, { method: 'POST', body, idempotent }); setNotice(ok); await load(); } catch (e) { setError(e instanceof Error ? e.message : tr('Action failed', 'Aksi gagal')); } };
  if (!o) return <Screen><Notice error={error} />{!error && <Loading />}</Screen>;
  const v = o.latest_version; const t = v?.terms || {}; const recruiter = o.viewer_role === 'recruiter';
  const row = (label: string, amount: number) => <View key={label} style={{ flexDirection: 'row', justifyContent: 'space-between' }}><Body>{label}</Body><Body>{formatMinor(amount, o.currency)}</Body></View>;
  return <Screen title={o.project_title} subtitle={`${o.vendor_name} · v${o.current_version}`}>
    <Stack.Screen options={{ title: tr('Offer', 'Penawaran') }} />
    <Pill value={o.status} /><View style={{ height: 12 }} />
    <Notice error={error} notice={notice} />
    {recruiter && o.eligibility_checks?.[0]?.result === 'failed' ? <Notice error={tr('Last send blocked (fail-closed): ', 'Pengiriman terakhir diblokir (fail-closed): ') + o.eligibility_checks[0].reasons.join(', ')} /> : null}
    <Card><H2>{tr('Terms', 'Ketentuan')} · v{v?.version_number} ({v?.author_role === 'recruiter' ? tr('recruiter', 'perekrut') : 'freelancer'})</H2><Body>{String(t.scope || '')}</Body><Body muted>{String(t.volume)} {String(t.units)} · {String(t.price_basis)} · {tr('deadline', 'tenggat')} {t.deadline ? new Date(String(t.deadline)).toLocaleDateString() : '—'} · {tr('revisions', 'revisi')} {String(t.revision_limit)}</Body>
      {(t.milestones || []).map((m: { title: string; amount_minor: number }, i: number) => <View key={i}>{row(m.title, m.amount_minor)}</View>)}</Card>
    {v ? <Card><H2>{tr('Fee disclosure', 'Rincian biaya')}</H2>{row(tr('Gross (paid by recruiter)', 'Bruto (dibayar perekrut)'), v.freelancer_gross_minor)}{v.platform_fee_payer === 'freelancer' ? <>{row(tr('EgvoX service fee', 'Biaya layanan EgvoX'), v.platform_fee_minor)}{row(tr('Admin fee', 'Biaya admin'), v.admin_fee_minor ?? 0)}{row(tr('Transaction fee', 'Biaya transaksi'), v.transaction_fee_minor ?? 0)}</> : <>{row(tr('Platform fee', 'Biaya platform') + ` (${v.platform_fee_payer})`, v.platform_fee_minor)}{row(tr('Processing fee', 'Biaya pemrosesan'), v.processing_fee_minor)}</>}{row(tr('Tax / withholding', 'Pajak / withholding'), v.withholding_minor)}{row(tr('Recruiter total', 'Total perekrut'), v.recruiter_total_minor)}{row(tr('Freelancer net', 'Neto freelancer'), v.freelancer_net_minor)}{v.platform_fee_payer === 'freelancer' ? <Body muted>{tr('All fees are borne by the freelancer and deducted from the gross amount.', 'Seluruh biaya ditanggung freelancer dan dipotong dari nilai bruto.')}</Body> : null}</Card> : null}
    <Card><H2>{tr('Actions', 'Aksi')}</H2>
      {recruiter && o.status === 'draft' ? <Button label={tr('Send binding offer', 'Kirim penawaran mengikat')} onPress={() => void act('/send', {}, true, tr('Offer sent.', 'Penawaran terkirim.'))} /> : null}
      {recruiter && o.status === 'countered' ? <Button label={tr('Accept counteroffer', 'Terima counteroffer')} onPress={() => void act('/accept', {}, true, tr('Counteroffer accepted.', 'Counteroffer diterima.'))} /> : null}
      {recruiter && ['draft', 'sent', 'viewed', 'countered'].includes(o.status) ? <Button variant="secondary" label={tr('Withdraw offer', 'Tarik penawaran')} onPress={() => void act('/withdraw', { reason: 'Withdrawn by recruiter' }, false, tr('Offer withdrawn.', 'Penawaran ditarik.'))} /> : null}
      {!recruiter && ['sent', 'viewed'].includes(o.status) ? <>
        <Button label={tr('Accept offer', 'Terima penawaran')} onPress={() => void act('/accept', {}, true, tr('Offer accepted. Confirm the agreement.', 'Penawaran diterima. Konfirmasi perjanjiannya.'))} />
        <Button variant="secondary" label={tr('Reject', 'Tolak')} onPress={() => void act('/reject', { reason: 'Declined by freelancer' }, false, tr('Offer rejected.', 'Penawaran ditolak.'))} />
        <View style={{ marginTop: 12 }}><Body muted>{tr('Counteroffer (revision limit). Price and milestone counters are available in the Web PWA.', 'Counteroffer (batas revisi). Counter harga dan milestone tersedia di Web PWA.')}</Body>
          <Field label={tr('New revision limit', 'Batas revisi baru')} value={revisions} onChangeText={setRevisions} keyboardType="number-pad" />
          <Field label={tr('Reason', 'Alasan')} value={reason} onChangeText={setReason} />
          <Button variant="secondary" label={tr('Submit counteroffer', 'Kirim counteroffer')} disabled={!revisions || reason.trim().length < 5} onPress={() => void act('/counteroffers', { revision_limit: Number(revisions), reason }, false, tr('Counteroffer submitted.', 'Counteroffer terkirim.'))} /></View></> : null}
      {o.agreement ? <Button label={tr('Open agreement', 'Buka perjanjian')} onPress={() => router.push(`/agreements/${o.agreement?.id}` as never)} /> : null}
      {recruiter ? <Body muted>{tr('Offer authoring and revisions are done in the Web PWA.', 'Penyusunan dan revisi penawaran dilakukan di Web PWA.')}</Body> : null}
    </Card>
    <Card><H2>{tr('Structured clarifications', 'Klarifikasi terstruktur')}</H2>
      {o.clarifications.map((c) => <View key={c.id} style={{ marginBottom: 8 }}><Body>[{c.topic}] {c.question}</Body>{c.answer ? <Body muted>→ {c.answer}</Body> : c.asked_role !== o.viewer_role ? <>
        <Field label={tr('Answer', 'Jawaban')} value={answer[c.id] || ''} onChangeText={(x) => setAnswer({ ...answer, [c.id]: x })} />
        <Button variant="secondary" label={tr('Answer', 'Jawab')} onPress={async () => { try { await api('/recruitment/clarifications/' + c.id + '/answer', { method: 'POST', body: { answer: answer[c.id] || '' } }); await load(); } catch (e) { setError(e instanceof Error ? e.message : tr('Answer failed', 'Gagal menjawab')); } }} /></> : null}</View>)}
      {['sent', 'viewed', 'countered'].includes(o.status) ? <><Field label={tr('Question (scope)', 'Pertanyaan (cakupan)')} value={question} onChangeText={setQuestion} /><Button variant="secondary" label={tr('Request clarification', 'Minta klarifikasi')} disabled={question.trim().length < 5} onPress={async () => { await act('/clarifications', { topic: 'scope', question }); setQuestion(''); }} /></> : null}
    </Card>
  </Screen>;
}
