export interface ApiErrorEnvelope {
  error: { code: string; message: string; details?: Record<string, unknown> };
  request_id?: string;
}

export interface ProfileDTO {
  id: string;
  display_name: string | null;
  phone: string | null;
  country_code: string | null;
  city: string | null;
  bio: string | null;
  status: 'active' | 'suspended' | 'deleted';
  onboarding_completed_at: string | null;
  locale: 'id' | 'en';
  timezone: string;
  active_organization_id: string | null;
}

export interface MeDTO {
  user_id: string;
  email: string;
  profile: ProfileDTO;
}

export interface RoleDTO {
  id: string;
  display_name: string;
  scope: 'persona' | 'organization' | 'platform';
  organization_id: string | null;
  status: string;
}

export interface RoleListDTO {
  items: RoleDTO[];
}

export interface SessionDTO {
  authenticated: boolean;
  user_id: string;
  aal: 'aal1' | 'aal2';
  recent_mfa: boolean;
  expires_at: number | null;
}

export interface OrganizationDTO {
  id: string;
  kind: 'vendor' | 'enterprise';
  legal_name: string;
  verification_status: 'draft' | 'submitted' | 'under_review' | 'changes_requested' | 'approved' | 'rejected';
  role_id: string | null;
  membership_status: string | null;
  created_at: string;
}

export interface OrganizationListDTO {
  items: OrganizationDTO[];
}

export interface InvitationDTO {
  id: string;
  email: string;
  role_id: string;
  status: 'pending' | 'accepted' | 'rejected' | 'revoked' | 'expired';
  expires_at: string;
  created_at: string | null;
  delivery_status?: 'pending' | 'sent' | 'failed' | null;
  delivery_attempts?: number | null;
}

export interface VerificationCaseDTO {
  id: string;
  subject_type: 'freelancer' | 'organization';
  subject_id: string;
  case_type: string;
  status: 'draft' | 'submitted' | 'under_review' | 'changes_requested' | 'approved' | 'rejected';
  review_reason: string | null;
  created_at: string;
  submitted_at: string | null;
  reviewed_at: string | null;
}

export interface VerificationDocumentDTO {
  id: string;
  document_type: string;
  original_filename: string;
  mime_type: 'application/pdf' | 'image/jpeg' | 'image/png';
  size_bytes: number;
  created_at: string | null;
}


export interface ProfilePatchRequest {
  display_name?: string | null; phone?: string | null; country_code?: string | null;
  city?: string | null; bio?: string | null; locale?: 'id' | 'en' | null; timezone?: string | null;
}
export interface FreelancerOnboardingRequest {
  persona_roles: Array<'freelancer_contributor' | 'freelancer_annotator' | 'freelancer_qa_specialist'>;
  country_code: string; city: string; bio?: string | null;
}
export interface OrganizationOnboardingRequest {
  kind: 'vendor' | 'enterprise'; legal_name: string; trading_name?: string | null;
  country_code: string; registration_identifier: string; website?: string | null;
  business_email: string; address: Record<string, unknown>; industry: string;
  contact_person: string; authorized_representative: string; business_purpose: string;
  terms_accepted: true; terms_version: '2026-11-26';
}
export interface MemberDTO {
  id: string; user_id: string; display_name: string | null; role_id: string;
  status: 'active' | 'suspended' | 'removed'; created_at: string;
}
export interface MemberListDTO { items: MemberDTO[] }
export interface MembershipStatusRequest { status: MemberDTO['status'] }
export interface InvitationCreateRequest { email: string; role_id: string; expires_in_days?: number }
export interface InvitationTokenRequest { token: string }
export interface InvitationListDTO { items: InvitationDTO[] }
export interface InvitationDeliveryDTO {
  status: 'pending' | 'sent' | 'failed';
  attempts: number;
  error_code?: string | null;
}
export type InvitationAcceptDTO = { status: 'accepted'; organization_id: string };
export type InvitationRejectDTO = { status: 'rejected' };
export type InvitationRevokeDTO = { status: 'revoked' };
export interface InvitationCreateResponseDTO {
  invitation: Pick<InvitationDTO, 'id' | 'email' | 'role_id' | 'status' | 'expires_at'>;
  delivery: InvitationDeliveryDTO;
}
export interface InvitationResendResponseDTO {
  invitation: Pick<InvitationDTO, 'id' | 'email' | 'role_id' | 'expires_at'> & { organization_id: string };
  delivery: InvitationDeliveryDTO;
}
export interface OrganizationContextDTO { active_organization_id: string }
export interface VerificationCreateRequest {
  subject_type: 'freelancer' | 'organization'; subject_id?: string | null;
  case_type: string; notes?: string | null;
}
export interface VerificationDecisionRequest {
  status: 'under_review' | 'changes_requested' | 'approved' | 'rejected'; reason?: string | null;
}
export interface VerificationStatusDTO { items: VerificationCaseDTO[] }
export interface VerificationDocumentListDTO { items: VerificationDocumentDTO[] }
export interface VerificationDownloadDTO { url: string; expires_in: 300 }
export interface AuthSessionStateDTO {
  authenticated: boolean; user?: { id: string; email: string }; aal?: 'aal1' | 'aal2';
}
export interface AuthActionResultDTO {
  ok: boolean; needs_email_verification?: boolean; user?: { id: string; email: string };
}
export interface MfaFactorDTO {
  id: string; factor_type: 'totp'; status: 'unverified' | 'verified'; friendly_name?: string;
}
export interface MfaFactorListDTO { all: MfaFactorDTO[]; totp: MfaFactorDTO[] }


