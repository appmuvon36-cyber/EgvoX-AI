'use client';
// Customer Workspace shell (egvox.com). The sidebar, header, persona navigation, mobile drawer and bottom navigation
// keep the existing Web PWA layout and design tokens. Every tab now renders FastAPI-backed data (Phases 02–07) or an
// honest "available in Phase X" panel; no fixture or simulated business data is rendered (AGENTS.md §4).
import React, { useCallback, useEffect, useState } from 'react';
import Link from 'next/link';
import {
  Activity, BarChart3, Bell, Briefcase, Building2, CheckCircle2, CreditCard, FileCheck2, FileText, FolderKanban, FolderPlus, Gift,
  Globe, Home, LayoutDashboard, Lock, LogOut, Menu, Moon, Search, Settings, ShieldCheck, Sparkles, Sun, Tag, UploadCloud, UserCheck, Users, Wallet, X,
} from 'lucide-react';
import { EgvoXLogo } from '@/packages/design-system';
import { useAppState } from '@/lib/hooks/useAppState';
import { egvoxApi, egvoxAuth } from '@/lib/egvox-api';
import { FreelancerCapabilityManagementView } from './FreelancerCapabilityManagementView';
import { VendorPortalView } from './VendorPortalView';
import { VendorDiscoveryView } from './VendorDiscoveryView';
import { FreelancerScreeningView } from './FreelancerScreeningView';
import { FreelancerProjectInvitationsView } from './FreelancerProjectInvitationsView';
import { ProjectCatalogView } from '../marketplace/ProjectCatalogView';
import { FreelancerApplicationsView, FreelancerRecruitmentInboxView, VendorRecruitmentView, WorkOrdersListView } from './RecruitmentViews';
import { card, PhaseUnavailable } from './recruitment-ui';
import { FreelancerEarningsView, VendorBillingView } from './PaymentsViews';
import { PersonaDashboard } from './DashboardViews';
import { FreelancerUploadsView } from './MediaViews';
import { FreelancerCollectionView, VendorCaptureSpecsView, VendorCollectionDashboard } from './CaptureViews';
import { FreelancerQaView, VendorQaQueueView } from './QaViews';
import { FreelancerAnnotationView, VendorAnnotationView } from './AnnotationViews';
import { FreelancerRightsView, VendorDeliveryView } from './DeliveryViews';
import { activeEnterpriseOrg, EnterpriseRequestsView } from './EnterpriseViews';
import { EnterpriseProjectsView, FreelancerAllocationsView } from './OfficialViews';
import { EnterpriseInvoicesView } from './ProductionViews';
import { PrivacyCenter } from './ComplianceViews';
import { FreelancerReferralView } from './ReferralViews';
import { GettingStartedBanner } from './GettingStartedBanner';

type WorkspaceTab = 'overview' | 'browse' | 'services' | 'proposals' | 'offers' | 'tracking' | 'uploads' | 'annotation' | 'delivery'
  | 'earnings' | 'referral' | 'billing' | 'team' | 'profile' | 'settings' | 'plugins' | 'reports';
type Persona = 'freelancer' | 'vendor' | 'enterprise';
const TABS: WorkspaceTab[] = ['overview', 'browse', 'services', 'proposals', 'offers', 'tracking', 'uploads', 'annotation', 'delivery', 'earnings', 'referral', 'billing', 'team', 'profile', 'settings', 'plugins', 'reports'];
const FREELANCER_ROLES = ['freelancer_contributor', 'freelancer_annotator', 'freelancer_qa_specialist'];
const ROLE_LABEL_ID: Record<string, string> = { freelancer_contributor: 'Kontributor Video', freelancer_annotator: 'Anotator Data', freelancer_qa_specialist: 'Spesialis QA' };
const ROLE_LABEL: Record<string, string> = { freelancer_contributor: 'Video Contributor', freelancer_annotator: 'Data Annotator', freelancer_qa_specialist: 'QA Specialist' };

type Me = { id: string; display_name: string | null; email?: string };
type Org = { id: string; kind: 'vendor' | 'enterprise'; legal_name: string; verification_status: string };
type Stat = { label: string; value: number | null; href?: string };

