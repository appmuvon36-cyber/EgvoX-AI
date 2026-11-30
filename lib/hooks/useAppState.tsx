'use client';

import React, { createContext, useContext, useEffect, useState, useSyncExternalStore } from 'react';
import {
  ActiveWorkOrder,
  ActivityCategorySlug,
  AdminAuditLogEntry,
  AdminDisputeCase,
  AdminEnterpriseDeal,
  AdminFinanceRecord,
  AdminModerationListing,
  AdminRbacRole,
  AdminRightsRecord,
  AdminVerificationCase,
  CaptureSpecification,
  FreelancerServiceListing,
  Locale,
  NegotiationOffer,
  OpsAnnotationProject,
  OpsDeliveryPackage,
  OpsProjectPackage,
  OpsQuarantineItem,
  OpsUploadSession,
  OrderReviewRecord,
  PayoutRequestRecord,
  ProjectListing,
  PublicUserRole,
  RecruiterWalletBalance,
  RecruitmentOffer,
  SavedProposal,
  StructuredClarification,
  SubmissionFileItem,
  TopUpRecord,
  WorkspaceNotification,
} from '@/packages/shared-types';
import { ACTIVITY_CATEGORIES } from '@/lib/catalog-data';

// Recruitment funding is unavailable until the Phase 08 payment-provider adapter confirms settled funds.
// All values stay zero and `providerConfigured` is false, so the UI must show "not available", never a balance.
const EMPTY_RECRUITER_FUNDING: RecruiterWalletBalance = {
  settledBalanceIDR: 0, availableBalanceIDR: 0, reservedBalanceIDR: 0, committedBalanceIDR: 0,
  paidOutIDR: 0, pendingTopUpIDR: 0, minPolicyIDR: 0, vendorKybVerified: false, providerConfigured: false,
};

interface EnterpriseInquiryRecord {
  id: string;
  companyName: string;
  country: string;
  website?: string;
  businessEmail: string;
  contactPerson: string;
  contactPhone?: string;
  domainCategory?: string;
  deliveryFormat?: string;
  targetDeadline?: string;
  estimatedVolume: string;
  requirementSummary: string;
  attachmentName?: string;
  status: 'submitted';
  createdAt: string;
}

export interface ReportListingTarget {
  type: 'project' | 'service';
  slug: string;
  title: string;
}

export interface CreateRecruitmentOfferInput {
  freelancer: FreelancerServiceListing;
  workType: RecruitmentOffer['workType'];
  projectTitle: string;
  projectSlug?: string;
  volumeHours: number;
  specVersion: string;
  deadline: string;
  grossFeeIDR: number;
  bindingType: 'binding' | 'screening';
  milestonesSummary: string;
  revisionsCount: number;
  acceptanceSummary: string;
  expiresAt: string;
  saveAsDraft?: boolean;
  conflictCheckPassed?: boolean;
  note?: string;
}