export type PublicContentType = 'landing_section' | 'faq' | 'resource';
export type PublicContentStatus = 'draft' | 'published' | 'scheduled' | 'archived';
export interface PublicContentDTO {
  id: string;
  content_type: PublicContentType;
  slug: string;
  locale: 'id' | 'en';
  title: string;
  summary: string | null;
  body: string;
  seo_title: string | null;
  seo_description: string | null;
  featured_image_url: string | null;
  sort_order: number;
  updated_at: string;
}
export interface AdminContentDTO extends PublicContentDTO {
  status: PublicContentStatus;
  publish_at: string | null;
  published_at: string | null;
  created_by: string | null;
  updated_by: string | null;
  created_at: string;
}
export interface PublicContentListDTO { items: PublicContentDTO[] }
export interface AdminContentListDTO { items: AdminContentDTO[] }
export interface PublicContentCreateRequest {
  content_type: PublicContentType;
  slug: string;
  locale: 'id' | 'en';
  title: string;
  summary?: string | null;
  body: string;
  seo_title?: string | null;
  seo_description?: string | null;
  featured_image_url?: string | null;
  sort_order?: number;
}
export type PublicContentUpdateRequest = Partial<Omit<PublicContentCreateRequest, 'content_type'>>;
export interface EnterpriseInquiryCreateRequest {
  company_name: string;
  country: string;
  company_website?: string | null;
  business_email: string;
  contact_person: string;
  contact_phone: string;
  domain_category: string;
  estimated_volume: string;
  delivery_format?: string | null;
  target_deadline?: string | null;
  requirement_summary: string;
  consent_to_contact: true;
  locale: 'id' | 'en';
  source: 'corporate_website' | 'enterprise_partnership';
  fax_number?: string;
  specification?: { activity_slugs: string[]; use_cases: string[]; modalities: string[]; annotation_types: string[]; device_types: string[]; delivery_formats: string[]; target_countries: string[] };
}
export interface EnterpriseInquirySubmissionDTO {
  id: string;
  status: 'submitted';
  created_at: string;
}
export interface EnterpriseInquiryDTO {
  id: string;
  company_name: string;
  country: string;
  company_website: string | null;
  business_email: string;
  contact_person: string;
  contact_phone: string;
  domain_category: string;
  estimated_volume: string;
  delivery_format: string | null;
  target_deadline: string | null;
  requirement_summary: string;
  locale: 'id' | 'en';
  source: 'corporate_website' | 'enterprise_partnership';
  status: 'submitted' | 'reviewing' | 'contacted' | 'qualified' | 'closed';
  created_at: string;
  updated_at: string;
}


