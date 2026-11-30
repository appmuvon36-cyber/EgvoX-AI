'use client';
// Global modals mounted in the root layout. Only the Notification Center modal remains: it reads real notifications
// from FastAPI. Former proposal / recruit / top-up / report modals simulated business outcomes locally and were removed
// (AGENTS.md §4); those workflows live on their authenticated pages (applications, recruitment, Phase 08 funding).
import React, { useEffect, useState } from 'react';
import Link from 'next/link';
import { Modal } from '@/packages/design-system';
import { useAppState } from '@/lib/hooks/useAppState';
import { egvoxApi } from '@/lib/egvox-api';

type Item = { id: string; title: string; body: string; read_at: string | null; created_at: string };

export const GlobalActionModals: React.FC = () => {
  const { locale, notificationsModalOpen, setNotificationsModalOpen } = useAppState();
  const id = locale === 'id';
  const [items, setItems] = useState<Item[] | null>(null);
  const [error, setError] = useState('');
  useEffect(() => {
    if (!notificationsModalOpen) return;
    let active = true;
    egvoxApi<{ items: Item[] }>('/notifications?limit=20')
      .then((r) => { if (active) { setItems(r.items || []); setError(''); } })
      .catch((e) => { if (active) setError(e instanceof Error ? e.message : 'Unable to load notifications'); });
    return () => { active = false; };
  }, [notificationsModalOpen]);
  return <Modal open={notificationsModalOpen} onClose={() => setNotificationsModalOpen(false)} title={id ? 'Notifikasi' : 'Notifications'}>
    {error && <p role="alert" className="text-sm text-red-700">{error}</p>}
    {!error && items === null && <div className="h-20 animate-pulse rounded-xl bg-[var(--egvox-bg-subtle)]" />}
    {items && items.length === 0 && <p className="text-sm text-[var(--egvox-text-secondary)]">{id ? 'Belum ada notifikasi.' : 'No notifications yet.'}</p>}
    <ul className="space-y-2">{(items || []).map((n) => <li key={n.id} className="rounded-lg border border-[var(--egvox-border-default)] p-3 text-sm"><p className="font-semibold">{n.title}</p><p className="text-xs text-[var(--egvox-text-secondary)]">{n.body}</p></li>)}</ul>
    <Link href="/notifications" onClick={() => setNotificationsModalOpen(false)} className="mt-4 inline-block text-sm font-semibold text-[#027F86]">{id ? 'Buka Notification Center' : 'Open Notification Center'} →</Link>
  </Modal>;
};