interface AppStateContextValue {
  locale: Locale;
  setLocale: (l: Locale) => void;
  theme: 'light' | 'dark';
  toggleTheme: () => void;
  activeRole: PublicUserRole;
  setActiveRole: (r: PublicUserRole) => void;
  savedSlugs: string[];
  toggleSaved: (slug: string, label?: string) => void;
  proposals: SavedProposal[];
  submitProposal: (p: Omit<SavedProposal, 'id' | 'status' | 'createdAt'>) => void;
  withdrawProposal: (proposalId: string) => void;
  inquiries: EnterpriseInquiryRecord[];
  submitEnterpriseInquiry: (
    inq: Omit<EnterpriseInquiryRecord, 'id' | 'status' | 'createdAt'>
  ) => void;
  workOrders: ActiveWorkOrder[];
  acknowledgedOrderIds: string[];
  acknowledgeOrderSpec: (orderId: string) => void;
  recordMilestoneFunding: (orderCode: string, note: string, amountIDR: number) => void;
  notifications: WorkspaceNotification[];
  markNotificationRead: (id: string) => void;
  markAllNotificationsRead: () => void;
  notificationsModalOpen: boolean;
  setNotificationsModalOpen: (open: boolean) => void;
  submissionFiles: SubmissionFileItem[];
  submitReworkOrDispute: (fileId: string, note: string, mode: 'rework' | 'appeal') => void;
  offers: NegotiationOffer[];
  respondOffer: (
    offerId: string,
    decision: 'accepted' | 'rejected' | 'countered',
    counterRate?: number,
    note?: string
  ) => void;
  // v1.3 Recruitment & Recruiter Wallet Ledger
  recruiterWallet: RecruiterWalletBalance;
  topUpHistory: TopUpRecord[];
  submitWalletTopUp: (
    amountIDR: number,
    method: TopUpRecord['method'],
    immediateSettle?: boolean
  ) => void;
  settlePendingTopUp: (topUpId: string) => void;
  topUpModalOpen: boolean;
  setTopUpModalOpen: (open: boolean) => void;
  recruitmentOffers: RecruitmentOffer[];
  createRecruitmentOffer: (input: CreateRecruitmentOfferInput) => {
    ok: boolean;
    error?: string;
    offerCode?: string;
  };
  respondRecruitmentOffer: (
    offerId: string,
    decision: 'accepted' | 'rejected' | 'withdrawn' | 'countered',
    counterPayload?: {
      grossFeeIDR: number;
      scopeDelta: string;
      note: string;
      actorRole: 'recruiter' | 'freelancer';
    }
  ) => void;
  clarifications: StructuredClarification[];
  submitClarification: (
    offerCode: string,
    projectTitle: string,
    topic: StructuredClarification['topic'],
    question: string,
    senderRole?: 'recruiter' | 'freelancer'
  ) => void;
  resolveClarification: (clarificationId: string, answer: string) => void;
  recruitModalTarget: FreelancerServiceListing | null;
  openRecruitModal: (service: FreelancerServiceListing | null) => void;
  availableBalance: number;
  payoutHistory: PayoutRequestRecord[];
  requestPayout: (amount: number, destination: string) => void;
  reviews: OrderReviewRecord[];
  submitOrderReview: (
    targetName: string,
    workOrderCode: string,
    rating: number,
    comment: string
  ) => void;
  customProjects: ProjectListing[];
  createVendorProject: (input: {
    title: string;
    category: ProjectListing['category'];
    dataType: ProjectListing['dataType'];
    targetVolume: number;
    ratePerUnit: number;
    showBudgetDisclosure?: boolean;
    location: string;
    summary: string;
    deadline?: string;
    applicationCloseDate?: string;
    perspective?: CaptureSpecification['perspective'];
    mounting?: CaptureSpecification['mounting'];
    deviceRequirement?: string;
    resolution?: string;
    frameRate?: string;
    codecFormat?: string;
    orientation?: CaptureSpecification['orientation'];
    clipDuration?: string;
    audioPolicy?: CaptureSpecification['audioPolicy'];
    consentPolicy?: string;
    annotationRequired?: ProjectListing['annotationRequired'];
    acceptanceCriteria?: string[];
    rightsSummary?: string;
  }) => void;
  customServices: FreelancerServiceListing[];
  pausedServiceIds: string[];
  toggleServiceAvailability: (serviceId: string, title?: string) => void;
  createFreelancerService: (input: {
    title: string;
    roleType: FreelancerServiceListing['roleType'];
    location: string;
    description: string;
    categories?: ActivityCategorySlug[];
    capacityLabel?: string;
    deliverySla?: string;
    equipment?: string[];
    equipmentSummary?: string;
    resolutionFps?: string;
    annotationTools?: string[];
    supportedSchemas?: string[];
    tags?: string[];
    exclusions?: string[];
    terms?: string[];
    portfolioTitle?: string;
    portfolioImage?: string;
    conflictDisclosureDeclared?: boolean;
    conflictDisclosureText?: string;
  }) => void;
  kycStatus: 'verified' | 'pending_review';
  submitKyc: (docType: string) => void;
  toastMessage: string | null;
  showToast: (msg: string) => void;
  proposalModalProject: ProjectListing | null;
  openProposalModal: (project: ProjectListing | null) => void;
  reportListingModal: ReportListingTarget | null;
  openReportModal: (target: ReportListingTarget | null) => void;
  // Data Operations Workspace State
  opsProjects: OpsProjectPackage[];
  createOpsWorkPackage: (input: {
    nameId: string;
    clientName: string;
    totalPackages: number;
    specVersion: string;
    deadline: string;
  }) => void;
  opsUploadSessions: OpsUploadSession[];
  opsQuarantineItems: OpsQuarantineItem[];
  opsAnnotationProjects: OpsAnnotationProject[];
  opsDeliveryPackages: OpsDeliveryPackage[];
  acceptedEnterpriseDeliveries: string[];
  acceptEnterpriseDelivery: (pkgId: string, decision?: 'accepted' | 'revision') => void;
  createOpsUploadSession: (projectCode: string, fileName: string, sizeLabel: string) => void;
  updateQuarantineDecision: (
    itemId: string,
    nextStatus: OpsQuarantineItem['status'],
    reasonCode?: string
  ) => void;
  updateAnnotationProjectStatus: (
    projectId: string,
    status: OpsAnnotationProject['status'],
    progressPercent?: number
  ) => void;
  dispatchDeliveryPackage: (pkgId: string) => void;
  // Super Admin Control Plane State
  adminVerifications: AdminVerificationCase[];
  decideVerification: (
    id: string,
    status: AdminVerificationCase['status']
  ) => void;
  adminModerations: AdminModerationListing[];
  decideModeration: (
    id: string,
    status: AdminModerationListing['status'],
    note?: string
  ) => void;
  adminEnterpriseDeals: AdminEnterpriseDeal[];
  advanceEnterpriseDeal: (
    id: string,
    stage: AdminEnterpriseDeal['stage']
  ) => void;
  adminFinanceRecords: AdminFinanceRecord[];
  approveFinanceRecord: (id: string) => void;
  adminRightsRecords: AdminRightsRecord[];
  updateRightsStatus: (id: string, status: AdminRightsRecord['status']) => void;
  adminDisputes: AdminDisputeCase[];
  resolveDisputeCase: (
    id: string,
    status: AdminDisputeCase['status'],
    rationale: string
  ) => void;
  adminAuditLogs: AdminAuditLogEntry[];
  appendAuditLog: (
    activity: string,
    target: string,
    actorCode?: string,
    actorRole?: string,
    isBreakGlass?: boolean
  ) => void;
  adminRbacRoles: AdminRbacRole[];
  updateRbacRolePermissions: (roleId: string, permissions: string[]) => void;
}

