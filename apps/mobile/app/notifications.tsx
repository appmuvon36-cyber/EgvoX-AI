import { useCallback, useEffect, useState } from 'react';
import { Stack } from 'expo-router';
import { useApi } from '../src/api';
import { Body, Card, Empty, H2, Loading, Notice, Screen } from '../src/ui';

type Item = { id: string; title: string; body: string; read_at: string | null; created_at: string };

export default function Notifications() {
  const api = useApi();
  const [items, setItems] = useState<Item[] | null>(null); const [error, setError] = useState('');
  const load = useCallback(async () => { try { setItems((await api<{ items: Item[] }>('/notifications')).items); } catch (e) { setError(e instanceof Error ? e.message : 'Unable to load notifications'); } }, [api]);
  useEffect(() => { void load(); }, [load]);
  return <Screen title="Notifications" subtitle="System notifications only — no messaging."><Stack.Screen options={{ title: 'Notifications' }} /><Notice error={error} />
    {!items ? <Loading /> : items.length === 0 ? <Empty text="No notifications yet." /> : items.map((n) => <Card key={n.id} onPress={n.read_at ? undefined : async () => { try { await api('/notifications/' + n.id + '/read', { method: 'POST', body: {} }); await load(); } catch { /* keep unread on failure */ } }}>
      <H2>{n.title}{n.read_at ? '' : ' •'}</H2><Body>{n.body}</Body><Body muted>{new Date(n.created_at).toLocaleString()}</Body></Card>)}
  </Screen>;
}
