'use client';

import React, { useState } from 'react';
import { CheckCircle2 } from 'lucide-react';
import { useAppState } from '@/lib/hooks/useAppState';
import { validateEnterpriseInquiry } from '@/packages/validation-schemas';
import { egvoxPublicApi } from '@/lib/egvox-api';
import { CountrySelect, DomainCategorySelect, InquirySpecificationFields, emptyInquirySpec } from '@/apps/web/shared/OnboardingFields';
import type { EnterpriseInquiryCreateRequest, EnterpriseInquirySubmissionDTO } from '@/packages/api-contracts';

export const EnterprisePartnershipView: React.FC = () => {
  const { locale } = useAppState();
  const isId = locale === 'id';
  const [companyName, setCompanyName] = useState('');
  const [website, setWebsite] = useState('');
  const [businessEmail, setBusinessEmail] = useState('');
  const [contactPerson, setContactPerson] = useState('');
  const [contactPhone, setContactPhone] = useState('');
  const [country, setCountry] = useState('');
  const [spec, setSpec] = useState(emptyInquirySpec);
  const [domainCategory, setDomainCategory] = useState('');
  const [deliveryFormat, setDeliveryFormat] = useState('MP4 + JSONL');
  const [targetDeadline, setTargetDeadline] = useState('');
  const [estimatedVolume, setEstimatedVolume] = useState('50 – 250 jam');
  const [requirementSummary, setRequirementSummary] = useState('');
  const [consentToContact, setConsentToContact] = useState(false);
  const [errors, setErrors] = useState<Record<string, string>>({});
  const [submitted, setSubmitted] = useState(false);
  const [submitting, setSubmitting] = useState(false);
  const [submitError, setSubmitError] = useState('');

  const handleSubmit = async (e: React.FormEvent<HTMLFormElement>) => {
    e.preventDefault();
    const res = validateEnterpriseInquiry(
      { companyName, businessEmail, contactPerson, contactPhone, country,
        estimatedVolume, requirementSummary, consentToContact }, locale
    );
    if (!domainCategory) res.errors.domainCategory = isId ? 'Pilih domain data.' : 'Select a data domain.';
    if (!res.valid || !domainCategory) { setErrors(res.errors); return; }
    setErrors({}); setSubmitError(''); setSubmitting(true);
    const faxNumber = String(new FormData(e.currentTarget).get('fax_number') || '');
    const payload: EnterpriseInquiryCreateRequest = {
      company_name: companyName.trim(), country: country.trim(),
      company_website: website.trim() || null, business_email: businessEmail.trim(),
      contact_person: contactPerson.trim(), contact_phone: contactPhone.trim(),
      domain_category: domainCategory, estimated_volume: estimatedVolume,
      delivery_format: deliveryFormat, target_deadline: targetDeadline.trim() || null,
      requirement_summary: requirementSummary.trim(), consent_to_contact: true, specification: spec,
      locale, source: 'enterprise_partnership', fax_number: faxNumber || undefined,
    };
    try {
      await egvoxPublicApi<EnterpriseInquirySubmissionDTO>('public/enterprise-inquiries', {
        method: 'POST', body: JSON.stringify(payload),
      });
      setSubmitted(true);
    } catch (error) {
      setSubmitError(error instanceof Error ? error.message : (isId ? 'Permintaan gagal disimpan. Coba kembali.' : 'Unable to save inquiry. Please try again.'));
    } finally { setSubmitting(false); }
  };

  return (
    <div className="mx-auto max-w-3xl px-4 py-10">
      <div className="rounded-2xl border border-[var(--egvox-border-default)] bg-[var(--egvox-bg-surface)] p-6 sm:p-8 space-y-6">
        <div>
          <span className="text-xs font-semibold text-[#FC840E]">
            {isId ? 'Operasi Terkelola Enterprise' : 'Enterprise Managed Operations'}
          </span>
          <h1 className="mt-1 text-2xl font-bold text-[var(--egvox-text-primary)]">
            {isId
              ? 'Permintaan Kemitraan Enterprise (Inquiry)'
              : 'Enterprise Partnership Request (RFP)'}
          </h1>
          <p className="mt-1.5 text-sm text-[var(--egvox-text-secondary)]">
            {isId ? (
              <>
                Ini adalah formulir permintaan kerja sama berstatus{' '}
                <strong>submitted</strong>, bukan kontrak atau pemesanan otomatis. Formulir ini hanya mencatat inquiry awal. Kontrak dan Official Project memerlukan peninjauan serta fase lanjutan.
              </>
            ) : (
              <>
                Submitting this form opens a partnership inquiry in{' '}
                <strong>submitted</strong> status — not an automated contract. This form records an initial inquiry only. Contracts and Official Projects require review and later phases.
              </>
            )}
          </p>
        </div>

        {submitted ? (
          <div className="rounded-xl border border-[#16835D]/30 bg-[#16835D]/8 p-6 space-y-3">
            <p className="flex items-center gap-2 text-base font-bold text-[#16835D]">
              <CheckCircle2 className="h-5 w-5" />
              {isId
                ? 'Permintaan Kemitraan Berhasil Dikirim'
                : 'Partnership Request Submitted'}
            </p>
            <p className="text-sm text-[var(--egvox-text-secondary)]">
              {isId
                ? 'Permintaan Anda tersimpan untuk ditinjau tim Partnership. Pengiriman formulir belum menghasilkan proposal atau kontrak otomatis.'
                : 'Your inquiry has been recorded for Partnership team review. Submission does not automatically create a proposal or contract.'}
            </p>
          </div>
        ) : (
          <>
          {submitError && <p role="alert" className="rounded-lg border border-red-300 bg-red-50 p-3 text-xs text-red-800">{submitError}</p>}
          <form onSubmit={handleSubmit} className="space-y-4">
            <div aria-hidden="true" className="absolute -left-[10000px] h-px w-px overflow-hidden"><label>Fax number<input name="fax_number" type="text" tabIndex={-1} autoComplete="off" /></label></div>
            <div className="grid gap-4 sm:grid-cols-2">
              <div>
                <label className="block text-xs font-semibold">
                  {isId ? 'Nama Perusahaan *' : 'Company Name *'}
                </label>
                <input
                  type="text"
                  value={companyName}
                  onChange={(e) => setCompanyName(e.target.value)}
                  placeholder={isId ? 'PT Contoh Teknologi' : 'Acme Robotics Inc.'}
                  className="mt-1 w-full rounded-xl border border-[var(--egvox-border-default)] bg-[var(--egvox-bg-canvas)] px-3.5 py-2.5 text-sm"
                />
                {errors.companyName && (
                  <p className="mt-1 text-xs text-[#C43D3D]">{errors.companyName}</p>
                )}
              </div>
              <div>
                <label className="block text-xs font-semibold">
                  {isId ? 'Website Perusahaan (Opsional)' : 'Company Website (Optional)'}
                </label>
                <input
                  type="text"
                  value={website}
                  onChange={(e) => setWebsite(e.target.value)}
                  placeholder="https://company.com"
                  className="mt-1 w-full rounded-xl border border-[var(--egvox-border-default)] bg-[var(--egvox-bg-canvas)] px-3.5 py-2.5 text-sm"
                />
              </div>
            </div>

            <div className="grid gap-4 sm:grid-cols-2">
              <div>
                <label className="block text-xs font-semibold">
                  {isId ? 'Email Bisnis *' : 'Business Email *'}
                </label>
                <input
                  type="email"
                  value={businessEmail}
                  onChange={(e) => setBusinessEmail(e.target.value)}
                  placeholder="data-ops@enterprise.com"
                  className="mt-1 w-full rounded-xl border border-[var(--egvox-border-default)] bg-[var(--egvox-bg-canvas)] px-3.5 py-2.5 text-sm"
                />
                {errors.businessEmail && (
                  <p className="mt-1 text-xs text-[#C43D3D]">{errors.businessEmail}</p>
                )}
              </div>
              <div>
                <CountrySelect locale={locale} label={isId ? 'Negara *' : 'Country *'} value={country} onChange={setCountry} />
                {errors.country && <p className="mt-1 text-xs text-[#C43D3D]">{errors.country}</p>}
              </div>
            </div>

            <div className="grid gap-4 sm:grid-cols-2">
              <div>
                <label className="block text-xs font-semibold">
                  {isId ? 'Kontak PIC *' : 'Contact Person *'}
                </label>
                <input
                  type="text"
                  value={contactPerson}
                  onChange={(e) => setContactPerson(e.target.value)}
                  placeholder={isId ? 'Nama & Jabatan' : 'Name & Title'}
                  className="mt-1 w-full rounded-xl border border-[var(--egvox-border-default)] bg-[var(--egvox-bg-canvas)] px-3.5 py-2.5 text-sm"
                />
                {errors.contactPerson && (
                  <p className="mt-1 text-xs text-[#C43D3D]">{errors.contactPerson}</p>
                )}
              </div>
              <div>
                <label className="block text-xs font-semibold">
                  {isId ? 'Nomor Telepon / WhatsApp PIC *' : 'PIC Phone / WhatsApp Number *'}
                </label>
                <input
                  type="tel"
                  value={contactPhone}
                  onChange={(e) => setContactPhone(e.target.value)}
                  placeholder={isId ? 'Contoh: +62 812-3456-7890' : 'e.g. +62 812-3456-7890'}
                  className="mt-1 w-full rounded-xl border border-[var(--egvox-border-default)] bg-[var(--egvox-bg-canvas)] px-3.5 py-2.5 text-sm tabular-nums"
                />
                {errors.contactPhone && (
                  <p className="mt-1 text-xs text-[#C43D3D]">{errors.contactPhone}</p>
                )}
              </div>
            </div>

            <div className="grid gap-4 sm:grid-cols-2">
              <div>
                <DomainCategorySelect locale={locale} label={isId ? 'Kategori Domain Data *' : 'Data Domain Category *'} value={domainCategory} onChange={setDomainCategory} />
                {errors.domainCategory && <p className="mt-1 text-xs text-[#C43D3D]">{errors.domainCategory}</p>}
              </div>
              <div>
                <label className="block text-xs font-semibold">
                  {isId ? 'Estimasi Volume (Jam) *' : 'Estimated Hours *'}
                </label>
                <select
                  value={estimatedVolume}
                  onChange={(e) => setEstimatedVolume(e.target.value)}
                  className="mt-1 w-full rounded-xl border border-[var(--egvox-border-default)] bg-[var(--egvox-bg-canvas)] px-3.5 py-2.5 text-sm"
                >
                  <option value="20 – 50 jam">{isId ? '20 – 50 jam' : '20 – 50 hours'}</option>
                  <option value="50 – 250 jam">{isId ? '50 – 250 jam' : '50 – 250 hours'}</option>
                  <option value="250 – 1.000 jam">{isId ? '250 – 1.000 jam' : '250 – 1,000 hours'}</option>
                  <option value="1.000+ jam">{isId ? '1.000+ jam' : '1,000+ hours'}</option>
                </select>
              </div>
            </div>

            <div className="grid gap-4 sm:grid-cols-2">
              <div>
                <label className="block text-xs font-semibold">
                  {isId ? 'Format Delivery & Anotasi *' : 'Delivery & Annotation Format *'}
                </label>
                <select
                  value={deliveryFormat}
                  onChange={(e) => setDeliveryFormat(e.target.value)}
                  className="mt-1 w-full rounded-xl border border-[var(--egvox-border-default)] bg-[var(--egvox-bg-canvas)] px-3.5 py-2.5 text-sm"
                >
                  <option value="MP4 + JSONL">MP4 + JSONL (Temporal & BBox)</option>
                  <option value="MP4 + COCO JSON">MP4 + COCO JSON</option>
                  <option value="MP4 + CSV">MP4 + CSV Manifest</option>
                  <option value="Raw MP4 + Rights Manifest">Raw MP4 + Rights Manifest Only</option>
                </select>
              </div>
              <div>
                <label className="block text-xs font-semibold">
                  {isId ? 'Target Tenggat Waktu' : 'Target Timeline / Deadline'}
                </label>
                <input
                  type="text"
                  value={targetDeadline}
                  onChange={(e) => setTargetDeadline(e.target.value)}
                  placeholder="Q2 2026 / 8 minggu"
                  className="mt-1 w-full rounded-xl border border-[var(--egvox-border-default)] bg-[var(--egvox-bg-canvas)] px-3.5 py-2.5 text-sm"
                />
              </div>
            </div>

            <div>
              <label className="block text-xs font-semibold">
                {isId ? 'Kebutuhan Data & Anotasi *' : 'Data & Annotation Requirements *'}
              </label>
              <textarea
                rows={4}
                value={requirementSummary}
                onChange={(e) => setRequirementSummary(e.target.value)}
                placeholder={
                  isId
                    ? 'Pengumpulan video aktivitas manufaktur dan quality check + format JSONL...'
                    : 'Egocentric manufacturing assembly footage + JSONL temporal annotations...'
                }
                className="mt-1 w-full rounded-xl border border-[var(--egvox-border-default)] bg-[var(--egvox-bg-canvas)] px-3.5 py-2.5 text-sm"
              />
              {errors.requirementSummary && (
                <p className="mt-1 text-xs text-[#C43D3D]">{errors.requirementSummary}</p>
              )}
            </div>

            <InquirySpecificationFields locale={locale} value={spec} onChange={setSpec} />

            <label className="flex items-start gap-2.5 text-xs text-[var(--egvox-text-secondary)]">
              <input
                type="checkbox"
                checked={consentToContact}
                onChange={(e) => setConsentToContact(e.target.checked)}
                className="mt-0.5 h-4 w-4 rounded text-[#027F86]"
              />
              <span>
                {isId
                  ? 'Saya menyetujui tim EgvoX menghubungi organisasi saya untuk proses kualifikasi.'
                  : 'I consent to EgvoX contacting my organization to qualify this partnership request.'}
              </span>
            </label>
            {errors.consentToContact && (
              <p className="text-xs text-[#C43D3D]">{errors.consentToContact}</p>
            )}

            <button
              type="submit"
              disabled={submitting}
              className="h-11 rounded-xl bg-[#027F86] px-6 text-sm font-semibold text-white hover:bg-[#039998] disabled:opacity-50"
            >
              {submitting ? '...' : isId ? 'Kirim Permintaan' : 'Submit Request'}
            </button>
          </form>
          </>
        )}
      </div>
    </div>
  );
};