export const WorkspaceShell: React.FC<{ initialTab?: string; initialRole?: string }> = ({ initialTab, initialRole }) => {
  const { locale, setLocale, theme, toggleTheme } = useAppState();
  const isId = locale === 'id';
  const [activeTab, setActiveTab] = useState<WorkspaceTab>(TABS.includes(initialTab as WorkspaceTab) ? initialTab as WorkspaceTab : 'overview');
  const [mobileMenuOpen, setMobileMenuOpen] = useState(false);
  const [signingOut, setSigningOut] = useState(false);
  const [personas, setPersonas] = useState<Persona[]>([]);
  const [persona, setPersona] = useState<Persona>('freelancer');
  const [roles, setRoles] = useState<string[]>([]);
  const [me, setMe] = useState<Me | null>(null);
  const [orgs, setOrgs] = useState<Org[]>([]);
  const [stats, setStats] = useState<Stat[]>([]);
  const [unread, setUnread] = useState(0);
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState('');

  useEffect(() => {
    let active = true;
    void (async () => {
      try {
        const [meResp, roleResp, orgResp] = await Promise.all([
          egvoxApi<{ user_id: string; email?: string; profile: { id: string; display_name: string | null } }>('/me'),
          egvoxApi<{ items: { id: string }[] }>('/me/roles'),
          egvoxApi<{ items: Org[] }>('/organizations').catch(() => ({ items: [] as Org[] })),
        ]);
        const ids = (roleResp.items || []).map((r) => r.id);
        const available: Persona[] = [];
        if (ids.some((r) => FREELANCER_ROLES.includes(r))) available.push('freelancer');
        if (ids.some((r) => r.startsWith('vendor_'))) available.push('vendor');
        if (ids.some((r) => r.startsWith('enterprise_'))) available.push('enterprise');
        if (!active) return;
        // /me returns the profile nested under `profile`; the name used to be read from the top level and always fell back to "EgvoX user".
        setMe({ id: meResp.profile.id, display_name: meResp.profile.display_name, email: meResp.email }); setRoles(ids); setOrgs(orgResp.items || []); setPersonas(available);
        setPersona(available.includes(initialRole as Persona) ? initialRole as Persona : available[0] || 'freelancer');
      } catch (e) {
        if (active) setError(e instanceof Error ? e.message : (isId?'Tidak dapat memuat workspace':'Unable to load workspace'));
      } finally {
        if (active) setLoading(false);
      }
    })();
    return () => { active = false; };
  }, [isId, initialRole]);

  const vendorOrg = orgs.find((o) => o.kind === 'vendor');
  const enterpriseOrg = orgs.find((o) => o.kind === 'enterprise');

  const loadStats = useCallback(async (p: Persona): Promise<{ stats: Stat[]; unread: number }> => {
    const count = async (path: string, filter?: (x: Record<string, unknown>) => boolean) => {
      try { const r = await egvoxApi<{ items: Record<string, unknown>[] }>(path); return (filter ? r.items.filter(filter) : r.items).length; } catch { return null; }
    };
    const notifications = await egvoxApi<{ items: { read_at: string | null }[] }>('/notifications').catch(() => ({ items: [] as { read_at: string | null }[] }));
    const unreadCount = notifications.items.filter((n) => !n.read_at).length;
    if (p === 'freelancer') {
      const [apps, invites, screenings, offers, workOrders] = await Promise.all([
        count('/freelancer/project-applications'), count('/freelancer/project-invitations', (x) => x.status === 'pending'),
        count('/freelancer/screening-invitations', (x) => x.status === 'pending'), count('/recruitment/inbox', (x) => ['sent', 'viewed'].includes(String(x.status))),
        count('/work-orders')]);
      return { unread: unreadCount, stats: [
        { label: isId ? 'Aplikasi' : 'Applications', value: apps, href: '/freelancer/applications' },
        { label: isId ? 'Undangan aktif' : 'Pending invitations', value: invites, href: '/freelancer/invitations' },
        { label: isId ? 'Screening menunggu' : 'Pending screenings', value: screenings, href: '/freelancer/screening' },
        { label: isId ? 'Penawaran terbuka' : 'Open offers', value: offers, href: '/freelancer/recruitment-inbox' },
        { label: 'Work Orders', value: workOrders, href: '/work-orders' }] };
    }
    if (p === 'vendor' && vendorOrg) {
      await egvoxApi('/organizations/' + vendorOrg.id + '/context', { method: 'POST', body: '{}' }).catch(() => undefined);
      const dash = await egvoxApi<{ projects: { published: number; awaiting_moderation: number }; applications: { pending: number } }>('/vendor/dashboard?organization_id=' + vendorOrg.id).catch(() => null);
      const [offers, workOrders] = await Promise.all([count('/recruitment/offers?organization_id=' + vendorOrg.id, (x) => ['draft', 'sent', 'viewed', 'countered'].includes(String(x.status))),
        count('/work-orders?organization_id=' + vendorOrg.id)]);
      return { unread: unreadCount, stats: [
        { label: isId ? 'Project dipublikasikan' : 'Published projects', value: dash?.projects.published ?? null, href: '/vendor/portal' },
        { label: isId ? 'Menunggu moderasi' : 'Awaiting moderation', value: dash?.projects.awaiting_moderation ?? null, href: '/vendor/portal' },
        { label: isId ? 'Aplikasi baru' : 'New applications', value: dash?.applications.pending ?? null, href: '/vendor/discovery' },
        { label: isId ? 'Penawaran aktif' : 'Active offers', value: offers, href: '/vendor/recruitment' },
        { label: 'Work Orders', value: workOrders, href: '/work-orders?as=vendor' }] };
    }
    return { unread: unreadCount, stats: [] };
  }, [isId, vendorOrg]);

  useEffect(() => {
    if (loading || error || !personas.length) return;
    let active = true;
    void loadStats(persona).then((r) => { if (active) { setStats(r.stats); setUnread(r.unread); } });
    return () => { active = false; };
  }, [persona, loading, error, personas.length, loadStats]);

  const sidebarItems: { id: WorkspaceTab; label: string; icon: React.ElementType }[] = persona === 'freelancer' ? [
    { id: 'overview', label: isId ? 'Dasbor' : 'Dashboard', icon: LayoutDashboard },
    { id: 'browse', label: isId ? 'Jelajah Proyek' : 'Browse Projects', icon: Search },
    { id: 'services', label: isId ? 'Profil Kapabilitas' : 'Capability Profiles', icon: Briefcase },
    { id: 'proposals', label: isId ? 'Pengajuan Minat' : 'Applications', icon: FileText },
    { id: 'offers', label: isId ? 'Penawaran Rekrutmen' : 'Recruitment Offers', icon: Tag },
    { id: 'tracking', label: isId ? 'Order / Penugasan' : 'Orders / Assignments', icon: FolderKanban },
    { id: 'uploads', label: isId ? 'Upload (Privat)' : 'Uploads (Private)', icon: UploadCloud },
    { id: 'annotation', label: isId ? 'Tugas Anotasi' : 'Annotation Jobs', icon: Sparkles },
    { id: 'delivery', label: isId ? 'Pengiriman Dataset' : 'Deliveries', icon: FileCheck2 },
    { id: 'earnings', label: isId ? 'Pendapatan / Payout' : 'Earnings / Payouts', icon: Wallet },
    { id: 'referral', label: isId ? 'Ajak Teman / Referral' : 'Refer a Friend', icon: Gift },
    { id: 'profile', label: isId ? 'Profil & Verifikasi' : 'Profile & Verification', icon: UserCheck },
    { id: 'settings', label: isId ? 'Pengaturan & Keamanan' : 'Settings & Security', icon: Settings },
    { id: 'plugins', label: 'Google Workspace', icon: Globe },
  ] : persona === 'vendor' ? [
    { id: 'overview', label: isId ? 'Dasbor' : 'Dashboard', icon: LayoutDashboard },
    { id: 'browse', label: isId ? 'Proyek & Talenta' : 'Projects & Talent', icon: FolderKanban },
    { id: 'services', label: isId ? 'Buat Project Baru' : 'Create Project', icon: FolderPlus },
    { id: 'proposals', label: isId ? 'Minat Masuk' : 'Incoming Interest', icon: FileText },
    { id: 'offers', label: isId ? 'Rekrutmen & Dompet' : 'Recruitment & Wallet', icon: Tag },
    { id: 'tracking', label: isId ? 'Work Order' : 'Work Orders', icon: Briefcase },
    { id: 'uploads', label: isId ? 'Produksi & Monitoring' : 'Production & Monitoring', icon: Activity },
    { id: 'annotation', label: isId ? 'Anotasi (Opsional)' : 'Annotation (Optional)', icon: Sparkles },
    { id: 'delivery', label: isId ? 'Pengiriman & Manifest' : 'Deliveries & Manifest', icon: FileCheck2 },
    { id: 'billing', label: isId ? 'Billing & Transaksi' : 'Billing & Transactions', icon: CreditCard },
    { id: 'team', label: isId ? 'Tim & Organisasi' : 'Team & Organization', icon: Users },
    { id: 'settings', label: isId ? 'Pengaturan & Keamanan' : 'Settings & Security', icon: Settings },
    { id: 'plugins', label: 'Google Workspace', icon: Globe },
  ] : [
    { id: 'overview', label: isId ? 'Dasbor' : 'Dashboard', icon: LayoutDashboard },
    { id: 'proposals', label: isId ? 'Permintaan Data (RFP)' : 'Data Request (RFP)', icon: Building2 },
    { id: 'offers', label: isId ? 'Proposal & Penawaran' : 'Proposal & Quotes', icon: FileText },
    { id: 'tracking', label: isId ? 'Proyek Resmi (Managed)' : 'Official Projects (Managed)', icon: ShieldCheck },
    { id: 'uploads', label: isId ? 'Produksi & Progress' : 'Production & Progress', icon: Activity },
    { id: 'annotation', label: isId ? 'Jaminan Kualitas (QA)' : 'Quality Assurance (QA)', icon: CheckCircle2 },
    { id: 'delivery', label: isId ? 'Pengiriman Dataset' : 'Dataset Deliveries', icon: FileCheck2 },
    { id: 'billing', label: isId ? 'Faktur & Penagihan' : 'Invoices & Billing', icon: CreditCard },
    { id: 'team', label: isId ? 'Manajemen Tim' : 'Team Management', icon: Users },
    { id: 'reports', label: isId ? 'Laporan & Analitik' : 'Reports & Analytics', icon: BarChart3 },
    { id: 'settings', label: isId ? 'Pengaturan & Keamanan' : 'Settings & Security', icon: Settings },
    { id: 'plugins', label: 'Google Workspace', icon: Globe },
  ];

  const accountPanel = <section className={card}><h2 className="font-bold">{isId ? 'Akun, Verifikasi & Keamanan' : 'Account, Verification & Security'}</h2>
    <div className="mt-3 grid gap-2 sm:grid-cols-2">{[['/account/profile', isId ? 'Profil & preferensi' : 'Profile & preferences'], ['/account/verification', isId ? 'Verifikasi identitas/KYB' : 'Identity / KYB verification'],
      ['/account/security', isId ? 'Keamanan & MFA' : 'Security & MFA'], ['/account/organizations', isId ? 'Organisasi & anggota tim' : 'Organizations & team members']].map(([href, label]) =>
      <Link key={href} href={href} className="rounded-xl border border-[var(--egvox-border-default)] p-3 text-sm font-semibold hover:bg-[var(--egvox-bg-subtle)]">{label} →</Link>)}</div>
    <div className="mt-4"><PrivacyCenter /></div></section>;

  // The former client-side Google Workspace plugin signed users in with a separate Firebase identity and requested
  // Gmail/Drive scopes in the browser, bypassing Supabase Auth and FastAPI (AGENTS.md §4–5); it was removed. A
  // server-side Google Drive intake adapter is optional in Phase 09 and is not enabled.
  const integrationsPanel = <PhaseUnavailable locale={locale} title={isId ? 'Integrasi Google Workspace' : 'Google Workspace integration'} phase={isId ? 'Tidak aktif — adaptor Google Drive sisi server bersifat opsional' : 'Not enabled — server-side Google Drive intake adapter is optional'}
    description={isId ? 'Video dikirim melalui upload privat EgvoX pada Work Order. Tautan Drive pribadi tidak diterima sebagai bukti pengiriman.' : 'Videos are submitted through EgvoX private upload on a Work Order. Personal Drive links are not accepted as proof of delivery.'} />;


  const body = (): React.ReactNode => {
    if (persona === 'freelancer') {
      switch (activeTab) {
        case 'browse': return <ProjectCatalogView />;
        case 'services': return <FreelancerCapabilityManagementView />;
        case 'proposals': return <><FreelancerApplicationsView /><FreelancerProjectInvitationsView /></>;
        case 'offers': return <><FreelancerAllocationsView /><FreelancerRecruitmentInboxView /><FreelancerScreeningView /></>;
        case 'tracking': return <WorkOrdersListView persona="freelancer" />;
        case 'uploads': return <><FreelancerCollectionView /><FreelancerQaView /><FreelancerUploadsView /></>;
        case 'annotation': return <FreelancerAnnotationView />;
        case 'delivery': return <FreelancerRightsView />;
        case 'earnings': return <FreelancerEarningsView />;
        case 'referral': return <FreelancerReferralView />;
        case 'profile': case 'settings': case 'team': return accountPanel;
        case 'plugins': return integrationsPanel;
        default: break;
      }
    } else if (persona === 'vendor') {
      switch (activeTab) {
        case 'browse': case 'services': return <VendorPortalView />;
        case 'proposals': return <VendorDiscoveryView />;
        case 'offers': return <VendorRecruitmentView />;
        case 'tracking': return <WorkOrdersListView persona="vendor" />;
        case 'uploads': return <><VendorCollectionDashboard /><VendorQaQueueView /><VendorCaptureSpecsView /></>;
        case 'annotation': return <VendorAnnotationView />;
        case 'delivery': return <VendorDeliveryView />;
        case 'billing': return <VendorBillingView />;
        case 'team': case 'settings': case 'profile': return accountPanel;
        case 'plugins': return integrationsPanel;
        default: break;
      }
    } else {
      switch (activeTab) {
        case 'proposals': return <EnterpriseRequestsView />;
        case 'offers': return <EnterpriseRequestsView />;
        case 'tracking': return <EnterpriseProjectsView />;
        case 'uploads': case 'annotation': case 'delivery': return <EnterpriseProjectsView />;
        case 'billing': return <EnterpriseInvoicesView orgLoader={activeEnterpriseOrg} />;
        case 'reports': return <PersonaDashboard scope="enterprise" organizationId={enterpriseOrg?.id} title={isId ? 'Laporan enterprise' : 'Enterprise reports'} />;
        case 'team': case 'settings': case 'profile': return accountPanel;
        case 'plugins': return integrationsPanel;
        default: break;
      }
    }
    // Overview
    return <div className="space-y-5">
      {me ? <GettingStartedBanner key={persona + (persona === 'vendor' ? vendorOrg?.id || '' : persona === 'enterprise' ? enterpriseOrg?.id || '' : '')} persona={persona} isId={isId} hasName={Boolean(me.display_name)} organizationId={persona === 'vendor' ? vendorOrg?.id : persona === 'enterprise' ? enterpriseOrg?.id : null} /> : null}
      <section className={card}><p className="text-xs font-semibold uppercase tracking-wide text-[#027F86]">{isId ? 'Selamat datang' : 'Welcome'}</p>
        <h1 className="mt-1 text-xl font-bold">{me?.display_name || (isId ? 'Pengguna EgvoX' : 'EgvoX user')}</h1>
        <p className="mt-1 text-sm text-[var(--egvox-text-secondary)]">{persona === 'vendor' ? vendorOrg?.legal_name : persona === 'enterprise' ? enterpriseOrg?.legal_name : roles.filter((r) => ROLE_LABEL[r]).map((r) => (isId ? ROLE_LABEL_ID : ROLE_LABEL)[r]).join(' · ')}</p></section>
      {persona === 'enterprise' ? <><PersonaDashboard scope="enterprise" organizationId={enterpriseOrg?.id} title={isId ? 'Ringkasan proyek & pengeluaran' : 'Projects & spending overview'} /><EnterpriseProjectsView /><EnterpriseRequestsView /></> :
        <section className="grid gap-3 sm:grid-cols-2 lg:grid-cols-5">{stats.map((s) => <Link key={s.label} href={s.href || '#'} className="rounded-2xl border border-[var(--egvox-border-default)] bg-[var(--egvox-bg-surface)] p-4 hover:bg-[var(--egvox-bg-subtle)]"><p className="text-xs text-[var(--egvox-text-muted)]">{s.label}</p><p className="mt-2 text-2xl font-bold tabular-nums">{s.value ?? '—'}</p></Link>)}
          {!stats.length && <div className="h-24 animate-pulse rounded-2xl bg-[var(--egvox-bg-subtle)] sm:col-span-2 lg:col-span-5" />}</section>}
      {persona === 'freelancer' && <PersonaDashboard scope="freelancer" title={isId ? 'Pendapatan & progres pekerjaan' : 'Earnings & work progress'} />}
      {persona === 'freelancer' && <FreelancerReferralView compact onOpen={() => setActiveTab('referral')} />}
      {persona === 'vendor' && vendorOrg && <PersonaDashboard scope="vendor" organizationId={vendorOrg.id} title={isId ? 'Keuangan, proyek & progres pekerjaan' : 'Finance, projects & work progress'} />}
      {persona === 'vendor' && <section className={card}><h2 className="font-bold">{isId ? 'Alur rekrutmen' : 'Recruitment flow'}</h2><div className="mt-3 flex flex-wrap gap-2 text-xs">{[['/vendor/portal', isId ? '1. Project & KYB' : '1. Project & KYB'], ['/vendor/discovery', isId ? '2. Discovery & shortlist' : '2. Discovery & shortlist'], ['/vendor/recruitment', isId ? '3. Request & penawaran privat' : '3. Request & private offers'], ['/work-orders?as=vendor', '4. Work Orders']].map(([href, label]) => <Link key={href} href={href} className="rounded-lg border px-3 py-2 font-semibold">{label}</Link>)}</div></section>}
    </div>;
  };

  if (loading) return <div className="min-h-screen bg-[var(--egvox-bg-canvas)] p-6"><div className="mx-auto h-48 max-w-6xl animate-pulse rounded-2xl bg-[var(--egvox-bg-subtle)]" /></div>;
  if (error || !personas.length) return <div className="min-h-screen bg-[var(--egvox-bg-canvas)] p-6"><div className="mx-auto max-w-xl rounded-2xl border border-[var(--egvox-border-default)] bg-[var(--egvox-bg-surface)] p-6">
    <EgvoXLogo width={116} /><h1 className="mt-4 text-xl font-bold">Workspace</h1>
    <p className="mt-2 text-sm text-[var(--egvox-text-secondary)]">{error ? error : (isId ? 'Akun Anda belum memiliki peran workspace. Selesaikan onboarding.' : 'Your account has no workspace role yet. Complete onboarding.')}</p>
    <div className="mt-4 flex gap-2"><Link href="/login?next=%2Fworkspace" className="rounded-xl bg-[#027F86] px-4 py-2 text-sm font-semibold text-white">{isId ? 'Masuk' : 'Sign in'}</Link><Link href="/onboarding" className="rounded-xl border px-4 py-2 text-sm font-semibold">Onboarding</Link></div></div></div>;

  const bottomNav: { id: WorkspaceTab; label: string; icon: React.ElementType }[] = persona === 'freelancer'
    ? [{ id: 'overview', label: isId ? 'Beranda' : 'Home', icon: Home }, { id: 'browse', label: isId ? 'Proyek' : 'Projects', icon: FolderKanban }, { id: 'offers', label: isId ? 'Penawaran' : 'Offers', icon: Tag }, { id: 'tracking', label: isId ? 'Tugas' : 'Tasks', icon: Briefcase }, { id: 'profile', label: isId ? 'Akun' : 'Account', icon: UserCheck }]
    : persona === 'vendor'
    ? [{ id: 'overview', label: isId ? 'Beranda' : 'Home', icon: Home }, { id: 'browse', label: isId ? 'Proyek' : 'Projects', icon: FolderKanban }, { id: 'offers', label: isId ? 'Rekrut' : 'Recruit', icon: Tag }, { id: 'tracking', label: isId ? 'Order' : 'Orders', icon: Briefcase }, { id: 'settings', label: isId ? 'Akun' : 'Account', icon: Settings }]
    : [{ id: 'overview', label: isId ? 'Beranda' : 'Home', icon: Home }, { id: 'tracking', label: isId ? 'Proyek' : 'Projects', icon: ShieldCheck }, { id: 'proposals', label: isId ? 'Permintaan' : 'Requests', icon: FileText }, { id: 'reports', label: isId ? 'Laporan' : 'Reports', icon: BarChart3 }, { id: 'team', label: isId ? 'Akun' : 'Account', icon: Users }];

  const signOut = async () => {
    if (signingOut) return;
    setSigningOut(true);
    // The auth BFF revokes the Supabase session and clears the httpOnly cookies; a full navigation then drops all
    // client state, so the next person on this device cannot see the previous workspace.
    try { await egvoxAuth('signout'); } catch { /* cookies are cleared server-side even when the upstream revoke fails */ }
    window.location.assign(isId ? '/id/login' : '/login');
  };

  return (
    <div className="min-h-screen flex bg-[var(--egvox-bg-canvas)] text-[var(--egvox-text-primary)] pb-16 lg:pb-0">
      {mobileMenuOpen && <div className="fixed inset-0 z-40 bg-black/50 lg:hidden" onClick={() => setMobileMenuOpen(false)} />}
      <aside className={`fixed inset-y-0 left-0 z-50 w-64 shrink-0 border-r border-[var(--egvox-border-default)] bg-[var(--egvox-bg-surface)] flex flex-col transition-transform duration-200 lg:static lg:translate-x-0 ${mobileMenuOpen ? 'translate-x-0' : '-translate-x-full'}`}>
        <div className="flex items-center justify-between px-4 py-4 border-b border-[var(--egvox-border-default)]">
          <Link href="/" className="inline-flex items-center gap-2"><EgvoXLogo width={116} /></Link>
          <button type="button" onClick={() => setMobileMenuOpen(false)} className="lg:hidden rounded-lg p-1.5 hover:bg-[var(--egvox-bg-subtle)]" aria-label={isId?'Tutup menu':'Close menu'}><X className="h-4 w-4" /></button>
        </div>
        <div className="p-3 border-b border-[var(--egvox-border-default)]">
          <label className="block text-[10px] font-semibold uppercase tracking-wider text-[var(--egvox-text-muted)] mb-1.5" htmlFor="persona-select">{isId ? 'Peran Workspace' : 'Workspace Persona'}</label>
          <select id="persona-select" value={persona} onChange={(e) => { setPersona(e.target.value as Persona); setActiveTab('overview'); setStats([]); }} disabled={personas.length < 2}
            className="w-full rounded-xl border border-[var(--egvox-border-default)] bg-[var(--egvox-bg-canvas)] px-3 py-2 text-xs font-bold text-[var(--egvox-text-primary)]">
            {personas.includes('freelancer') && <option value="freelancer">{isId?'Freelancer (Kontributor / Anotator / QA)':'Freelancer (Contributor / Annotator / QA)'}</option>}
            {personas.includes('vendor') && <option value="vendor">{isId ? 'Dataset Vendor (Penyedia Data)' : 'Dataset Vendor (Data Provider)'}</option>}
            {personas.includes('enterprise') && <option value="enterprise">{isId ? 'Enterprise Buyer (Terkelola)' : 'Enterprise Buyer (Managed)'}</option>}
          </select>
          {persona === 'freelancer' && <div className="mt-2 flex flex-wrap gap-1">{roles.filter((r) => ROLE_LABEL[r]).map((r) => <span key={r} className="rounded-lg bg-[#027F86]/10 px-2 py-1 text-[10px] font-semibold text-[#027F86] dark:text-[#04B8B4]">{(isId ? ROLE_LABEL_ID : ROLE_LABEL)[r]}</span>)}</div>}
        </div>
        <nav className="flex-1 overflow-y-auto p-3 space-y-1">
          {sidebarItems.map((item) => { const Icon = item.icon; const isActive = activeTab === item.id; return (
            <button key={item.id + item.label} type="button" onClick={() => { setActiveTab(item.id); setMobileMenuOpen(false); }} aria-current={isActive ? 'page' : undefined}
              className={`w-full flex items-center justify-between rounded-xl px-3 py-2.5 text-xs font-semibold transition-colors ${isActive ? 'bg-[#027F86] text-white' : 'text-[var(--egvox-text-secondary)] hover:bg-[var(--egvox-bg-subtle)] hover:text-[var(--egvox-text-primary)]'}`}>
              <span className="inline-flex items-center gap-2.5 truncate"><Icon className="h-4 w-4 shrink-0" /><span className="truncate">{item.label}</span></span>
            </button>); })}
        </nav>
        <div className="p-3 border-t border-[var(--egvox-border-default)] space-y-2">
          <div className="flex items-center gap-2.5 rounded-xl bg-[var(--egvox-bg-canvas)] p-2.5">
            <span className="flex h-9 w-9 shrink-0 items-center justify-center rounded-full bg-[#027F86]/15 text-xs font-bold text-[#027F86]">{(me?.display_name || 'E').slice(0, 1).toUpperCase()}</span>
            <div className="min-w-0 flex-1"><p className="text-xs font-bold truncate">{persona === 'vendor' ? vendorOrg?.legal_name || me?.display_name : persona === 'enterprise' ? enterpriseOrg?.legal_name || me?.display_name : me?.display_name || (isId ? 'Pengguna EgvoX' : 'EgvoX user')}</p>
              <p className="text-[10px] font-semibold text-[var(--egvox-text-muted)] truncate">{persona === 'vendor' ? 'KYB: ' + (vendorOrg?.verification_status || '—') : persona === 'enterprise' ? (enterpriseOrg?.verification_status || '—') : (me?.email || '')}</p></div>
          </div>
          <div className="grid grid-cols-2 gap-1.5 text-[10px]">
            <Link href="/marketplace" className="rounded-lg border border-[var(--egvox-border-default)] px-2 py-1.5 text-center font-semibold hover:bg-[var(--egvox-bg-subtle)]">Marketplace</Link>
            <Link href="/notifications" className="rounded-lg border border-[var(--egvox-border-default)] px-2 py-1.5 text-center font-semibold hover:bg-[var(--egvox-bg-subtle)]">{isId ? 'Notifikasi' : 'Notifications'}</Link>
          </div>
          <button type="button" onClick={() => void signOut()} disabled={signingOut}
            className="w-full inline-flex items-center justify-center gap-2 rounded-xl border border-[#C43D3D]/40 px-3 py-2 text-xs font-semibold text-[#C43D3D] hover:bg-[#C43D3D]/10 disabled:opacity-60">
            <LogOut className="h-4 w-4" aria-hidden />{signingOut ? (isId ? 'Keluar…' : 'Signing out…') : (isId ? 'Keluar' : 'Sign out')}
          </button>
        </div>
      </aside>

      <div className="flex-1 flex flex-col min-w-0">
        <header className="sticky top-0 z-30 border-b border-[var(--egvox-border-default)] bg-[var(--egvox-bg-surface)]/95 backdrop-blur px-4 sm:px-6 py-3">
          <div className="flex items-center justify-between gap-3">
            <div className="flex items-center gap-2.5 min-w-0 flex-1">
              <button type="button" onClick={() => setMobileMenuOpen(true)} className="lg:hidden rounded-xl border border-[var(--egvox-border-default)] p-2 hover:bg-[var(--egvox-bg-subtle)]" aria-label={isId?'Buka menu':'Open menu'}><Menu className="h-4 w-4" /></button>
              <p className="truncate text-sm font-bold">{sidebarItems.find((s) => s.id === activeTab)?.label}</p>
            </div>
            <div className="flex items-center gap-1.5 sm:gap-2 shrink-0">
              {persona === 'vendor' && <Link href="/vendor/portal" className="hidden sm:inline-flex items-center gap-1.5 rounded-xl bg-[#027F86] px-3 py-2 text-xs font-semibold text-white hover:bg-[#039998]"><FolderPlus className="h-3.5 w-3.5" /><span>{isId ? 'Buat Project' : 'Create Project'}</span></Link>}
              {persona === 'enterprise' && <Link href="/enterprise/partnership" className="hidden sm:inline-flex items-center gap-1.5 rounded-xl bg-[#FC840E] px-3 py-2 text-xs font-semibold text-white hover:opacity-90"><Building2 className="h-3.5 w-3.5" /><span>{isId ? 'Ajukan Permintaan' : 'Submit Request'}</span></Link>}
              <button type="button" onClick={() => setLocale(locale === 'id' ? 'en' : 'id')} className="rounded-xl border border-[var(--egvox-border-default)] px-2.5 py-2 text-xs font-bold hover:bg-[var(--egvox-bg-subtle)]">{locale.toUpperCase()}</button>
              <button type="button" onClick={toggleTheme} className="rounded-xl border border-[var(--egvox-border-default)] p-2 hover:bg-[var(--egvox-bg-subtle)]" aria-label={isId?'Ganti tema':'Toggle Theme'}>{theme === 'light' ? <Moon className="h-4 w-4" /> : <Sun className="h-4 w-4" />}</button>
              <Link href="/notifications" className="relative rounded-xl border border-[var(--egvox-border-default)] p-2 hover:bg-[var(--egvox-bg-subtle)]" aria-label={isId?'Notifikasi':'Notifications'}><Bell className="h-4 w-4" />{unread > 0 && <span className="absolute -top-1 -right-1 flex h-4 w-4 items-center justify-center rounded-full bg-[#C43D3D] text-[10px] font-bold text-white tabular-nums">{unread}</span>}</Link>
            </div>
          </div>
          <div className="mt-2.5 flex flex-wrap items-center justify-between gap-2 text-[11px] text-[var(--egvox-text-secondary)]">
            <span className="inline-flex items-center gap-2 font-medium"><span className="font-bold text-[#027F86] dark:text-[#04B8B4]">egvox.com</span><span>·</span><span>{persona === 'freelancer' ? (isId ? 'Workspace Freelancer' : 'Freelancer Workspace') : persona === 'vendor' ? (isId ? 'Workspace Vendor Dataset' : 'Dataset Vendor Workspace') : (isId ? 'Workspace Enterprise Terkelola' : 'Enterprise Managed Workspace')}</span></span>
            <span className="inline-flex items-center gap-1.5 text-[#16835D] font-medium"><Lock className="h-3.5 w-3.5" />{isId ? 'Raw Video Bersifat Privat · Portofolio Hanya Preview Berizin' : 'Raw Video Strictly Private · Consented Previews Only'}</span>
          </div>
        </header>
        <div className="flex-1 p-4 sm:p-6 space-y-6 max-w-7xl w-full mx-auto">{body()}</div>
      </div>

      <nav className="lg:hidden fixed bottom-0 inset-x-0 z-30 border-t border-[var(--egvox-border-default)] bg-[var(--egvox-bg-surface)]/95 backdrop-blur grid grid-cols-5 py-1.5 text-[10px]">
        {bottomNav.map((nav) => { const Icon = nav.icon; const active = activeTab === nav.id; return (
          <button key={nav.id + nav.label} type="button" onClick={() => setActiveTab(nav.id)} className={`flex flex-col items-center justify-center gap-0.5 py-1 font-semibold ${active ? 'text-[#027F86] dark:text-[#04B8B4]' : 'text-[var(--egvox-text-muted)]'}`}>
            <Icon className="h-4 w-4" /><span>{nav.label}</span></button>); })}
      </nav>
    </div>
  );
};
