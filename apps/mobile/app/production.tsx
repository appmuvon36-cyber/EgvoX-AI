import { useCallback, useEffect, useState } from 'react';
import { Linking } from 'react-native';
import { Stack } from 'expo-router';
import { useApi } from '../src/api';
import { useI18n } from '../src/i18n';
import { Body, Button, Card, Empty, H2, Loading, Notice, Pill, Screen } from '../src/ui';

// Phase 16: enterprise companion view of Official Project production — milestone gates, aggregate progress, invoices and
// deliveries from FastAPI. Paying invoices (provider checkout) and accepting deliveries (criteria review, manifests) open
// the Web workspace; individual contributors are never shown.
type Org = { id: string; kind: string; legal_name: string };
type Project = { id: string; code: string; title: string; status: string; currency: string };
type Progress = { milestones: { sequence: number; title: string; status: string }[]; progress: { collection?: { accepted_items: number } };
  billing: { invoiced_minor: number; paid_minor: number; overdue: number } };
type Delivery = { id: string; milestone_sequence: number; package_title: string | null; status: string; review_due_at: string };
type Invoice = { id: string; number: string; project_code: string; total_minor: number; currency: string; status: string; due_date: string; overdue: boolean };

const money = (v: number, c: string, locale: string) => new Intl.NumberFormat(locale, { style: 'currency', currency: c }).format(v / 100);

type CreditNote = { id: string; number: string; invoice_number: string; currency: string; amount_minor: number; status: string };

export default function EnterpriseProduction() {
  const api = useApi(); const { t, webUrl, locale } = useI18n();
  const [projects, setProjects] = useState<(Project & { progress?: Progress; deliveries?: Delivery[] })[] | null>(null);
  const [invoices, setInvoices] = useState<Invoice[]>([]); const [error, setError] = useState('');
  const [credits, setCredits] = useState<CreditNote[]>([]);
  const load = useCallback(async () => {
    try {
      const orgs = await api<{ items: Org[] }>('/organizations'); const ent = (orgs.items || []).find((o) => o.kind === 'enterprise');
      if (!ent) { setProjects([]); return; }
      await api('/organizations/' + ent.id + '/context', { method: 'POST', body: {} });
      const [p, i, c] = await Promise.all([api<{ items: Project[] }>(`/enterprise/organizations/${ent.id}/projects`), api<{ items: Invoice[] }>(`/enterprise/organizations/${ent.id}/invoices`),
        api<{ items: CreditNote[] }>(`/enterprise/organizations/${ent.id}/credit-notes`)]);
      setCredits(c.items);
      const rows = await Promise.all(p.items.map(async (x) => ({ ...x, progress: await api<Progress>(`/enterprise/projects/${x.id}/progress`),
        deliveries: (await api<{ items: Delivery[] }>(`/enterprise/projects/${x.id}/deliveries`)).items })));
      setProjects(rows); setInvoices(i.items);
    } catch (e) { setError(e instanceof Error ? e.message : t('Unable to load production', 'Tidak dapat memuat produksi')); setProjects([]); }
  }, [api, t]);
  useEffect(() => { void load(); }, [load]);
  return <Screen title={t('Official Project production', 'Produksi Official Project')} subtitle={t('Managed by EgvoX · aggregates only', 'Dikelola EgvoX · hanya agregat')}>
    <Stack.Screen options={{ title: t('Production', 'Produksi') }} /><Notice error={error} />
    {!projects ? <Loading /> : projects.length === 0 ? <Empty text={t('No Official Project yet.', 'Belum ada Official Project.')} /> : projects.map((p) => <Card key={p.id}>
      <Pill value={p.status} /><H2>{p.code} · {p.title}</H2>
      {p.progress ? <Body muted>{t('Accepted clips', 'Klip diterima')}: {p.progress.progress.collection?.accepted_items ?? 0} · {t('paid', 'lunas')} {money(p.progress.billing.paid_minor, p.currency, locale)} / {money(p.progress.billing.invoiced_minor, p.currency, locale)}</Body> : null}
      {p.progress?.milestones.map((m) => <Body key={m.sequence}>{m.sequence}. {m.title} · {m.status}</Body>)}
      {(p.deliveries || []).map((d) => <Body key={d.id}>{t('Delivery', 'Pengiriman')} · {t('gate', 'gate')} {d.milestone_sequence} · {d.package_title ?? '—'} · {d.status}</Body>)}
      <Button variant="secondary" label={t('Review deliveries on the web', 'Review pengiriman di web')} onPress={() => void Linking.openURL(webUrl('/workspace?tab=delivery'))} /></Card>)}
    {invoices.length > 0 ? <Card><H2>{t('Invoices', 'Invoice')}</H2>{invoices.map((i) => <Body key={i.id}>{i.number} · {i.project_code} · {money(i.total_minor, i.currency, locale)} · {i.status}{i.overdue ? ` · ${t('overdue', 'terlambat')}` : ''}</Body>)}
      <Button label={t('Pay on the web', 'Bayar di web')} onPress={() => void Linking.openURL(webUrl('/workspace?tab=billing'))} /></Card> : null}
    {credits.length > 0 ? <Card><H2>{t('Credit notes', 'Credit note')}</H2>{credits.map((c) => <Body key={c.id}>{c.number} · {c.invoice_number} · {money(c.amount_minor, c.currency, locale)} · {c.status}</Body>)}</Card> : null}
  </Screen>;
}
