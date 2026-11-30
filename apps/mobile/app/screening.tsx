import { useCallback, useEffect, useState } from 'react';
import { Stack } from 'expo-router';
import { useApi } from '../src/api';
import { Body, Button, Card, Empty, Field, H2, Loading, Notice, Pill, Screen } from '../src/ui';

type Invitation = { id: string; project_title: string; vendor_name: string; status: string; disclaimer: string; questions: string[]; answers: Record<string, string> };

export default function Screening() {
  const api = useApi();
  const [items, setItems] = useState<Invitation[] | null>(null); const [answers, setAnswers] = useState<Record<string, Record<string, string>>>({}); const [error, setError] = useState(''); const [notice, setNotice] = useState('');
  const load = useCallback(async () => { try { setItems((await api<{ items: Invitation[] }>('/freelancer/screening-invitations')).items); } catch (e) { setError(e instanceof Error ? e.message : 'Unable to load screenings'); } }, [api]);
  useEffect(() => { void load(); }, [load]);
  const respond = async (inv: Invitation, decision: 'respond' | 'decline') => { setError(''); try { await api('/freelancer/screening-invitations/' + inv.id + '/respond', { method: 'POST', body: { decision, answers: decision === 'respond' ? answers[inv.id] || {} : {} } }); setNotice(decision === 'respond' ? 'Answers submitted.' : 'Invitation declined.'); await load(); } catch (e) { setError(e instanceof Error ? e.message : 'Response failed'); } };
  return <Screen title="Screening" subtitle="Non-binding: not a job offer. Do not include prices."><Stack.Screen options={{ title: 'Screening' }} /><Notice error={error} notice={notice} />
    {!items ? <Loading /> : items.length === 0 ? <Empty text="No screening invitations yet." /> : items.map((inv) => <Card key={inv.id}><Pill value={inv.status} /><H2>{inv.project_title}</H2><Body muted>{inv.vendor_name}</Body><Body muted>{inv.disclaimer}</Body>
      {inv.questions.map((q, i) => inv.status === 'pending'
        ? <Field key={i} label={`${i + 1}. ${q}`} value={answers[inv.id]?.[String(i)] || ''} onChangeText={(x) => setAnswers({ ...answers, [inv.id]: { ...(answers[inv.id] || {}), [String(i)]: x } })} multiline />
        : <Body key={i}>{i + 1}. {q}{inv.answers[String(i)] ? ' → ' + inv.answers[String(i)] : ''}</Body>)}
      {inv.status === 'pending' ? <><Button label="Submit answers" onPress={() => void respond(inv, 'respond')} /><Button variant="secondary" label="Decline" onPress={() => void respond(inv, 'decline')} /></> : null}</Card>)}
  </Screen>;
}