export type FreelancerRoleId = 'freelancer_contributor' | 'freelancer_annotator' | 'freelancer_qa_specialist';
export type FreelancerAvailability = 'available' | 'limited' | 'unavailable';
export type FreelancerCapacityPeriod = 'day' | 'week' | 'month';
export type FreelancerReviewStatus = 'draft' | 'submitted' | 'under_review' | 'changes_requested' | 'approved' | 'published' | 'suspended' | 'archived' | 'rejected';
export type FreelancerQualificationStatus = 'unverified' | 'pending' | 'verified' | 'rejected';
export type FreelancerSkillCategory = 'capture' | 'annotation' | 'quality_assurance' | 'domain' | 'tool' | 'format';
export interface FreelancerRoleInputDTO { role_id: FreelancerRoleId; role_details: Record<string, unknown> }
export interface FreelancerProfileUpsertRequestDTO {
  public_handle: string; headline: string; biography: string; experience_years: number;
  country_code: string; city: string; coverage: string[]; capacity_units: number;
  capacity_period: FreelancerCapacityPeriod; availability_status: FreelancerAvailability;
  sla_response_hours: number; service_scope: string; exclusions?: string;
  roles: FreelancerRoleInputDTO[];
}
export interface FreelancerProfileRoleDTO {
  role_id: FreelancerRoleId; role_details: Record<string, unknown>;
  qualification_status: FreelancerQualificationStatus; updated_at: string;
}
export interface FreelancerSkillDTO {
  id: string; skill_code: string; display_name: string; category: FreelancerSkillCategory;
  verification_status: FreelancerQualificationStatus; evidence_reference?: string | null;
}
export interface FreelancerProfileDTO {
  user_id: string; public_handle: string; headline: string; biography: string;
  experience_years: number; country_code: string; city: string; coverage: string[];
  capacity_units: number; capacity_period: FreelancerCapacityPeriod;
  availability_status: FreelancerAvailability; sla_response_hours: number;
  service_scope: string; exclusions: string; profile_status: FreelancerReviewStatus;
  review_reason?: string | null; reviewed_at?: string | null;
}
export interface FreelancerProfileResponseDTO {
  profile: FreelancerProfileDTO | null; roles: FreelancerProfileRoleDTO[];
  skills: FreelancerSkillDTO[]; available_roles: FreelancerRoleId[];
}
export interface FreelancerSkillCreateRequestDTO {
  skill_code: string; display_name: string; category: FreelancerSkillCategory;
  evidence_reference?: string | null;
}
export interface FreelancerCapabilityCreateRequestDTO {
  slug: string; role_id: FreelancerRoleId; title: string; summary: string; description: string;
  capability_tags: string[]; equipment_tools: string[]; qualifications: string[];
  technical_details: Record<string, unknown>; skill_ids: string[]; capacity_units: number;
  capacity_period: FreelancerCapacityPeriod; availability_status: FreelancerAvailability;
  sla_response_hours: number; service_scope: string; exclusions?: string;
}
export interface FreelancerCapabilityListingDTO extends Omit<FreelancerCapabilityCreateRequestDTO, 'skill_ids'> {
  id: string; status: FreelancerReviewStatus; skill_ids: string[]; review_reason?: string | null;
  reviewed_at?: string | null; published_at?: string | null; created_at: string; updated_at: string;
}
export interface FreelancerPortfolioRightsRequestDTO {
  listing_id: string; evidence_document_id: string;
  ownership_basis: 'created_by_uploader' | 'licensed' | 'authorized_agent';
  ownership_confirmed: true; consent_confirmed: true; permission_to_publish_preview: true;
  permission_to_redistribute?: boolean; permission_for_commercial_use?: boolean;
  license_identifier: string; permitted_purpose: ['public_portfolio_preview'];
  restriction_notes?: string; rights_evidence_reference: string; anonymized?: boolean;
  consent_expires_at?: string | null; preview_expires_at?: string | null;
}
export interface FreelancerPortfolioAssetDTO {
  id: string; listing_id: string; original_filename: string; mime_type: string;
  size_bytes: number; ownership_basis: string; license_identifier: string;
  permitted_purpose: string[]; redistribution_rights: false; ai_training_allowed: false;
  restriction_notes: string; rights_evidence_reference: string; anonymized: boolean;
  watermark_applied: boolean; consent_expires_at: string | null; preview_expires_at?: string | null; scheduled_takedown_at?: string | null; rights_status: string;
  moderation_status: string; moderation_reason?: string | null; storage_purge_pending: boolean;
  media_kind?: 'image' | 'video'; media_processing_status?: 'quarantined' | 'queued' | 'processing' | 'ready' | 'failed' | 'expired';
  media_error?: string | null; media_duration_seconds?: number | null; media_width?: number | null;
  media_height?: number | null; rights_evidence_document_id?: string | null;
}
export interface FreelancerRightsEvidenceDocumentDTO {
  id: string; evidence_type: 'ownership' | 'consent' | 'license' | 'release' | 'authorization' | 'other';
  document_version: number; original_filename: string; mime_type: string; size_bytes: number;
  checksum_sha256: string; document_status: 'pending' | 'under_review' | 'approved' | 'rejected' | 'revoked' | 'expired';
  reviewer_reason?: string | null; expires_at?: string | null; retention_until: string;
  legal_hold: boolean; is_eligible?: boolean; created_at: string;
}
export interface PublicFreelancerCapabilityDTO {
  id: string; slug: string; role_id: FreelancerRoleId; title: string; summary: string;
  description: string; capability_tags: string[]; equipment_tools: string[]; qualifications: string[];
  qualification_status: FreelancerQualificationStatus; technical_details: Record<string, unknown>;
  capacity_units: number; capacity_period: FreelancerCapacityPeriod;
  availability_status: FreelancerAvailability; sla_response_hours: number;
  service_scope: string; exclusions: string; published_at: string; public_handle: string;
  headline: string; biography: string; experience_years: number; country_code: string; city: string;
  coverage: string[]; skills: Array<Pick<FreelancerSkillDTO, 'display_name' | 'category' | 'verification_status'>>;
  portfolio_previews: Array<{ id: string; media_kind: 'image' | 'video'; preview_endpoint: string; thumbnail_endpoint?: string | null }>;
  recruit_path?: string | null;
}
export interface FreelancerModerationItemDTO {
  resource_type: 'profile' | 'listing' | 'portfolio' | 'skill'; resource_id: string;
  freelancer_user_id: string; title: string; status: string; role_id: FreelancerRoleId | null;
  created_at: string; review_details?: Record<string, unknown>;
}
export interface FreelancerModerationDecisionRequestDTO {
  decision: 'start_review' | 'approve' | 'publish' | 'reject' | 'request_revision' | 'suspend' | 'restore' | 'archive' | 'takedown';
  reason?: string | null;
}

