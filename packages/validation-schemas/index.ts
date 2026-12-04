import { Locale } from '@/packages/shared-types';

export interface ValidationResult {
  valid: boolean;
  errors: Record<string, string>;
}

export function validateEmail(email: string): boolean {
  return /^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email.trim());
}


export function validateEnterpriseInquiry(
  data: {
    companyName: string;
    businessEmail: string;
    contactPerson: string;
    contactPhone?: string;
    country: string;
    estimatedVolume: string;
    requirementSummary: string;
    consentToContact: boolean;
  },
  locale: Locale = 'id'
): ValidationResult {
  const errors: Record<string, string> = {};
  if (!data.companyName.trim()) {
    errors.companyName =
      locale === 'id'
        ? 'Nama perusahaan wajib diisi.'
        : 'Company name is required.';
  }
  if (!validateEmail(data.businessEmail)) {
    errors.businessEmail =
      locale === 'id'
        ? 'Masukkan email bisnis yang valid.'
        : 'Please enter a valid business email.';
  }
  if (!data.contactPerson.trim()) {
    errors.contactPerson =
      locale === 'id'
        ? 'Nama penanggung jawab wajib diisi.'
        : 'Contact person name & role is required.';
  }
  const cleanPhone = (data.contactPhone || '').replace(/[^0-9+]/g, '');
  if (cleanPhone.length < 8) {
    errors.contactPhone =
      locale === 'id'
        ? 'Nomor telepon / WhatsApp PIC wajib diisi (min. 8 digit).'
        : 'PIC phone / WhatsApp number is required (min. 8 digits).';
  }
  if (!data.country.trim()) {
    errors.country =
      locale === 'id' ? 'Negara wajib dipilih.' : 'Country is required.';
  }
  if (!data.estimatedVolume.trim()) {
    errors.estimatedVolume =
      locale === 'id'
        ? 'Estimasi volume jam video wajib diisi.'
        : 'Estimated video hours volume is required.';
  }
  if (data.requirementSummary.trim().length < 15) {
    errors.requirementSummary =
      locale === 'id'
        ? 'Jelaskan kebutuhan data minimal 15 karakter.'
        : 'Please describe your data requirements (at least 15 characters).';
  }
  if (!data.consentToContact) {
    errors.consentToContact =
      locale === 'id'
        ? 'Persetujuan kontak diperlukan untuk menindaklanjuti permintaan.'
        : 'Consent to contact is required to process this partnership request.';
  }
  return { valid: Object.keys(errors).length === 0, errors };
}
