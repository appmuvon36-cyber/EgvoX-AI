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