export interface PublicFreelancerProfileDTO {
  public_handle: string; headline: string; biography: string; experience_years: number;
  country_code: string; city: string; coverage: string[];
}
export interface PublicFreelancerProfileServiceDTO {
  slug: string; role_id: FreelancerRoleId; title: string; summary: string;
  capability_tags: string[]; availability_status: FreelancerAvailability;
  capacity_units: number; capacity_period: FreelancerCapacityPeriod;
  qualification_status: FreelancerQualificationStatus;
}
export interface PublicFreelancerProfileResponseDTO {
  profile: PublicFreelancerProfileDTO; services: PublicFreelancerProfileServiceDTO[];
}

export interface FreelancerQualificationDecisionRequestDTO { decision: 'verify' | 'reject' | 'request_revision'; reason?: string | null }


export type VendorProjectStatus = 'draft'|'submitted'|'under_review'|'changes_requested'|'approved'|'published'|'active'|'suspended'|'expired'|'archived'|'rejected'|'closed';
export interface VendorProjectDTO { id:string; slug:string; title:string; summary:string; activity_category:string; status:VendorProjectStatus; current_version:number; published_version:number|null; }
export interface PublicProjectDTO { id:string; slug:string; title:string; summary:string; description:string; activity_category:string; collection_requirements:Record<string,unknown>; activity_subcategory:string|null; target_quantity:number|null; quantity_unit:string; target_duration_days:number|null; geography:Record<string,unknown>; location_constraints:Record<string,unknown>; capture_specification:Record<string,unknown>; privacy_consent_requirements:Record<string,unknown>; annotation_qa_requirements:Record<string,unknown>; acceptance_criteria:string[]; device_requirements:Record<string,unknown>; deadline:string|null; application_closes_at:string|null; published_at:string|null; published_version:number; vendor_name:string; vendor_country:string; vendor_verified:boolean; expired:boolean; applications_open:boolean; }
export interface VendorProjectCreateRequest { slug:string; title:string; summary:string; description:string; activity_category:string; activity_subcategory?:string|null; collection_requirements:Record<string,unknown>; target_quantity?:number|null; quantity_unit:string; target_duration_days?:number|null; geography:Record<string,unknown>; location_constraints:Record<string,unknown>; capture_specification:Record<string,unknown>; privacy_consent_requirements:Record<string,unknown>; annotation_qa_requirements:Record<string,unknown>; milestones:Array<Record<string,unknown>>; acceptance_criteria:string[]; device_requirements:Record<string,unknown>; deadline?:string|null; application_closes_at?:string|null; budget_disclosure?:Record<string,unknown>|null; }
export interface ProjectApplicationDTO { id:string; freelancer_user_id:string; capability_summary:string; status:string; created_at:string; }
export interface ProjectInvitationDTO { id:string; project_id:string; invitation_note:string; status:'pending'|'accepted'|'declined'|'revoked'|'expired'; expires_at:string; }