const AppStateContext = createContext<AppStateContextValue | null>(null);

let memoryLocale: Locale = 'en';
let memoryTheme: 'light' | 'dark' = 'light';

function subscribeClientPrefs(callback: () => void) {
  window.addEventListener('storage', callback);
  window.addEventListener('egvox-prefs', callback);
  return () => {
    window.removeEventListener('storage', callback);
    window.removeEventListener('egvox-prefs', callback);
  };
}

function getLocaleClient(): Locale {
  // ADR-0003: the URL is the source of truth — /id/* is Bahasa Indonesia, everything else is English.
  const path = window.location.pathname;
  memoryLocale = path === '/id' || path.startsWith('/id/') ? 'id' : 'en';
  return memoryLocale;
}

function getThemeClient(): 'light' | 'dark' {
  try {
    const saved = window.localStorage.getItem('egvox_theme');
    if (saved === 'light' || saved === 'dark') {
      memoryTheme = saved;
      return saved;
    }
  } catch {
    // ignore storage errors
  }
  return memoryTheme;
}

const getLocaleServer = (): Locale => 'en';
const getThemeServer = (): 'light' | 'dark' => 'light';

export const AppStateProvider: React.FC<{ children: React.ReactNode }> = ({
  children,
}) => {
  const locale = useSyncExternalStore(
    subscribeClientPrefs,
    getLocaleClient,
    getLocaleServer
  );
  const theme = useSyncExternalStore(
    subscribeClientPrefs,
    getThemeClient,
    getThemeServer
  );
  useEffect(() => {
    document.documentElement.lang = locale;
  }, [locale]);
  const [activeRole, setActiveRole] = useState<PublicUserRole>('guest');
  const [savedSlugs, setSavedSlugs] = useState<string[]>([]);
  const [proposals, setProposals] = useState<SavedProposal[]>([]);
  const [inquiries, setInquiries] = useState<EnterpriseInquiryRecord[]>([]);
  const [workOrders, setWorkOrders] = useState<ActiveWorkOrder[]>([]);
  const [notifications, setNotifications] = useState<WorkspaceNotification[]>([]);
  const [notificationsModalOpen, setNotificationsModalOpen] = useState(false);
  const [submissionFiles, setSubmissionFiles] = useState<SubmissionFileItem[]>([]);
  const [offers, setOffers] = useState<NegotiationOffer[]>([]);
  const [recruiterWallet, setRecruiterWallet] = useState<RecruiterWalletBalance>(EMPTY_RECRUITER_FUNDING);
  const [topUpHistory, setTopUpHistory] = useState<TopUpRecord[]>([]);
  const [topUpModalOpen, setTopUpModalOpen] = useState(false);
  const [recruitmentOffers, setRecruitmentOffers] = useState<RecruitmentOffer[]>([]);
  const [clarifications, setClarifications] = useState<StructuredClarification[]>([]);
  const [availableBalance, setAvailableBalance] = useState<number>(0);
  const [payoutHistory, setPayoutHistory] = useState<PayoutRequestRecord[]>([]);
  const [reviews, setReviews] = useState<OrderReviewRecord[]>([]);
  const [customProjects, setCustomProjects] = useState<ProjectListing[]>([]);
  const [customServices, setCustomServices] = useState<FreelancerServiceListing[]>([]);
  const [pausedServiceIds, setPausedServiceIds] = useState<string[]>([]);
  const [acknowledgedOrderIds, setAcknowledgedOrderIds] = useState<string[]>([]);
  const [acceptedEnterpriseDeliveries, setAcceptedEnterpriseDeliveries] = useState<string[]>([]);
  const [kycStatus, setKycStatus] = useState<'verified' | 'pending_review'>('pending_review');

  const [toastMessage, setToastMessage] = useState<string | null>(null);
  const [proposalModalProject, setProposalModalProject] =
    useState<ProjectListing | null>(null);
  const [recruitModalTarget, setRecruitModalTarget] =
    useState<FreelancerServiceListing | null>(null);
  const [reportListingModal, setReportListingModal] =
    useState<ReportListingTarget | null>(null);

  // Data Operations Shared State
  const [opsProjects, setOpsProjects] =
    useState<OpsProjectPackage[]>([]);
  const [opsUploadSessions, setOpsUploadSessions] = useState<OpsUploadSession[]>([]);
  const [opsQuarantineItems, setOpsQuarantineItems] = useState<
    OpsQuarantineItem[]
  >([]);
  const [opsAnnotationProjects, setOpsAnnotationProjects] = useState<
    OpsAnnotationProject[]
  >([]);
  const [opsDeliveryPackages, setOpsDeliveryPackages] = useState<
    OpsDeliveryPackage[]
  >([]);

  // Super Admin Control Plane Shared State
  const [adminVerifications, setAdminVerifications] = useState<
    AdminVerificationCase[]
  >([]);
  const [adminModerations, setAdminModerations] = useState<
    AdminModerationListing[]
  >([]);
  const [adminEnterpriseDeals, setAdminEnterpriseDeals] = useState<
    AdminEnterpriseDeal[]
  >([]);
  const [adminFinanceRecords, setAdminFinanceRecords] = useState<
    AdminFinanceRecord[]
  >([]);
  const [adminRightsRecords, setAdminRightsRecords] = useState<
    AdminRightsRecord[]
  >([]);
  const [adminDisputes, setAdminDisputes] = useState<AdminDisputeCase[]>([]);
  const [adminAuditLogs, setAdminAuditLogs] = useState<AdminAuditLogEntry[]>([]);
  const [adminRbacRoles, setAdminRbacRoles] = useState<AdminRbacRole[]>([]);

  useEffect(() => {
    const root = document.documentElement;
    if (theme === 'dark') {
      root.classList.add('dark');
    } else {
      root.classList.remove('dark');
    }
    root.lang = locale;
  }, [theme, locale]);

  const setLocale = (nextLocale: Locale) => {
    memoryLocale = nextLocale;
    document.cookie = `egvox_locale=${nextLocale}; path=/; max-age=31536000; samesite=lax`;
    const { pathname, search, hash } = window.location;
    const bare = pathname === '/id' ? '/' : pathname.startsWith('/id/') ? pathname.slice(3) : pathname;
    const target = nextLocale === 'id' ? (bare === '/' ? '/id' : '/id' + bare) : bare;
    if (target !== pathname) window.location.assign(target + search + hash);
    else window.dispatchEvent(new Event('egvox-prefs'));
  };

  const showToast = (msg: string) => {
    setToastMessage(msg);
    setTimeout(() => {
      setToastMessage((prev) => (prev === msg ? null : prev));
    }, 3600);
  };

  // AGENTS.md §4: no local simulation of business outcomes. Actions either point to the real FastAPI-backed
  // workflow or state honestly that the capability is delivered by a later phase.
  const honestUnavailable = (path: string) => {
    showToast(locale === 'id'
      ? `Tindakan ini diproses melalui alur terautentikasi di ${path}. Tidak ada perubahan yang disimpan di sini.`
      : `This action is handled by the authenticated workflow at ${path}. Nothing was saved here.`);
  };
  const phaseUnavailable = (phase: string) => {
    showToast(locale === 'id'
      ? `Fitur ini belum tersedia (${phase}). Tidak ada data yang dibuat atau diubah.`
      : `This capability is not available yet (${phase}). No data was created or changed.`);
  };

  const toggleTheme = () => {
    const next = theme === 'light' ? 'dark' : 'light';
    memoryTheme = next;
    try {
      window.localStorage.setItem('egvox_theme', next);
    } catch {
      // ignore storage errors
    }
    window.dispatchEvent(new Event('egvox-prefs'));
  };

  const toggleSaved = (slug: string, label?: string) => {
    setSavedSlugs((prev) => {
      const exists = prev.includes(slug);
      const next = exists ? prev.filter((s) => s !== slug) : [...prev, slug];
      showToast(
        locale === 'id'
          ? exists
            ? `${label || 'Item'} dihapus dari daftar tersimpan.`
            : `${label || 'Item'} disimpan ke daftar Anda.`
          : exists
          ? `${label || 'Item'} removed from saved items.`
          : `${label || 'Item'} saved to your list.`
      );
      return next;
    });
  };

  const submitProposal = (
    p: Omit<SavedProposal, 'id' | 'status' | 'createdAt'>
  ) => {
    honestUnavailable('/marketplace/projects');
  };

  const withdrawProposal = (proposalId: string) => {
    honestUnavailable('/freelancer/applications');
  };

  const acknowledgeOrderSpec = (orderId: string) => {
    honestUnavailable('/work-orders');
  };

  const recordMilestoneFunding = (
    orderCode: string,
    note: string,
    amountIDR: number
  ) => {
    phaseUnavailable('Phase 08 — Payment & Financial Ledger');
  };

  const acceptEnterpriseDelivery = (
    pkgId: string,
    decision: 'accepted' | 'revision' = 'accepted'
  ) => {
    phaseUnavailable('Phase 16 — Enterprise Dataset Production');
  };

  const submitEnterpriseInquiry = (
    inq: Omit<EnterpriseInquiryRecord, 'id' | 'status' | 'createdAt'>
  ) => {
    honestUnavailable('/enterprise/partnership');
  };

  const markNotificationRead = (id: string) => {
    setNotifications((prev) =>
      prev.map((n) => (n.id === id ? { ...n, read: true } : n))
    );
  };

  const markAllNotificationsRead = () => {
    setNotifications((prev) => prev.map((n) => ({ ...n, read: true })));
  };

  const submitWalletTopUp = (
    amountIDR: number,
    method: TopUpRecord['method'],
    immediateSettle = true
  ) => {
    phaseUnavailable('Phase 08 — Payment & Financial Ledger');
  };

  const settlePendingTopUp = (topUpId: string) => {
    phaseUnavailable('Phase 08 — Payment & Financial Ledger');
  };

  const createRecruitmentOffer = (input: CreateRecruitmentOfferInput) => {
    honestUnavailable('/vendor/recruitment');
    return { ok: false, error: 'Use the authenticated recruitment workflow at /vendor/recruitment.' };
  };

  const respondRecruitmentOffer = (
    offerId: string,
    decision: 'accepted' | 'rejected' | 'withdrawn' | 'countered',
    counterPayload?: {
      grossFeeIDR: number;
      scopeDelta: string;
      note: string;
      actorRole: 'recruiter' | 'freelancer';
    }
  ) => {
    honestUnavailable('/freelancer/recruitment-inbox');
  };

  const submitClarification = (
    offerCode: string,
    projectTitle: string,
    topic: StructuredClarification['topic'],
    question: string,
    senderRole: 'recruiter' | 'freelancer' = 'freelancer'
  ) => {
    honestUnavailable('/freelancer/recruitment-inbox');
  };

  const resolveClarification = (clarificationId: string, answer: string) => {
    honestUnavailable('/vendor/recruitment');
  };

  const submitReworkOrDispute = (
    fileId: string,
    note: string,
    mode: 'rework' | 'appeal'
  ) => {
    phaseUnavailable('Phase 11 — Data QA & Acceptance');
  };

  const respondOffer = (
    offerId: string,
    decision: 'accepted' | 'rejected' | 'countered',
    counterRate?: number,
    note?: string
  ) => {
    honestUnavailable('/freelancer/recruitment-inbox');
  };

  const requestPayout = (amount: number, destination: string) => {
    phaseUnavailable('Phase 08 — Payment & Financial Ledger');
  };

  const submitOrderReview = (
    targetName: string,
    workOrderCode: string,
    rating: number,
    comment: string
  ) => {
    phaseUnavailable('Phase 11 — Data QA & Acceptance');
  };

  const createVendorProject = (input: {
    title: string;
    category: ProjectListing['category'];
    dataType: ProjectListing['dataType'];
    targetVolume: number;
    ratePerUnit: number;
    showBudgetDisclosure?: boolean;
    location: string;
    summary: string;
    deadline?: string;
    applicationCloseDate?: string;
    perspective?: CaptureSpecification['perspective'];
    mounting?: CaptureSpecification['mounting'];
    deviceRequirement?: string;
    resolution?: string;
    frameRate?: string;
    codecFormat?: string;
    orientation?: CaptureSpecification['orientation'];
    clipDuration?: string;
    audioPolicy?: CaptureSpecification['audioPolicy'];
    consentPolicy?: string;
    annotationRequired?: ProjectListing['annotationRequired'];
    acceptanceCriteria?: string[];
    rightsSummary?: string;
  }) => {
    honestUnavailable('/vendor/portal');
  };

  const toggleServiceAvailability = (serviceId: string, title?: string) => {
    honestUnavailable('/freelancer/dashboard?tab=services');
  };

  const createFreelancerService = (input: {
    title: string;
    roleType: FreelancerServiceListing['roleType'];
    location: string;
    description: string;
    categories?: ActivityCategorySlug[];
    capacityLabel?: string;
    deliverySla?: string;
    equipment?: string[];
    equipmentSummary?: string;
    resolutionFps?: string;
    annotationTools?: string[];
    supportedSchemas?: string[];
    tags?: string[];
    exclusions?: string[];
    terms?: string[];
    portfolioTitle?: string;
    portfolioImage?: string;
    conflictDisclosureDeclared?: boolean;
    conflictDisclosureText?: string;
  }) => {
    honestUnavailable('/freelancer/dashboard?tab=services');
  };

  const submitKyc = (docType: string) => {
    honestUnavailable('/account/verification');
  };

  // ================= DATA OPERATIONS HANDLERS =================
  const createOpsWorkPackage = (input: {
    nameId: string;
    clientName: string;
    totalPackages: number;
    specVersion: string;
    deadline: string;
  }) => {
    phaseUnavailable('Phase 15 — Official Project & Workforce Operations');
  };

  const createOpsUploadSession = (
    projectCode: string,
    fileName: string,
    sizeLabel: string
  ) => {
    phaseUnavailable('Phase 09 — Private Media Submission & Storage');
  };

  const updateQuarantineDecision = (
    itemId: string,
    nextStatus: OpsQuarantineItem['status'],
    reasonCode?: string
  ) => {
    phaseUnavailable('Phase 09 — Private Media Submission & Storage');
  };

  const updateAnnotationProjectStatus = (
    projectId: string,
    status: OpsAnnotationProject['status'],
    progressPercent?: number
  ) => {
    phaseUnavailable('Phase 12 — Annotation Workspace');
  };

  const dispatchDeliveryPackage = (pkgId: string) => {
    phaseUnavailable('Phase 13 — Dataset Packaging & Delivery');
  };

  // ================= SUPER ADMIN HANDLERS =================
  const appendAuditLog = (
    activity: string,
    target: string,
    actorCode = 'SA-001',
    actorRole = 'Super Admin',
    isBreakGlass = false
  ) => {
    // Audit events are written server-side by FastAPI; the browser never fabricates audit records.
  };

  const decideVerification = (
    id: string,
    status: AdminVerificationCase['status']
  ) => {
    honestUnavailable('/admin');
  };

  const decideModeration = (
    id: string,
    status: AdminModerationListing['status'],
    note?: string
  ) => {
    honestUnavailable('/admin');
  };

  const advanceEnterpriseDeal = (
    id: string,
    stage: AdminEnterpriseDeal['stage']
  ) => {
    phaseUnavailable('Phase 14 — Enterprise Partnership & CRM');
  };

  const approveFinanceRecord = (id: string) => {
    phaseUnavailable('Phase 08/17 — Finance and Control Plane');
  };

  const updateRightsStatus = (
    id: string,
    status: AdminRightsRecord['status']
  ) => {
    phaseUnavailable('Phase 17 — Super Admin & Data Operations Control Plane');
  };

  const resolveDisputeCase = (
    id: string,
    status: AdminDisputeCase['status'],
    rationale: string
  ) => {
    phaseUnavailable('Phase 11/17 — QA, Disputes and Control Plane');
  };

  const updateRbacRolePermissions = (roleId: string, permissions: string[]) => {
    phaseUnavailable('Phase 17 — Super Admin & Data Operations Control Plane');
  };

  return (
    <AppStateContext.Provider
      value={{
        locale,
        setLocale,
        theme,
        toggleTheme,
        activeRole,
        setActiveRole,
        savedSlugs,
        toggleSaved,
        proposals,
        submitProposal,
        withdrawProposal,
        inquiries,
        submitEnterpriseInquiry,
        workOrders,
        acknowledgedOrderIds,
        acknowledgeOrderSpec,
        recordMilestoneFunding,
        notifications,
        markNotificationRead,
        markAllNotificationsRead,
        notificationsModalOpen,
        setNotificationsModalOpen,
        submissionFiles,
        submitReworkOrDispute,
        offers,
        respondOffer,
        recruiterWallet,
        topUpHistory,
        submitWalletTopUp,
        settlePendingTopUp,
        topUpModalOpen,
        setTopUpModalOpen,
        recruitmentOffers,
        createRecruitmentOffer,
        respondRecruitmentOffer,
        clarifications,
        submitClarification,
        resolveClarification,
        recruitModalTarget,
        openRecruitModal: setRecruitModalTarget,
        availableBalance,
        payoutHistory,
        requestPayout,
        reviews,
        submitOrderReview,
        customProjects,
        createVendorProject,
        customServices,
        pausedServiceIds,
        toggleServiceAvailability,
        createFreelancerService,
        kycStatus,
        submitKyc,
        toastMessage,
        showToast,
        proposalModalProject,
        openProposalModal: setProposalModalProject,
        reportListingModal,
        openReportModal: setReportListingModal,
        opsProjects,
        createOpsWorkPackage,
        opsUploadSessions,
        opsQuarantineItems,
        opsAnnotationProjects,
        opsDeliveryPackages,
        acceptedEnterpriseDeliveries,
        acceptEnterpriseDelivery,
        createOpsUploadSession,
        updateQuarantineDecision,
        updateAnnotationProjectStatus,
        dispatchDeliveryPackage,
        adminVerifications,
        decideVerification,
        adminModerations,
        decideModeration,
        adminEnterpriseDeals,
        advanceEnterpriseDeal,
        adminFinanceRecords,
        approveFinanceRecord,
        adminRightsRecords,
        updateRightsStatus,
        adminDisputes,
        resolveDisputeCase,
        adminAuditLogs,
        appendAuditLog,
        adminRbacRoles,
        updateRbacRolePermissions,
      }}
    >
      {children}
      {toastMessage && (
        <div
          role="status"
          aria-live="polite"
          className="fixed bottom-20 sm:bottom-5 right-4 z-[60] max-w-sm rounded-xl border border-[#027F86]/30 bg-[#102326] px-4 py-3 text-xs font-medium text-white shadow-xl"
        >
          {toastMessage}
        </div>
      )}
    </AppStateContext.Provider>
  );
};

export function useAppState() {
  const ctx = useContext(AppStateContext);
  if (!ctx) {
    throw new Error('useAppState must be used inside AppStateProvider');
  }
  return ctx;
}
