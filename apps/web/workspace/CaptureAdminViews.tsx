'use client';
// Capture C3 — console module for tasks and recording profiles (docs/capture/CAPTURE_ADMIN_CONSOLE.md). FastAPI checks every permission again.
import React, { useCallback, useEffect, useState } from 'react';
import type { AdminProfile } from '@/lib/capture-admin';
import { egvoxApi } from '@/lib/egvox-api';
import { ActionNotice, fetchAll, useCaptureAction, useT } from './capture-admin-ui';
import { CaptureDevicesView } from './CaptureDevicesView';
import { CaptureModelsView } from './CaptureModelsView';
import { CaptureProcessingView } from './CaptureProcessingView';
import { CaptureProfilesView } from './CaptureProfileViews';
import { CapturePromptsView } from './CapturePromptsView';
import { CaptureQualityView } from './CaptureQualityViews';
import { CaptureTasksView } from './CaptureTaskViews';
import { card, LoadingBlock, secondaryBtn } from './recruitment-ui';

type Tab = 'tasks' | 'profiles' | 'prompts' | 'quality' | 'processing' | 'models' | 'devices';
const STAFF_ROLES = ['super_admin', 'data_operations'];

export const CaptureAdminView: React.FC = () => {
  const { t } = useT(); const action = useCaptureAction(); const { fail } = action;
  const [allowed, setAllowed] = useState<boolean | null>(null); const [profiles, setProfiles] = useState<AdminProfile[] | null>(null); const [failed, setFailed] = useState(false); const [tab, setTab] = useState<Tab>('tasks');
  // Only Super Admin holds capture.device.manage. The tabs with a form mount on first use and then stay, so an upload or a draft survives a tab switch.
  const [superAdmin, setSuperAdmin] = useState(false); const [opened, setOpened] = useState<Tab[]>([]);
  const reload = useCallback(async () => { setProfiles(await fetchAll<AdminProfile>('/admin/capture/profiles')); }, []);
  const load = useCallback(async () => {
    try { const { items } = await egvoxApi<{ items: { id: string }[] }>('/me/roles'); const ok = items.some((r) => STAFF_ROLES.includes(r.id));
      if (ok) await reload(); setSuperAdmin(items.some((r) => r.id === 'super_admin')); setAllowed(ok); setFailed(false); } catch (e) { setFailed(true); await fail(e); } }, [reload, fail]);
  useEffect(() => { const timer = window.setTimeout(() => void load(), 0); return () => window.clearTimeout(timer); }, [load]);
  if (allowed === false) return <section className={card}><p className="text-sm">{t('Capture tasks and profiles are managed by Data Operations and Super Admin.', 'Task dan profil Capture dikelola oleh Data Operations dan Super Admin.')}</p></section>;
  if (!allowed) return failed ? <section className={card + ' space-y-3'}><ActionNotice action={action} onVerified={load} />{action.needsMfa ? null : <button type="button" className={secondaryBtn} onClick={() => void load()}>{t('Try again', 'Coba lagi')}</button>}</section> : <LoadingBlock />;
  return <div className="space-y-4"><div className="flex flex-wrap gap-2" role="group" aria-label={t('Capture tasks and profiles', 'Task & Profil Capture')}>{([['tasks', t('Tasks', 'Task')], ['profiles', t('Recording profiles', 'Profil rekam')], ['prompts', t('Guidance texts', 'Teks panduan')], ['quality', t('Quality rules', 'Aturan kualitas')], ['processing', t('Processing', 'Pemrosesan')], ['models', t('AI models', 'Model AI')],
    ...(superAdmin ? [['devices', t('Phones', 'Ponsel')]] : [])] as [Tab, string][]).map(([key, label]) =>
    <button key={key} type="button" aria-pressed={tab === key} onClick={() => { setTab(key); setOpened((x) => (x.includes(key) ? x : [...x, key])); }} className={'rounded-xl px-4 py-2 text-sm font-semibold ' + (tab === key ? 'bg-[#027F86] text-white' : 'border border-[var(--egvox-border-default)] bg-[var(--egvox-bg-surface)]')}>{label}</button>)}</div>
    {/* Tasks and profiles stay mounted, so switching tabs keeps an unfinished form. */}
    <div hidden={tab !== 'tasks'}><CaptureTasksView profiles={profiles} /></div><div hidden={tab !== 'profiles'}><CaptureProfilesView profiles={profiles} reload={reload} /></div>
    {tab === 'processing' ? <CaptureProcessingView /> : null}{tab === 'devices' ? <CaptureDevicesView /> : null}
    {opened.includes('prompts') ? <div hidden={tab !== 'prompts'}><CapturePromptsView /></div> : null}
    {opened.includes('quality') ? <div hidden={tab !== 'quality'}><CaptureQualityView /></div> : null}
    {opened.includes('models') ? <div hidden={tab !== 'models'}><CaptureModelsView /></div> : null}</div>;
};