// Phase 06 — Discovery, Matching & Screening. No contract carries price, rate, fee, budget or currency.
export type DiscoveryComponentStatus = 'scored'|'not_applicable'|'insufficient_sample';
export interface DiscoveryComponentDTO { weight:number; value:number|null; status:DiscoveryComponentStatus; }
export interface DiscoverySpecificationResultDTO { field:string; requirement:'required'|'optional'; status:'match'|'mismatch'|'undeclared'; }
export interface DiscoveryCandidateDTO { freelancer_user_id:string; listing_id:string; listing_slug:string; listing_title:string; role_id:FreelancerRoleId; public_handle:string; headline:string; country_code:string; city:string; availability_status:'available'|'limited'; capacity_units:number; capacity_period:'day'|'week'|'month'; sla_response_hours:number; qualification_status:'unverified'|'pending'|'verified'|'rejected'; verified_skill_count:number; score:number; components:Record<string,DiscoveryComponentDTO>; specification:DiscoverySpecificationResultDTO[]; shortlisted:boolean; }
export interface DiscoveryResultDTO { project_id:string; policy_version:number; evaluated:number; eligible:number; excluded_reasons:Record<string,number>; items:DiscoveryCandidateDTO[]; ranking_notice:string; }
export type ShortlistStatus = 'shortlisted'|'screening_invited'|'screening_responded'|'screening_declined'|'qualified'|'not_qualified'|'removed';
export interface ScreeningSummaryDTO { id:string; status:'pending'|'responded'|'declined'|'expired'|'revoked'; questions:string[]; answers:Record<string,string>; expires_at:string; responded_at:string|null; }
export interface ShortlistEntryDTO { id:string; freelancer_user_id:string; listing_id:string; role_id:FreelancerRoleId; source:'discovery'|'application'|'invitation'|'catalog'; application_id:string|null; status:ShortlistStatus; match_score:number; policy_version:number; vendor_note:string; decision_reason:string|null; public_handle:string; headline:string; country_code:string; listing_slug:string; listing_title:string; latest_screening:ScreeningSummaryDTO|null; }
export interface FreelancerScreeningInvitationDTO { id:string; project_id:string; questions:string[]; invitation_note:string; non_binding:true; disclaimer:string; answers:Record<string,string>; status:'pending'|'responded'|'declined'|'expired'|'revoked'; expires_at:string; responded_at:string|null; project_title:string; project_slug:string; vendor_name:string; }
export interface ConflictDeclarationDTO { id:string; subject_type:'organization'|'project'; relationship:'employment'|'ownership'|'family'|'prior_contribution'|'financial_interest'|'other'; description:string; status:'active'|'withdrawn'; created_at:string; withdrawn_at:string|null; vendor_name:string|null; project_title:string|null; project_slug:string|null; }
export interface RecruitmentRequestSummaryDTO { id:string; project_id:string; project_version:number; role_id:FreelancerRoleId; title:string; status:'draft'|'canceled'; created_at:string; project_title:string; candidate_count:number; }

// Phase 07/08 — Offer fee disclosure (freelancer-borne model, ADR-0003). Amounts are integer minor units; IDR minor units
// are sen and always whole rupiah. The recruiter pays the gross amount; every fee is deducted from it.
export type PaymentRegion = 'international'|'indonesia';
export type PaymentProvider = 'stripe'|'midtrans';
export type PaymentCurrency = 'USD'|'IDR';
export interface OfferFeeVersionDTO { currency:PaymentCurrency; freelancer_gross_minor:number; platform_fee_minor:number; platform_fee_payer:'freelancer'|'recruiter'; admin_fee_minor:number|null; transaction_fee_minor:number|null; processing_fee_minor:number; withholding_minor:number; recruiter_total_minor:number; freelancer_net_minor:number; }
export interface CommissionPolicyPublishRequestDTO { currency:PaymentCurrency; service_fee_bps:number; admin_fee_bps:number; admin_fee_fixed_minor:number; transaction_fee_bps:number; transaction_fee_fixed_minor:number; withholding_bps:number; description:string; }
export interface RecruitmentFundingDTO { region:PaymentRegion; provider:PaymentProvider; currency:PaymentCurrency; provider_configured:boolean; billing_profile:boolean; available_minor:number; notice:string|null; }

// Phase 08 — Regional payments (International = Stripe/USD/en, Indonesia = Midtrans/IDR/id) and the double-entry ledger.
export interface PaymentRegionDTO { region:PaymentRegion; provider:PaymentProvider; currency:PaymentCurrency; locale:'en'|'id'; min_topup_minor:number; max_topup_minor:number; provider_configured:boolean; }
export interface BillingProfileDTO { organization_id:string; region:PaymentRegion; country_code:string; created_at:string|null; provisional?:boolean; provider:PaymentProvider; currency:PaymentCurrency; provider_configured:boolean; notice:string; }
export interface RecruitmentBalanceDTO { region:PaymentRegion; currency:PaymentCurrency; available_minor:number; reserved_minor:number; committed_minor:number; refund_pending_minor:number; pending_topups_minor:number; pending_note:string; notice:string; }
export type PaymentOrderStatus = 'created'|'pending_provider'|'settled'|'failed'|'expired'|'canceled'|'partially_refunded'|'refunded';
export interface TopupCreateRequestDTO { amount_minor:number; }
export interface TopupCreateResponseDTO { id:string; status:'pending_provider'; provider:PaymentProvider; provider_order_id:string; checkout_url:string|null; notice:string; }
export interface PaymentOrderDTO { id:string; provider_order_id:string; currency:PaymentCurrency; amount_minor:number; status:PaymentOrderStatus; failure_reason:string|null; created_at:string; settled_at:string|null; }
export interface InvoiceDTO { id:string; number:string; kind:string; currency:PaymentCurrency; subtotal_minor:number; tax_minor:number; total_minor:number; lines:Array<Record<string,unknown>>; issued_at:string; payment_order_id:string|null; }
export interface RefundRequestDTO { payment_order_id:string; amount_minor:number; reason:string; }
export interface RefundDTO { id:string; payment_order_id:string; currency:PaymentCurrency; amount_minor:number; status:'requested'|'pending_provider'|'succeeded'|'failed'; reason:string; failure_reason:string|null; created_at:string; updated_at:string; }
export interface PayoutAccountDTO { id:string; region:PaymentRegion; provider:PaymentProvider; status:string; display_hint:string; created_at:string; updated_at:string; }
export interface MidtransBeneficiaryRequestDTO { account_name:string; bank_code:string; account_number:string; }
export interface PayoutEligibilityDTO { region:PaymentRegion; currency:PaymentCurrency; payable_minor:number; payout_pending_minor:number; reason:string|null; }
