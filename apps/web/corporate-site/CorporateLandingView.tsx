'use client';

import React, { useEffect, useState } from 'react';
import Link from 'next/link';
import {
  ArrowRight,
  Building2,
  Camera,
  Car,
  CheckCircle2,
  ChevronDown,
  ChevronRight,
  Clock,
  Database,
  EyeOff,
  Factory,
  FileCheck2,
  FileUp,
  FolderKanban,
  GraduationCap,
  Heart,
  HeartPulse,
  Image as ImageIcon,
  Layers,
  Lock,
  Mic,
  Scan,
  Scissors,
  ShieldCheck,
  Sparkles,
  Star,
  Store,
  Tag,
  Truck,
  UserCheck,
  Users,
  Video,
} from 'lucide-react';
import { egvoxPublicApi } from '@/lib/egvox-api';
import type { PublicContentDTO, PublicContentListDTO, EnterpriseInquiryCreateRequest, EnterpriseInquirySubmissionDTO } from '@/packages/api-contracts';
import { dictionaries } from '@/packages/localization/dictionaries';
import { validateEnterpriseInquiry } from '@/packages/validation-schemas';
import { ACTIVITY_CATEGORIES } from '@/lib/catalog-data';
import { useAppState } from '@/lib/hooks/useAppState';

const ANNOTATION_EXAMPLES = [
  {
    id: 'cooking',
    labelId: 'Cooking',
    labelEn: 'Cooking',
    shortCaptionId: 'Hand & Utensil',
    shortCaptionEn: 'Hand & Utensil',
    titleId: 'Cooking · Hand & Utensil Detection',
    titleEn: 'Cooking · Hand & Utensil Detection',
    descId:
      'Deteksi objek tangan kiri/kanan, pisau dapur, talenan, dan bahan makanan dengan segmentasi aksi temporal.',
    descEn:
      'Detection of left/right hands, kitchen knives, cutting boards, and ingredients paired with temporal action segmentation.',
    image: '/images/capture_cooking_pov_1795676769816.jpg',
    duration: '0:15',
    annotationTagId: 'Bounding Box & Temporal Action',
    annotationTagEn: 'Bounding Box & Temporal Action',
    boxes: [
      { label: 'hand', color: '#16835D', top: '26%', left: '19%', width: '32%', height: '30%' },
      { label: 'knife', color: '#7C3AED', top: '42%', left: '46%', width: '31%', height: '16%' },
      { label: 'tomato', color: '#FC840E', top: '53%', left: '30%', width: '22%', height: '24%' },
    ],
  },
  {
    id: 'manufacture',
    labelId: 'Manufacture',
    labelEn: 'Manufacturing',
    shortCaptionId: 'Worker & Tools',
    shortCaptionEn: 'Worker & Tools',
    titleId: 'Manufacture · Worker, Tools & Assembly',
    titleEn: 'Manufacturing · Worker, Tools & Assembly',
    descId:
      'Pelacakan gerakan perakitan komponen mekanik, sarung tangan keselamatan, dan perkakas presisi di meja kerja.',
    descEn:
      'Tracking mechanical component assembly sequences, safety gloves, and precision tools at industrial workbenches.',
    image: '/images/capture_manufacturing_pov_1795676770652.jpg',
    duration: '0:18',
    annotationTagId: 'Keypoint & Tool Tracking',
    annotationTagEn: 'Keypoint & Tool Tracking',
    boxes: [
      { label: 'gloved_hand', color: '#027F86', top: '16%', left: '50%', width: '25%', height: '26%' },
      { label: 'screwdriver', color: '#FC840E', top: '22%', left: '54%', width: '10%', height: '30%' },
      { label: 'motor_unit', color: '#2563A6', top: '42%', left: '42%', width: '25%', height: '30%' },
    ],
  },
  {
    id: 'automotive',
    labelId: 'Otomotif',
    labelEn: 'Automotive',
    shortCaptionId: 'Vehicle & Lane',
    shortCaptionEn: 'Vehicle & Lane',
    titleId: 'Otomotif · Steering, Vehicle & Lane',
    titleEn: 'Automotive · Steering, Vehicle & Lane',
    descId:
      'Deteksi posisi tangan pada kemudi, marka jalur lalu lintas, dan kendaraan di sekitar dari kokpit pengemudi.',
    descEn:
      'Detection of driver steering grip, lane markings, and surrounding vehicles from first-person cockpit perspective.',
    image: '/images/capture_automotive_pov_1795676770764.jpg',
    duration: '0:16',
    annotationTagId: 'Object Tracking & Lane Mask',
    annotationTagEn: 'Object Tracking & Lane Mask',
    boxes: [
      { label: 'steering_hand', color: '#027F86', top: '65%', left: '19%', width: '16%', height: '22%' },
      { label: 'vehicle', color: '#16835D', top: '43%', left: '57%', width: '14%', height: '16%' },
      { label: 'lane_center', color: '#FC840E', top: '54%', left: '42%', width: '28%', height: '12%' },
    ],
  },
  {
    id: 'warehouse',
    labelId: 'Warehouse',
    labelEn: 'Warehouse',
    shortCaptionId: 'Barcode & Picking',
    shortCaptionEn: 'Barcode & Picking',
    titleId: 'Warehouse · Barcode Scan & Shelf Picking',
    titleEn: 'Warehouse · Barcode Scan & Shelf Picking',
    descId:
      'Segmentasi urutan pengambilan paket dari rak, pemindaian barcode, dan penempatan kotak ekspedisi.',
    descEn:
      'Segmentation of shelf picking steps, handheld barcode scanning, and parcel placement operations.',
    image: '/images/capture_warehouse_pov_1795676771521.jpg',
    duration: '0:14',
    annotationTagId: 'Segmentation & Box Track',
    annotationTagEn: 'Segmentation & Box Track',
    boxes: [
      { label: 'parcel_box', color: '#FC840E', top: '38%', left: '42%', width: '20%', height: '24%' },
      { label: 'scanner', color: '#027F86', top: '45%', left: '58%', width: '14%', height: '24%' },
    ],
  },
];

const ANNOTATION_TYPES = [
  {
    id: 'bbox',
    icon: Scan,
    name: 'Bounding Box',
    descId: 'Deteksi & klasifikasi posisi objek di tiap frame',
    descEn: 'Object detection & class localization per frame',
    image: '/images/capture_cooking_pov_1795676769816.jpg',
  },
  {
    id: 'pose',
    icon: UserCheck,
    name: 'Keypoint / Pose',
    descId: 'Titik sendi tangan, jari, dan postur kerja',
    descEn: 'Hand joints, finger keypoints & worker posture',
    image: '/images/capture_manufacturing_pov_1795676770652.jpg',
  },
  {
    id: 'seg',
    icon: Layers,
    name: 'Segmentation',
    descId: 'Masking piksel objek & segmentasi aksi temporal',
    descEn: 'Pixel-level masks & temporal action segments',
    image: '/images/capture_warehouse_pov_1795676771521.jpg',
  },
  {
    id: 'track',
    icon: Sparkles,
    name: 'Object Tracking',
    descId: 'Pelacakan ID konsisten kendaraan & objek antar frame',
    descEn: 'Consistent multi-frame vehicle & object ID tracking',
    image: '/images/capture_automotive_pov_1795676770764.jpg',
  },
] as const;

const CAPTURE_STANDARDS_RULES = [
  {
    num: '01',
    titleId: 'Pemasangan Kamera & Sudut Pandang (POV)',
    titleEn: 'First-Person Rigging & Framing',
    descId:
      'Gunakan head-mount atau chest-mount stabil dengan orientasi sesuai brief (16:9 / 9:16). Pastikan kedua tangan dan objek kerja selalu berada di tengah frame.',
    descEn:
      'Use a stable head-mount or chest-mount matching brief orientation (16:9 / 9:16). Keep both hands and active task objects centered in frame.',
  },
  {
    num: '02',
    titleId: 'Dilarang Merekam Wajah & Identitas Orang Lain',
    titleEn: 'Zero Bystander Face & Identity Capture',
    descId:
      'Sesuai kebijakan kepatuhan industri AI global, dilarang mengarahkan kamera ke wajah pihak ketiga, anak di bawah umur, cermin, atau rekan kerja tanpa consent tertulis.',
    descEn:
      'Following global AI compliance policies, never point the camera toward bystander faces, minors, mirrors, or unconsented third parties.',
  },
  {
    num: '03',
    titleId: 'Bersihkan Area dari Informasi Sensitif (PII)',
    titleEn: 'Clear Workspace of Sensitive PII',
    descId:
      'Singkirkan kartu identitas, layar ponsel/monitor dengan data pribadi, dokumen rahasia, pelat nomor kendaraan, maupun label alamat sebelum mulai merekam.',
    descEn:
      'Remove ID cards, unlocked screens showing personal data, confidential paperwork, vehicle plates, and address labels before recording.',
  },
  {
    num: '04',
    titleId: 'Pencahayaan, Audio & Konsistensi FPS',
    titleEn: 'Lighting, Audio & Frame-Rate Stability',
    descId:
      'Rekam pada resolusi minimum 1080p60 dengan pencahayaan merata tanpa motion blur berlebih, dan patuhi kebijakan audio (bisu atau suara natural lingkungan) di Work Order.',
    descEn:
      'Capture at minimum 1080p60 under even lighting without severe motion blur, and follow the Work Order audio policy (muted or ambient only).',
  },
];

const RAW_PIPELINE_STAGES = [
  {
    id: 'quarantine',
    step: '01',
    titleId: 'Model Target: Upload Privat ke Karantina',
    titleEn: 'Target Model: Private Upload to Quarantine',
    shortId: 'Signed Session',
    shortEn: 'Signed Session',
    descId:
      'Dalam model target, video mentah akan masuk melalui jalur privat terenkripsi ke ruang karantina terisolasi dan tidak ditampilkan di katalog publik.',
    descEn:
      'In the target model, raw footage will enter isolated quarantine through private encrypted sessions and will not appear in public catalogs.',
    outcomeId:
      'Target kontrol Tahap 01: berkas raw dikunci di karantina dengan checksum SHA-256 dan sanitasi metadata GPS/EXIF.',
    outcomeEn:
      'Target Stage 01 control: raw files are locked in quarantine with SHA-256 verification and initial GPS/EXIF metadata sanitization.',
  },
  {
    id: 'trim',
    step: '02',
    titleId: 'Pemotongan & Penghapusan Frame Wajah / PII',
    titleEn: 'Hard-Cut & Removal of Face / PII Frames',
    shortId: 'Sanitasi & Cut',
    shortEn: 'Sanitize & Cut',
    descId:
      'Model target menempatkan inspeksi operator dan pemotongan segmen sensitif sebelum media diproses lebih lanjut.',
    descEn:
      'The target workflow includes operator review and removal of sensitive segments before media proceeds to production.',
    outcomeId:
      'Target kontrol Tahap 02: segmen sensitif akan ditinjau dan dihapus sesuai kebijakan hak data sebelum pemrosesan.',
    outcomeEn:
      'Target Stage 02 control: sensitive segments will be reviewed and removed under the data-rights policy before processing.',
  },
  {
    id: 'meter',
    step: '03',
    titleId: 'Seleksi Segmen Aksi & Kalkulasi Jam Valid',
    titleEn: 'Target Activity Curation & Duration Validation',
    shortId: 'Kalkulasi / Jam',
    shortEn: 'Hourly Metering',
    descId:
      'Model target akan menyeleksi rentang aktivitas sesuai brief dan mencatat durasi yang tervalidasi secara transparan.',
    descEn:
      'The target model will curate activity segments matching the brief and record validated duration transparently.',
    outcomeId:
      'Target kontrol Tahap 03: aktivitas yang sesuai brief akan dicatat dan durasinya divalidasi sebelum dapat digunakan sebagai dasar penerimaan.',
    outcomeEn:
      'Target Stage 03 control: activity matching the brief will be recorded and its duration validated before acceptance.',
  },
];

const INDUSTRY_SECURITY_CONTROLS = [
  {
    titleId: 'Pembersihan Metadata & Geotag GPS',
    titleEn: 'EXIF & GPS Geotag Stripping',
    descId:
      'Rancangan kontrol mencakup pembersihan koordinat GPS, serial perangkat pribadi, dan metadata sensitif sebelum media dapat diteruskan.',
    descEn:
      'The control design includes removing precise GPS coordinates, personal device serials and sensitive EXIF attributes before media can proceed.',
  },
  {
    titleId: 'Isolasi Full Raw vs Pratinjau Berizin',
    titleEn: 'Raw Isolation vs Consented Previews',
    descId:
      'Model target membatasi profil talenta pada klip pratinjau ber-watermark dengan izin eksplisit; berkas produksi penuh tetap privat.',
    descEn:
      'The target model limits talent profiles to consented watermarked previews while full production assets remain private.',
  },
  {
    titleId: 'Manifest Hak Data & Batas Retensi',
    titleEn: 'Rights Manifest & Retention Bounds',
    descId:
      'Rancangan delivery akan menyertakan catatan persetujuan kontributor/lokasi, ruang lingkup lisensi, dan retensi sesuai kontrak.',
    descEn:
      'The delivery design will include contributor/site consent records, license scope and contract-bound retention schedules.',
  },
  {
    titleId: 'Kontrol Akses RBAC & Audit Log Menyeluruh',
    titleEn: 'Zero-Trust RBAC & Immutable Audit Trail',
    descId:
      'Kontrol target membatasi akses karantina kepada QA dan operator berwenang serta mencatat setiap tinjauan dan pengunduhan.',
    descEn:
      'Target controls restrict quarantine access to authorized QA reviewers and operators and record each inspection and export event.',
  },
];

export const CorporateLandingView: React.FC = () => {
  const {
    locale,
  } = useAppState();
  const t = dictionaries[locale];

  const [benefitPersona, setBenefitPersona] = useState<'contributor' | 'vendor' | 'enterprise'>('contributor');
  const [catalogTab, setCatalogTab] = useState<'projects' | 'freelancers'>('projects');
  const [activeAnnotationId, setActiveAnnotationId] = useState<string>('cooking');
  const [showOverlayBoxes, setShowOverlayBoxes] = useState<boolean>(true);
  const [activePipelineStageId, setActivePipelineStageId] = useState<string>('trim');
  const [openFaqIdx, setOpenFaqIdx] = useState<number | null>(0);

  // Enterprise inquiry quick form state
  const [companyName, setCompanyName] = useState('');
  const [country, setCountry] = useState('Indonesia');
  const [website, setWebsite] = useState('');
  const [businessEmail, setBusinessEmail] = useState('');
  const [contactPerson, setContactPerson] = useState('');
  const [contactPhone, setContactPhone] = useState('');
  const [domainCategory, setDomainCategory] = useState<string>(ACTIVITY_CATEGORIES[0].nameEn);
  const [deliveryFormat, setDeliveryFormat] = useState('MP4 + JSONL');
  const [targetDeadline, setTargetDeadline] = useState('');
  const [estimatedVolume, setEstimatedVolume] = useState('50 – 250 jam');
  const [requirementSummary, setRequirementSummary] = useState('');
  const [consentToContact, setConsentToContact] = useState(false);
  const [inquiryErrors, setInquiryErrors] = useState<Record<string, string>>({});
  const [inquirySubmitted, setInquirySubmitted] = useState(false);
  const [inquirySubmitting, setInquirySubmitting] = useState(false);
  const [inquirySubmitError, setInquirySubmitError] = useState('');
  const [cmsFaq, setCmsFaq] = useState<PublicContentDTO[]>([]);
  const [cmsLanding, setCmsLanding] = useState<PublicContentDTO[]>([]);

  const landingIntro = cmsLanding.find((item) => item.slug === 'public-introduction');

  useEffect(() => {
    let active = true;
    Promise.all([
      egvoxPublicApi<PublicContentListDTO>(`content?content_type=faq&locale=${locale}`),
      egvoxPublicApi<PublicContentListDTO>(`content?content_type=landing_section&locale=${locale}`),
    ]).then(([faq, landing]) => {
      if (active) { setCmsFaq(faq.items); setCmsLanding(landing.items); }
    }).catch(() => { if (active) { setCmsFaq([]); setCmsLanding([]); } });
    return () => { active = false; };
  }, [locale]);


  const activeAnnotation =
    ANNOTATION_EXAMPLES.find((a) => a.id === activeAnnotationId) ||
    ANNOTATION_EXAMPLES[0];

  const handleInquirySubmit = async (e: React.FormEvent<HTMLFormElement>) => {
    e.preventDefault();
    const res = validateEnterpriseInquiry(
      { companyName, businessEmail, contactPerson, contactPhone, country,
        estimatedVolume, requirementSummary, consentToContact }, locale
    );
    if (!res.valid) { setInquiryErrors(res.errors); return; }
    setInquiryErrors({});
    setInquirySubmitError('');
    setInquirySubmitting(true);
    const faxNumber = String(new FormData(e.currentTarget).get('fax_number') || '');
    const payload: EnterpriseInquiryCreateRequest = {
      company_name: companyName.trim(), country: country.trim(),
      company_website: website.trim() || null, business_email: businessEmail.trim(),
      contact_person: contactPerson.trim(), contact_phone: contactPhone.trim(),
      domain_category: domainCategory, estimated_volume: estimatedVolume,
      delivery_format: deliveryFormat, target_deadline: targetDeadline.trim() || null,
      requirement_summary: requirementSummary.trim(), consent_to_contact: true,
      locale, source: 'corporate_website', fax_number: faxNumber || undefined,
    };
    try {
      await egvoxPublicApi<EnterpriseInquirySubmissionDTO>('public/enterprise-inquiries', {
        method: 'POST', body: JSON.stringify(payload),
      });
      setInquirySubmitted(true);
      setCompanyName(''); setWebsite(''); setBusinessEmail(''); setContactPerson('');
      setContactPhone(''); setTargetDeadline(''); setRequirementSummary('');
      setConsentToContact(false);
    } catch (error) {
      setInquirySubmitError(error instanceof Error ? error.message : (locale === 'id' ? 'Permintaan gagal disimpan. Coba kembali.' : 'Unable to save your request. Please try again.'));
    } finally { setInquirySubmitting(false); }
  };

  return (
    <div className="bg-[var(--egvox-bg-canvas)]">
      {/* 1. HERO SECTION */}
      <section className="relative overflow-hidden border-b border-[var(--egvox-border-default)] bg-[var(--egvox-bg-surface)]">
        <div className="mx-auto max-w-7xl px-4 py-12 sm:px-6 sm:py-16 lg:px-8 lg:py-20">
          <div className="grid items-stretch gap-8 lg:grid-cols-12 lg:gap-12">
            <div className="flex flex-col justify-center lg:col-span-6 min-w-0">
              <p className="text-sm font-semibold text-[#027F86] dark:text-[#04B8B4]">
                {t.landing.kicker}
              </p>
              <h1 className="mt-3 text-balance text-3xl font-bold tracking-tight text-[var(--egvox-text-primary)] sm:text-4xl lg:text-[2.85rem] lg:leading-[1.15]">
                {landingIntro ? landingIntro.title : <>{t.landing.heroTitle}{' '}
                  <span className="text-[#027F86] dark:text-[#04B8B4]">{t.landing.heroHighlight}</span>
                </>}
              </h1>
              <p className="mt-5 max-w-xl text-base leading-relaxed text-[var(--egvox-text-secondary)]">
                {landingIntro?.summary || t.landing.heroSubtitle}
              </p>

              <div className="mt-7 flex flex-wrap items-center gap-3">
                <Link
                  href="/marketplace"
                  className="inline-flex h-12 items-center gap-2 rounded-xl bg-[#027F86] px-6 text-sm font-semibold text-white hover:bg-[#039998] transition-colors"
                >
                  <span>{t.landing.ctaExploreMarketplace}</span>
                  <ArrowRight className="h-4 w-4" />
                </Link>
                <Link
                  href="/register"
                  className="inline-flex h-12 items-center rounded-xl border border-[var(--egvox-border-default)] bg-[var(--egvox-bg-surface)] px-6 text-sm font-semibold text-[var(--egvox-text-primary)] hover:bg-[var(--egvox-bg-subtle)] transition-colors"
                >
                  {t.landing.ctaStartNow}
                </Link>
              </div>

              <div className="mt-6 flex flex-wrap items-center gap-x-5 gap-y-2 text-xs font-medium text-[var(--egvox-text-muted)]">
                <Link
                  href="/register?type=freelancer"
                  className="hover:text-[#027F86] dark:hover:text-[#04B8B4] underline-offset-4 hover:underline"
                >
                  {t.landing.ctaBecomeContributor}
                </Link>
                <span aria-hidden="true">·</span>
                <Link
                  href="/register?type=vendor"
                  className="hover:text-[#027F86] dark:hover:text-[#04B8B4] underline-offset-4 hover:underline"
                >
                  {t.landing.ctaBecomeVendor}
                </Link>
                <span aria-hidden="true">·</span>
                <Link
                  href="/enterprise/partnership"
                  className="hover:text-[#FC840E] underline-offset-4 hover:underline"
                >
                  {t.landing.ctaEnterpriseQuote}
                </Link>
              </div>
            </div>

            {/* Right Visual Anchor */}
            <div className="lg:col-span-6 min-w-0 flex flex-col justify-between gap-4">
              <div className="relative overflow-hidden rounded-2xl border border-[var(--egvox-border-default)] bg-[#102326] aspect-[16/10]">
                <span className="absolute left-3 top-3 z-20 rounded-md bg-black/65 px-2 py-1 text-[10px] font-semibold text-white">
                  {locale === 'id' ? 'Ilustrasi visual · bukan data produksi' : 'Illustrative visual · not production data'}
                </span>
                <img
                  src="/images/capture_cooking_pov_1795676769816.jpg"
                  alt="Egocentric cooking video capture sample with data annotation overlay"
                  referrerPolicy="no-referrer"
                  className="h-full w-full object-cover"
                />
                {showOverlayBoxes && (
                  <div className="pointer-events-none absolute inset-0">
                    <div
                      className="absolute border-2 border-[#16835D] rounded-sm"
                      style={{ top: '26%', left: '19%', width: '32%', height: '30%' }}
                    >
                      <span className="inline-block bg-[#16835D] px-1.5 py-0.5 text-[10px] font-mono font-semibold text-white">
                        hand
                      </span>
                    </div>
                    <div
                      className="absolute border-2 border-[#7C3AED] rounded-sm"
                      style={{ top: '42%', left: '46%', width: '31%', height: '16%' }}
                    >
                      <span className="inline-block bg-[#7C3AED] px-1.5 py-0.5 text-[10px] font-mono font-semibold text-white">
                        knife
                      </span>
                    </div>
                    <div
                      className="absolute border-2 border-[#FC840E] rounded-sm"
                      style={{ top: '53%', left: '30%', width: '22%', height: '24%' }}
                    >
                      <span className="inline-block bg-[#FC840E] px-1.5 py-0.5 text-[10px] font-mono font-semibold text-white">
                        tomato
                      </span>
                    </div>
                  </div>
                )}

                <div className="absolute inset-x-0 bottom-0 flex flex-wrap items-center justify-between gap-2 bg-gradient-to-t from-black/80 via-black/45 to-transparent px-3 sm:px-4 py-2.5 sm:py-3 text-[11px] sm:text-xs text-white">
                  <div className="flex items-center gap-2">
                    <Video className="h-4 w-4 shrink-0 text-[#04B8B4]" />
                    <span className="font-mono tabular-nums">
                      0:15 · Egocentric 1080p60 · SPEC-COOK-v2.1
                    </span>
                  </div>
                  <button
                    type="button"
                    onClick={() => setShowOverlayBoxes((v) => !v)}
                    className="rounded-md bg-white/15 px-2.5 py-1 text-[11px] font-medium hover:bg-white/25 transition-colors"
                  >
                    {showOverlayBoxes
                      ? locale === 'id'
                        ? 'Sembunyikan Box'
                        : 'Hide Boxes'
                      : locale === 'id'
                      ? 'Tampilkan Box'
                      : 'Show Boxes'}
                  </button>
                </div>
              </div>

              <div className="grid grid-cols-2 sm:grid-cols-4 gap-2.5">
                {[
                  { icon: Camera, title: locale === 'id' ? 'Perekaman' : 'Capture', sub: locale === 'id' ? 'Sudut Pandang POV' : 'Egocentric POV' },
                  { icon: Tag, title: 'Data Annotation', sub: locale === 'id' ? 'Data Annotator Freelance' : 'Freelance Data Annotators' },
                  { icon: ShieldCheck, title: locale === 'id' ? 'Uji Kualitas' : 'Quality Check', sub: locale === 'id' ? 'QA & Hak Data' : 'QA & Rights Gate' },
                  { icon: Database, title: locale === 'id' ? 'Pengiriman Dataset' : 'Dataset Delivery', sub: locale === 'id' ? 'Paket Terstruktur' : 'Structured Package' },
                ].map((step) => {
                  const Icon = step.icon;
                  return (
                    <div
                      key={step.title}
                      className="flex items-center gap-2.5 rounded-xl border border-[var(--egvox-border-default)] bg-[var(--egvox-bg-canvas)] px-3 py-2.5"
                    >
                      <span className="flex h-8 w-8 shrink-0 items-center justify-center rounded-lg bg-[#027F86]/10 text-[#027F86] dark:text-[#04B8B4]">
                        <Icon className="h-4 w-4" />
                      </span>
                      <div className="min-w-0">
                        <p className="text-xs font-semibold text-[var(--egvox-text-primary)] truncate">
                          {step.title}
                        </p>
                        <p className="text-[11px] text-[var(--egvox-text-muted)] truncate">
                          {step.sub}
                        </p>
                      </div>
                    </div>
                  );
                })}
              </div>
            </div>
          </div>


        </div>
      </section>

      {/* 2. APA ITU EGVOX & MANFAAT KEUNGGULAN */}
      <section id="apa-itu-egvox" className="mx-auto max-w-7xl px-4 py-14 sm:px-6 lg:px-8">
        <div className="grid gap-8 lg:gap-10 lg:grid-cols-12">
          <div className="lg:col-span-5 min-w-0 space-y-5">
            <h2 className="text-2xl sm:text-3xl font-bold tracking-tight text-[var(--egvox-text-primary)]">
              {t.landing.whatIsTitle}
            </h2>
            <p className="text-sm sm:text-base leading-relaxed text-[var(--egvox-text-secondary)]">
              {t.landing.whatIsSubtitle}
            </p>
            <div className="space-y-3 pt-2">
              {(locale === 'id'
                ? [
                    'Model perekaman video egocentric terstruktur dengan Capture Specification berversi sedang dirancang.',
                    'Data Annotation oleh Data Annotator freelance tersedia sebagai opsi melalui Freelancer Service Catalog.',
                    'Private raw video submission dan Data Rights Manifest merupakan kontrol target untuk fase produksi berikutnya.',
                  ]
                : [
                    'Structured first-person egocentric capture under versioned Capture Specifications is part of the planned operating model.',
                    'Optional data annotation by freelance Data Annotators is available through the Freelancer Service Catalog.',
                    'Private raw media submission and Data Rights Manifest are target controls for later production phases.',
                  ]
              ).map((point) => (
                <div key={point} className="flex items-start gap-2.5 text-sm text-[var(--egvox-text-primary)]">
                  <CheckCircle2 className="mt-0.5 h-4 w-4 shrink-0 text-[#16835D]" />
                  <span>{point}</span>
                </div>
              ))}
            </div>
          </div>

          <div className="lg:col-span-7 min-w-0">
            <div className="rounded-2xl border border-[var(--egvox-border-default)] bg-[var(--egvox-bg-surface)] p-4 sm:p-6">
              <div className="flex flex-wrap items-center justify-between gap-3 border-b border-[var(--egvox-border-default)] pb-4">
                <h3 className="text-lg font-bold text-[var(--egvox-text-primary)]">
                  {t.landing.benefitsTitle}
                </h3>
                <div className="inline-flex max-w-full overflow-x-auto rounded-lg bg-[var(--egvox-bg-subtle)] p-1">
                  {(
                    [
                      { id: 'contributor', label: locale === 'id' ? 'Kontributor' : 'Contributors' },
                      { id: 'vendor', label: 'Vendor' },
                      { id: 'enterprise', label: 'Enterprise' },
                    ] as const
                  ).map((tab) => (
                    <button
                      key={tab.id}
                      type="button"
                      onClick={() => setBenefitPersona(tab.id)}
                      className={`rounded-md px-3 py-1.5 text-xs font-semibold transition-colors whitespace-nowrap shrink-0 ${
                        benefitPersona === tab.id
                          ? 'bg-[var(--egvox-bg-surface)] text-[#027F86] dark:text-[#04B8B4] shadow-xs'
                          : 'text-[var(--egvox-text-secondary)] hover:text-[var(--egvox-text-primary)]'
                      }`}
                    >
                      {tab.label}
                    </button>
                  ))}
                </div>
              </div>

              <div className="mt-5 grid gap-4 sm:grid-cols-2">
                {benefitPersona === 'contributor' &&
                  (locale === 'id'
                    ? [
                        { title: 'Rencana Akses Project & Listing Jasa', desc: 'Freelancer Service Catalog dirancang untuk menampilkan layanan perekaman dan anotasi setelah fase katalog tersedia.' },
                        { title: 'Rencana Work Order & Milestone', desc: 'Workflow Work Order nantinya akan mengikat acceptance criteria, versi spesifikasi, dan proses negosiasi.' },
                        { title: 'Upload Video Mentah Privat', desc: 'Kontributor mengunggah video mentah hanya untuk Work Order yang berwenang melalui upload privat yang dapat dilanjutkan dan karantina.' },
                        { title: 'Rencana Pelacakan QA & Reputasi', desc: 'Pelacakan QA dan histori performa akan tersedia setelah workflow QA diluncurkan.' },
                      ]
                    : [
                        { title: 'Planned Project Access & Service Listings', desc: 'The Freelancer Catalog is planned to list capture and annotation capabilities after its catalog phase is delivered.' },
                        { title: 'Planned Work Orders & Milestones', desc: 'The planned Work Order workflow will lock acceptance criteria, specification versions and negotiation records.' },
                        { title: 'Private Raw Video Uploads', desc: 'Contributors upload raw video only for an authorized Work Order through resumable private upload and quarantine.' },
                        { title: 'Planned QA Tracking & Reputation', desc: 'QA tracking and performance history will be available after the QA workflow is delivered.' },
                      ]
                  ).map((item) => (
                    <div key={item.title} className="rounded-xl border border-[var(--egvox-border-default)] bg-[var(--egvox-bg-canvas)] p-4">
                      <h4 className="text-sm font-semibold text-[var(--egvox-text-primary)]">{item.title}</h4>
                      <p className="mt-1 text-xs leading-relaxed text-[var(--egvox-text-secondary)]">{item.desc}</p>
                    </div>
                  ))}

                {benefitPersona === 'vendor' &&
                  (locale === 'id'
                    ? [
                        { title: 'Rencana Publikasi Project Catalog', desc: 'Project Catalog dirancang untuk memuat spesifikasi project setelah domain Vendor tersedia.' },
                        { title: 'Rencana Rekrutmen Talenta', desc: 'Discovery talenta akan tersedia setelah profil dan katalog Freelancer diluncurkan.' },
                        { title: 'Rencana Anotasi Fleksibel', desc: 'Opsi collection-only dan anotasi freelance direncanakan setelah service catalog tersedia.' },
                        { title: 'Rencana QA Gate & Delivery', desc: 'Model delivery dirancang mencakup checksum, rights manifest, dan audit trail setelah workflow produksi tersedia.' },
                      ]
                    : [
                        { title: 'Planned Project Catalog Publication', desc: 'Vendor project listings are planned after the catalog domain and moderation workflow are delivered.' },
                        { title: 'Planned Specialist Recruitment', desc: 'Talent discovery is planned after Freelancer profiles and catalogs are delivered.' },
                        { title: 'Planned Flexible Annotation', desc: 'Collection-only and optional freelance annotation choices are planned after the service catalog is delivered.' },
                        { title: 'QA Gate & Structured Delivery', desc: 'The target delivery model includes checksum-verified assets, rights manifests and auditable financial records after the related phases are delivered.' },
                      ]
                  ).map((item) => (
                    <div key={item.title} className="rounded-xl border border-[var(--egvox-border-default)] bg-[var(--egvox-bg-canvas)] p-4">
                      <h4 className="text-sm font-semibold text-[var(--egvox-text-primary)]">{item.title}</h4>
                      <p className="mt-1 text-xs leading-relaxed text-[var(--egvox-text-secondary)]">{item.desc}</p>
                    </div>
                  ))}

                {benefitPersona === 'enterprise' &&
                  (locale === 'id'
                    ? [
                        { title: 'Rencana Kontrak Resmi Platform', desc: 'Enterprise dapat mengirim inquiry awal; kontrak dan Official Project memerlukan fase lanjutan.' },
                        { title: 'Managed Official Project · Planned', desc: 'Model Enterprise akan mengalokasikan workforce setelah kontrak dan Official Project workflow tersedia.' },
                        { title: 'Rencana SLA & Pelaporan', desc: 'Pelaporan SLA dan progres akan tersedia setelah workflow project terkelola diluncurkan.' },
                        { title: 'Rencana Kontrol Rights & Privasi', desc: 'Data Rights Manifest dirancang untuk mencatat kepemilikan, consent peserta, lokasi, retensi, dan izin komersial.' },
                      ]
                    : [
                        { title: 'Planned Official Platform Contract', desc: 'Enterprise can submit an initial inquiry; contracts and Official Projects require later phases.' },
                        { title: 'Managed Official Projects · Planned', desc: 'The Enterprise model plans workforce allocation after contract and Official Project workflows are delivered.' },
                        { title: 'Planned SLA & Reporting', desc: 'SLA and progress reporting are planned after managed project workflows are delivered.' },
                        { title: 'Planned Rights & Privacy Controls', desc: 'The Data Rights Manifest is designed to record ownership, participant consent, venue clearance and license bounds.' },
                      ]
                  ).map((item) => (
                    <div key={item.title} className="rounded-xl border border-[var(--egvox-border-default)] bg-[var(--egvox-bg-canvas)] p-4">
                      <h4 className="text-sm font-semibold text-[var(--egvox-text-primary)]">{item.title}</h4>
                      <p className="mt-1 text-xs leading-relaxed text-[var(--egvox-text-secondary)]">{item.desc}</p>
                    </div>
                  ))}
              </div>
            </div>
          </div>
        </div>
      </section>

      {/* 3. BAGAIMANA CARA KERJA & ENAM SISTEM EGVOX */}
      <section id="cara-kerja" className="border-y border-[var(--egvox-border-default)] bg-[var(--egvox-bg-surface)] py-14">
        <div className="mx-auto max-w-7xl px-4 sm:px-6 lg:px-8 space-y-12">
          <div className="max-w-2xl">
            <h2 className="text-2xl sm:text-3xl font-bold tracking-tight text-[var(--egvox-text-primary)]">
              {t.landing.howItWorksTitle}
            </h2>
            <p className="mt-2 text-sm sm:text-base text-[var(--egvox-text-secondary)]">
              {t.landing.howItWorksSubtitle}
            </p>
          </div>

          <div className="grid gap-6 lg:grid-cols-3">
            {[
              {
                num: '01.',
                title: 'Vendor Project Marketplace',
                steps:
                  locale === 'id'
                    ? [
                        'Vendor Project Catalog dirancang untuk mempublikasikan brief setelah domain katalog tersedia.',
                        'Freelancer nantinya dapat mengajukan minat sesuai kapabilitas setelah katalog dibuka.',
                        'Work Order berversi akan dibuat melalui workflow kontrak pada fase lanjutan.',
                        'Pengiriman media privat, QA, dan delivery akan tersedia setelah fase produksi terkait diluncurkan.',
                      ]
                    : [
                        'The Vendor Project Catalog is planned to publish briefs after its catalog domain is delivered.',
                        'Freelancers will be able to express interest based on capability once the catalog opens.',
                        'Versioned Work Orders are planned for a later contract workflow.',
                        'Private media submission, QA and structured dataset delivery are planned for later production phases.',
                      ],
                ctaHref: '/marketplace/projects',
                ctaLabel: locale === 'id' ? 'Lihat Project Catalog' : 'Browse Project Catalog',
              },
              {
                num: '02.',
                title: locale === 'id' ? 'Rekrutmen Freelancer Privat' : 'Private Freelancer Recruitment',
                steps:
                  locale === 'id'
                    ? [
                        'Profil Contributor, Annotator & QA Specialist dirancang untuk menampilkan keahlian, perangkat, dan portfolio yang disetujui.',
                        'Penawaran rekrutmen privat direncanakan setelah verifikasi Vendor dan workflow recruitment tersedia.',
                        'Negosiasi dan reservasi dana akan mengikuti workflow kontrak dan ledger pada fase lanjutan.',
                        'Payout hanya akan diproses setelah workflow pembayaran dan QA acceptance diluncurkan.',
                      ]
                    : [
                        'Contributor, Annotator and QA profiles are designed to show approved skills, equipment and consented portfolios.',
                        'Private recruitment offers are planned after Vendor verification and recruitment workflows are delivered.',
                        'Negotiation and fund reservation will follow the later contract and ledger workflows.',
                        'Payouts will only be processed after payment and QA acceptance workflows are delivered.',
                      ],
                ctaHref: '/marketplace/services',
                ctaLabel: locale === 'id' ? 'Jelajahi Katalog Freelancer' : 'Browse Freelancer Catalog',
              },
              {
                num: '03.',
                title: 'Enterprise Managed Data Project',
                steps:
                  locale === 'id'
                    ? [
                        'Enterprise dapat mengirim inquiry awal melalui formulir partnership.',
                        'Proposal, SLA, dan kontrak memerlukan peninjauan serta fase Enterprise lanjutan.',
                        'Official Project dan alokasi workforce direncanakan pada fase lanjutan.',
                        'Collection, annotation, QA, packaging, dan delivery merupakan target workflow produksi.',
                      ]
                    : [
                        'Enterprise can submit an initial inquiry through the partnership form.',
                        'Proposal, SLA and contracts require review and later Enterprise phases.',
                        'Official Projects and workforce allocation are planned for later phases.',
                        'Managed capture, annotation, QA, packaging and delivery are target production workflows.',
                      ],
                ctaHref: '/enterprise/partnership',
                ctaLabel: locale === 'id' ? 'Ajukan Enterprise Request' : 'Submit Enterprise Request',
              },
            ].map((flow) => (
              <div
                key={flow.num}
                className="flex flex-col justify-between rounded-2xl border border-[var(--egvox-border-default)] bg-[var(--egvox-bg-canvas)] p-6"
              >
                <div>
                  <span className="text-xs font-mono font-semibold text-[#FC840E]">
                    {flow.num}
                  </span>
                  <h3 className="mt-1 text-lg font-bold text-[var(--egvox-text-primary)]">
                    {flow.title}
                  </h3>
                  <ol className="mt-4 space-y-2.5 text-sm text-[var(--egvox-text-secondary)]">
                    {flow.steps.map((s, idx) => (
                      <li key={s} className="flex items-start gap-2.5">
                        <span className="mt-0.5 flex h-5 w-5 shrink-0 items-center justify-center rounded-full bg-[#027F86]/12 text-[11px] font-bold text-[#027F86] dark:text-[#04B8B4] tabular-nums">
                          {idx + 1}
                        </span>
                        <span>{s}</span>
                      </li>
                    ))}
                  </ol>
                </div>
                <Link
                  href={flow.ctaHref}
                  className="mt-6 inline-flex items-center gap-1.5 text-sm font-semibold text-[#027F86] dark:text-[#04B8B4] hover:underline"
                >
                  <span>{flow.ctaLabel}</span>
                  <ArrowRight className="h-4 w-4" />
                </Link>
              </div>
            ))}
          </div>

          {/* 6 Pillars System */}
          <div className="border-t border-[var(--egvox-border-default)] pt-10">
            <h3 className="text-lg font-bold text-[var(--egvox-text-primary)]">
              {t.landing.systemTitle}
            </h3>
            <div className="mt-4 grid grid-cols-2 sm:grid-cols-3 lg:grid-cols-6 gap-3">
              {[
                {
                  name: 'Freelancer Network',
                  desc: locale === 'id' ? 'Profil Contributor & Annotator (bertahap)' : 'Contributor & Annotator profiles (phased)',
                  href: '/workspace?role=freelancer',
                },
                {
                  name: 'Project Catalog',
                  desc: locale === 'id' ? 'Listing kebutuhan dataset Vendor' : 'Vendor dataset collection briefs',
                  href: '/marketplace/projects',
                },
                {
                  name: 'Service Catalog',
                  desc: locale === 'id' ? 'Jasa perekaman & anotasi per jam' : 'Hourly capture & annotation services',
                  href: '/marketplace/services',
                },
                {
                  name: 'Data Operations',
                  desc: locale === 'id' ? 'Validasi media, QA & packaging' : 'Media validation, QA & packaging',
                  href: '/ops',
                },
                {
                  name: 'Enterprise Hub',
                  desc: locale === 'id' ? 'RFP, kontrak & Official Project' : 'RFP, contracts & Official Projects',
                  href: '/workspace?role=enterprise',
                },
                {
                  name: 'Control Plane',
                  desc: locale === 'id' ? 'Moderasi, rights, ledger & audit' : 'Moderation, rights, ledger & audit',
                  href: '/admin',
                },
              ].map((sys) => (
                <Link
                  key={sys.name}
                  href={sys.href}
                  className="rounded-xl border border-[var(--egvox-border-default)] bg-[var(--egvox-bg-canvas)] p-3.5 hover:border-[#027F86] transition-colors block"
                >
                  <p className="text-xs font-bold text-[#027F86] dark:text-[#04B8B4]">
                    {sys.name}
                  </p>
                  <p className="mt-1 text-xs text-[var(--egvox-text-secondary)]">
                    {sys.desc}
                  </p>
                </Link>
              ))}
            </div>
          </div>
        </div>
      </section>

      {/* 4. KATALOG MARKETPLACE EGVOX PREVIEW */}
      <section className="mx-auto max-w-7xl px-4 py-14 sm:px-6 lg:px-8">
        <div className="flex flex-col sm:flex-row sm:items-end justify-between gap-4">
          <div>
            <h2 className="text-2xl sm:text-3xl font-bold tracking-tight text-[var(--egvox-text-primary)]">
              {t.landing.catalogPreviewTitle}
            </h2>
            <p className="mt-1.5 text-sm text-[var(--egvox-text-secondary)]">
              {t.landing.catalogPreviewSubtitle}
            </p>
          </div>
          <div className="inline-flex max-w-full overflow-x-auto rounded-xl border border-[var(--egvox-border-default)] bg-[var(--egvox-bg-surface)] p-1 self-start">
            <button
              type="button"
              onClick={() => setCatalogTab('projects')}
              className={`inline-flex items-center gap-2 rounded-lg px-4 py-2 text-xs font-semibold transition-colors whitespace-nowrap ${
                catalogTab === 'projects'
                  ? 'bg-[#027F86] text-white'
                  : 'text-[var(--egvox-text-secondary)] hover:text-[var(--egvox-text-primary)]'
              }`}
            >
              <FolderKanban className="h-4 w-4" />
              <span>{locale === 'id' ? 'Katalog Proyek' : 'Project Catalog'}</span>
            </button>
            <button
              type="button"
              onClick={() => setCatalogTab('freelancers')}
              className={`inline-flex items-center gap-2 rounded-lg px-4 py-2 text-xs font-semibold transition-colors whitespace-nowrap ${
                catalogTab === 'freelancers'
                  ? 'bg-[#027F86] text-white'
                  : 'text-[var(--egvox-text-secondary)] hover:text-[var(--egvox-text-primary)]'
              }`}
            >
              <Users className="h-4 w-4" />
              <span>{locale === 'id' ? 'Katalog Freelancer' : 'Freelancer Catalog'}</span>
            </button>
          </div>
        </div>

        <div className="mt-6 flex justify-end">
          <Link
            href={catalogTab === 'projects' ? '/marketplace/projects' : '/marketplace/services'}
            className="inline-flex items-center gap-1 text-xs font-semibold text-[#027F86] dark:text-[#04B8B4] hover:underline"
          >
            <span>{catalogTab === 'projects' ? t.landing.moreProjects : t.landing.moreFreelancers}</span>
            <ArrowRight className="h-3.5 w-3.5" />
          </Link>
        </div>

        <div className="mt-6 grid gap-6 md:grid-cols-2 lg:grid-cols-3">
          <div className="col-span-full rounded-2xl border border-dashed border-[var(--egvox-border-default)] bg-[var(--egvox-bg-surface)] p-8 text-center">
            <h3 className="font-semibold text-[var(--egvox-text-primary)]">
              {locale === 'id' ? (catalogTab === 'projects' ? 'Katalog project publik belum tersedia' : 'Katalog layanan Freelancer belum tersedia') : (catalogTab === 'projects' ? 'Public project catalog is not available yet' : 'Public Freelancer catalog is not available yet')}
            </h3>
            <p className="mt-2 text-sm text-[var(--egvox-text-secondary)]">
              {locale === 'id' ? 'Preview katalog akan muncul setelah tersedia listing nyata yang telah melalui persetujuan publikasi.' : 'Catalog previews will appear when real listings are available and approved for public display.'}
            </p>
            <Link href={catalogTab === 'projects' ? '/marketplace/projects' : '/marketplace/services'} className="mt-4 inline-flex items-center gap-2 text-sm font-semibold text-[#027F86]">
              {locale === 'id' ? 'Kunjungi marketplace' : 'Visit marketplace'} <ArrowRight className="h-4 w-4" />
            </Link>
          </div>
        </div>
        {/* Bottom More Freelancer / More Projects CTA Button */}
        <div className="mt-7 flex justify-center">
          {catalogTab === 'freelancers' ? (
            <Link
              href="/marketplace/services"
              className="inline-flex h-11 items-center gap-2 rounded-xl border border-[#027F86] bg-[var(--egvox-bg-surface)] px-6 text-sm font-semibold text-[#027F86] dark:text-[#04B8B4] hover:bg-[#027F86] hover:text-white transition-colors"
            >
              <span>
                {locale === 'id'
                  ? 'Lihat Semua Freelancer di Marketplace'
                  : 'More Freelancers — View Full Marketplace Catalog'}
              </span>
              <ArrowRight className="h-4 w-4" />
            </Link>
          ) : (
            <Link
              href="/marketplace/projects"
              className="inline-flex h-11 items-center gap-2 rounded-xl border border-[#027F86] bg-[var(--egvox-bg-surface)] px-6 text-sm font-semibold text-[#027F86] dark:text-[#04B8B4] hover:bg-[#027F86] hover:text-white transition-colors"
            >
              <span>
                {locale === 'id'
                  ? 'Lihat Semua Proyek di Marketplace'
                  : 'More Projects — View Full Project Catalog'}
              </span>
              <ArrowRight className="h-4 w-4" />
            </Link>
          )}
        </div>

        {/* Vendor CTA Banner */}
        <div className="mt-8 flex flex-col sm:flex-row items-start sm:items-center justify-between gap-4 rounded-2xl bg-[#027F86] px-6 py-6 text-white">
          <div className="flex items-start gap-4">
            <span className="flex h-11 w-11 shrink-0 items-center justify-center rounded-xl bg-white/15">
              <Database className="h-6 w-6" />
            </span>
            <div>
              <h3 className="text-lg font-bold">
                {locale === 'id'
                  ? 'Punya Kebutuhan Dataset Khusus?'
                  : 'Have Custom Dataset Requirements?'}
              </h3>
              <p className="mt-0.5 text-sm text-white/85">
                {locale === 'id'
                  ? 'Publikasikan Project Catalog sebagai Dataset Vendor atau ajukan Enterprise Managed Project sesuai spesifikasi bisnis Anda.'
                  : 'Publish a Project Catalog brief as a Dataset Vendor or initiate an Enterprise Managed Project tailored to your specs.'}
              </p>
            </div>
          </div>
          <Link
            href="/onboarding/vendor"
            className="inline-flex h-11 shrink-0 items-center gap-2 rounded-xl bg-white px-5 text-sm font-semibold text-[#027F86] hover:bg-[#F4F8F8] transition-colors"
          >
            <span>{locale === 'id' ? 'Buat Proyek Sekarang' : 'Create Project Now'}</span>
            <ArrowRight className="h-4 w-4" />
          </Link>
        </div>
      </section>

      {/* 5. CONTOH DATA ANNOTATION & KATEGORI PLATFORM DENGAN CONTOH GAMBAR */}
      <section className="border-y border-[var(--egvox-border-default)] bg-[var(--egvox-bg-surface)] py-14">
        <div className="mx-auto max-w-7xl px-4 sm:px-6 lg:px-8 space-y-10">
          <div className="flex flex-col sm:flex-row sm:items-end justify-between gap-4">
            <div>
              <h2 className="text-2xl sm:text-3xl font-bold tracking-tight text-[var(--egvox-text-primary)]">
                {t.landing.annotationShowcaseTitle}
              </h2>
              <p className="mt-1.5 text-sm text-[var(--egvox-text-secondary)]">
                {t.landing.annotationShowcaseSubtitle}
              </p>
            </div>
            <div className="flex flex-wrap gap-1.5">
              {ANNOTATION_EXAMPLES.map((item) => (
                <button
                  key={item.id}
                  type="button"
                  onClick={() => setActiveAnnotationId(item.id)}
                  className={`rounded-lg px-3.5 py-2 text-xs font-semibold transition-colors ${
                    activeAnnotationId === item.id
                      ? 'bg-[#027F86] text-white'
                      : 'border border-[var(--egvox-border-default)] bg-[var(--egvox-bg-canvas)] text-[var(--egvox-text-secondary)] hover:bg-[var(--egvox-bg-subtle)]'
                  }`}
                >
                  {locale === 'id' ? item.labelId : item.labelEn}
                </button>
              ))}
            </div>
          </div>

          {/* 4-Card Category Visual Strip with Annotation Overlays (Cooking, Manufacture, Otomotif, Warehouse) */}
          <div className="grid grid-cols-2 lg:grid-cols-4 gap-4">
            {ANNOTATION_EXAMPLES.map((catEx) => {
              const isSelected = activeAnnotationId === catEx.id;
              return (
                <button
                  key={catEx.id}
                  type="button"
                  onClick={() => setActiveAnnotationId(catEx.id)}
                  className={`group text-left overflow-hidden rounded-2xl border transition-all ${
                    isSelected
                      ? 'border-[#027F86] ring-2 ring-[#027F86]/25 bg-[var(--egvox-bg-canvas)]'
                      : 'border-[var(--egvox-border-default)] bg-[var(--egvox-bg-canvas)] hover:border-[#027F86]/60'
                  }`}
                >
                  <span className="relative block aspect-[16/10] bg-[#102326] overflow-hidden">
                    <img
                      src={catEx.image}
                      alt={locale === 'id' ? catEx.titleId : catEx.titleEn}
                      referrerPolicy="no-referrer"
                      className="h-full w-full object-cover transition-transform duration-300 group-hover:scale-[1.03]"
                    />
                    {catEx.boxes.map((box) => (
                      <span
                        key={box.label}
                        className="pointer-events-none absolute block border rounded-xs"
                        style={{
                          borderColor: box.color,
                          top: box.top,
                          left: box.left,
                          width: box.width,
                          height: box.height,
                        }}
                      >
                        <span
                          className="inline-block px-1 py-0.2 text-[8px] font-mono font-bold text-white leading-tight"
                          style={{ backgroundColor: box.color }}
                        >
                          {box.label}
                        </span>
                      </span>
                    ))}
                    <span className="absolute bottom-1.5 left-1.5 rounded bg-black/75 px-1.5 py-0.5 text-[10px] font-mono text-white">
                      {catEx.duration}
                    </span>
                  </span>
                  <span className="block p-3">
                    <span className="block text-xs font-bold text-[var(--egvox-text-primary)]">
                      {locale === 'id' ? catEx.labelId : catEx.labelEn}
                    </span>
                    <span className="block text-[11px] text-[var(--egvox-text-muted)]">
                      {locale === 'id' ? catEx.shortCaptionId : catEx.shortCaptionEn}
                    </span>
                  </span>
                </button>
              );
            })}
          </div>

          {/* Interactive Detail Stage + Supported Annotation Type Visual Cards */}
          <div className="grid gap-6 lg:gap-8 lg:grid-cols-12 items-start">
            <div className="lg:col-span-7 min-w-0">
              <div className="relative overflow-hidden rounded-2xl border border-[var(--egvox-border-default)] bg-[#102326] aspect-[16/9]">
                <img
                  src={activeAnnotation.image}
                  alt={locale === 'id' ? activeAnnotation.titleId : activeAnnotation.titleEn}
                  referrerPolicy="no-referrer"
                  className="h-full w-full object-cover"
                />
                {activeAnnotation.boxes.map((box) => (
                  <div
                    key={box.label}
                    className="absolute border-2 rounded-sm"
                    style={{
                      borderColor: box.color,
                      top: box.top,
                      left: box.left,
                      width: box.width,
                      height: box.height,
                    }}
                  >
                    <span
                      className="inline-block px-1.5 py-0.5 text-[10px] font-mono font-semibold text-white"
                      style={{ backgroundColor: box.color }}
                    >
                      {box.label}
                    </span>
                  </div>
                ))}
                <div className="absolute bottom-2.5 sm:bottom-3 left-2.5 sm:left-3 right-2.5 sm:right-3 flex flex-wrap items-center justify-between gap-1.5">
                  <span className="rounded-md bg-black/75 px-2.5 py-1 text-[11px] sm:text-xs font-mono text-white tabular-nums">
                    {activeAnnotation.duration} ·{' '}
                    {locale === 'id' ? 'Skema Ditinjau Manusia' : 'Human Reviewed Schema'}
                  </span>
                  <span className="rounded-md bg-[#027F86] px-2.5 py-1 text-[10px] sm:text-[11px] font-semibold text-white">
                    {locale === 'id'
                      ? activeAnnotation.annotationTagId
                      : activeAnnotation.annotationTagEn}
                  </span>
                </div>
              </div>
            </div>

            <div className="lg:col-span-5 min-w-0 space-y-5">
              <div>
                <h3 className="text-xl font-bold text-[var(--egvox-text-primary)]">
                  {locale === 'id' ? activeAnnotation.titleId : activeAnnotation.titleEn}
                </h3>
                <p className="mt-2 text-sm leading-relaxed text-[var(--egvox-text-secondary)]">
                  {locale === 'id' ? activeAnnotation.descId : activeAnnotation.descEn}
                </p>
              </div>

              <div>
                <p className="text-xs font-bold uppercase tracking-wider text-[var(--egvox-text-muted)] mb-2.5">
                  {t.landing.supportedAnnotationTitle}
                </p>
                <div className="grid grid-cols-2 gap-3">
                  {ANNOTATION_TYPES.map((ann) => {
                    const Icon = ann.icon;
                    return (
                      <div
                        key={ann.id}
                        className="overflow-hidden rounded-xl border border-[var(--egvox-border-default)] bg-[var(--egvox-bg-canvas)]"
                      >
                        <div className="relative h-20 bg-[#102326] overflow-hidden">
                          <img
                            src={ann.image}
                            alt={ann.name}
                            referrerPolicy="no-referrer"
                            className="h-full w-full object-cover opacity-85"
                          />
                          {/* Visual schema overlay per annotation type */}
                          {ann.id === 'bbox' && (
                            <div className="pointer-events-none absolute inset-0">
                              <div className="absolute top-3 left-4 h-10 w-14 border-2 border-[#16835D]">
                                <span className="bg-[#16835D] px-1 text-[8px] font-mono text-white">
                                  hand
                                </span>
                              </div>
                              <div className="absolute top-6 right-5 h-8 w-12 border-2 border-[#FC840E]">
                                <span className="bg-[#FC840E] px-1 text-[8px] font-mono text-white">
                                  obj
                                </span>
                              </div>
                            </div>
                          )}
                          {ann.id === 'pose' && (
                            <svg
                              viewBox="0 0 120 60"
                              className="pointer-events-none absolute inset-0 h-full w-full"
                            >
                              <polyline
                                points="42,16 58,28 74,24 88,36"
                                fill="none"
                                stroke="#04B8B4"
                                strokeWidth="2.5"
                              />
                              <circle cx="42" cy="16" r="3" fill="#FDBA27" />
                              <circle cx="58" cy="28" r="3" fill="#FDBA27" />
                              <circle cx="74" cy="24" r="3" fill="#FDBA27" />
                              <circle cx="88" cy="36" r="3" fill="#FDBA27" />
                            </svg>
                          )}
                          {ann.id === 'seg' && (
                            <svg
                              viewBox="0 0 120 60"
                              className="pointer-events-none absolute inset-0 h-full w-full"
                            >
                              <polygon
                                points="45,14 82,18 90,46 40,44"
                                fill="#04B8B4"
                                fillOpacity="0.45"
                                stroke="#04B8B4"
                                strokeWidth="2"
                              />
                            </svg>
                          )}
                          {ann.id === 'track' && (
                            <div className="pointer-events-none absolute inset-0">
                              <div className="absolute top-3 left-6 h-9 w-14 border-2 border-dashed border-[#FC840E]">
                                <span className="bg-[#FC840E] px-1 text-[8px] font-mono text-white">
                                  ID#04
                                </span>
                              </div>
                              <div className="absolute bottom-2 right-5 h-7 w-12 border-2 border-dashed border-[#16835D]">
                                <span className="bg-[#16835D] px-1 text-[8px] font-mono text-white">
                                  ID#09
                                </span>
                              </div>
                            </div>
                          )}
                        </div>
                        <div className="p-2.5">
                          <div className="flex items-center gap-1.5">
                            <Icon className="h-3.5 w-3.5 text-[#027F86] dark:text-[#04B8B4]" />
                            <p className="text-xs font-bold text-[var(--egvox-text-primary)]">
                              {ann.name}
                            </p>
                          </div>
                          <p className="mt-0.5 text-[11px] text-[var(--egvox-text-muted)] line-clamp-2">
                            {locale === 'id' ? ann.descId : ann.descEn}
                          </p>
                        </div>
                      </div>
                    );
                  })}
                </div>
              </div>

              <div className="grid grid-cols-2 sm:grid-cols-4 gap-2 pt-1">
                {[
                  { icon: Video, label: 'Video' },
                  { icon: ImageIcon, label: locale === 'id' ? 'Gambar' : 'Images' },
                  { icon: Mic, label: 'Audio' },
                  { icon: Layers, label: 'Multimodal' },
                ].map((mod) => {
                  const Icon = mod.icon;
                  return (
                    <div
                      key={mod.label}
                      className="flex items-center gap-2 rounded-lg border border-[var(--egvox-border-default)] px-3 py-2 text-xs font-semibold text-[var(--egvox-text-primary)]"
                    >
                      <Icon className="h-3.5 w-3.5 text-[#FC840E]" />
                      <span>{mod.label}</span>
                    </div>
                  );
                })}
              </div>
            </div>
          </div>
        </div>
      </section>

      {/* 5B. PANDUAN PEMBUATAN VIDEO EGOCENTRIC & KEAMANAN DATA PRIBADI */}
      <section
        id="video-privacy-standards"
        className="border-b border-[var(--egvox-border-default)] bg-[var(--egvox-bg-canvas)] py-14 sm:py-16"
      >
        <div className="mx-auto max-w-7xl px-4 sm:px-6 lg:px-8 space-y-10">
          <div className="max-w-3xl">
            <p className="text-xs font-semibold text-[#027F86] dark:text-[#04B8B4]">
              {locale === 'id'
                ? 'Protokol Produksi & Kepatuhan Privasi Industri AI'
                : 'AI Industry Privacy Compliance & Capture Protocol'}
            </p>
            <h2 className="mt-1.5 text-balance text-2xl sm:text-3xl font-bold tracking-tight text-[var(--egvox-text-primary)]">
              {t.landing.privacyCaptureTitle}
            </h2>
            <p className="mt-2.5 text-sm sm:text-base leading-relaxed text-[var(--egvox-text-secondary)]">
              {t.landing.privacyCaptureSubtitle}
            </p>
          </div>

          {/* Interactive Raw Video Sanitization & Verified Hour Calculation Strip */}
          <div className="rounded-2xl border border-[var(--egvox-border-default)] bg-[var(--egvox-bg-surface)] p-6 sm:p-8 space-y-6">
            <div className="flex flex-col lg:flex-row lg:items-center justify-between gap-4 border-b border-[var(--egvox-border-default)] pb-5">
              <div>
                <h3 className="text-lg font-bold text-[var(--egvox-text-primary)]">
                  {locale === 'id'
                    ? 'Alur Pengolahan Video Mentah, Penghapusan Wajah & Kalkulasi Jam Valid'
                    : 'Target Media Governance & Duration Validation Model'}
                </h3>
                <p className="mt-1 text-xs sm:text-sm text-[var(--egvox-text-secondary)]">
                  {locale === 'id'
                    ? 'Setiap setor video mentah diseleksi secara objektif: hanya segmen gerakan yang dibutuhkan yang diambil, frame berisi wajah dipotong permanen, dan durasi valid dihitung per jam oleh Tim EgvoX.'
                    : 'The target media workflow is designed to review task relevance, privacy risks and duration before production acceptance becomes available.'}
                </p>
              </div>
              <div className="inline-flex flex-wrap gap-1.5 rounded-xl border border-[var(--egvox-border-default)] bg-[var(--egvox-bg-canvas)] p-1 shrink-0">
                {RAW_PIPELINE_STAGES.map((stage) => {
                  const active = activePipelineStageId === stage.id;
                  return (
                    <button
                      key={stage.id}
                      type="button"
                      onClick={() => setActivePipelineStageId(stage.id)}
                      className={`rounded-lg px-3 py-1.5 text-xs font-semibold transition-colors whitespace-nowrap shrink-0 ${
                        active
                          ? 'bg-[#027F86] text-white'
                          : 'text-[var(--egvox-text-secondary)] hover:text-[var(--egvox-text-primary)]'
                      }`}
                    >
                      {stage.step}. {locale === 'id' ? stage.shortId : stage.shortEn}
                    </button>
                  );
                })}
              </div>
            </div>

            <div className="grid gap-4 lg:grid-cols-3">
              {RAW_PIPELINE_STAGES.map((stage) => {
                const isSelected = activePipelineStageId === stage.id;
                const Icon =
                  stage.id === 'quarantine'
                    ? Lock
                    : stage.id === 'trim'
                    ? Scissors
                    : Clock;
                return (
                  <button
                    key={stage.id}
                    type="button"
                    onClick={() => setActivePipelineStageId(stage.id)}
                    className={`text-left rounded-xl border p-5 transition-colors ${
                      isSelected
                        ? 'border-[#027F86] bg-[#027F86]/6'
                        : 'border-[var(--egvox-border-default)] bg-[var(--egvox-bg-canvas)] hover:border-[#027F86]/50'
                    }`}
                  >
                    <div className="flex items-center justify-between gap-2">
                      <span className="text-xs font-mono font-bold text-[#027F86] dark:text-[#04B8B4] tabular-nums">
                        {stage.step} · {locale === 'id' ? stage.shortId : stage.shortEn}
                      </span>
                      <Icon className="h-4 w-4 text-[#027F86] dark:text-[#04B8B4]" />
                    </div>
                    <h4 className="mt-2.5 text-sm font-bold text-[var(--egvox-text-primary)]">
                      {locale === 'id' ? stage.titleId : stage.titleEn}
                    </h4>
                    <p className="mt-1.5 text-xs leading-relaxed text-[var(--egvox-text-secondary)]">
                      {locale === 'id' ? stage.descId : stage.descEn}
                    </p>
                  </button>
                );
              })}
            </div>

            {(() => {
              const activeStage =
                RAW_PIPELINE_STAGES.find((s) => s.id === activePipelineStageId) ||
                RAW_PIPELINE_STAGES[1];
              return (
                <div className="flex items-start gap-2.5 rounded-xl border border-[#027F86]/25 bg-[#027F86]/6 px-4 py-3 text-xs text-[var(--egvox-text-primary)]">
                  <ShieldCheck className="h-4 w-4 shrink-0 text-[#027F86] dark:text-[#04B8B4] mt-0.5" />
                  <p className="leading-relaxed">
                    {locale === 'id' ? activeStage.outcomeId : activeStage.outcomeEn}
                  </p>
                </div>
              );
            })()}
          </div>

          {/* Two-Column Split: Cara Membuat Video Egocentric (Left) & Keamanan Data Industri (Right) */}
          <div className="grid gap-6 lg:grid-cols-12 items-stretch">
            {/* Left: Capture Protocol for Contributors */}
            <div className="lg:col-span-6 rounded-2xl border border-[var(--egvox-border-default)] bg-[var(--egvox-bg-surface)] p-6 sm:p-8 flex flex-col justify-between space-y-6">
              <div>
                <div className="flex items-center gap-2.5">
                  <Camera className="h-5 w-5 text-[#027F86] dark:text-[#04B8B4]" />
                  <h3 className="text-lg font-bold text-[var(--egvox-text-primary)]">
                    {locale === 'id'
                      ? 'Cara Membuat Video Sesuai Standar Industri AI'
                      : 'How to Record Compliant Egocentric Video'}
                  </h3>
                </div>
                <p className="mt-1.5 text-xs sm:text-sm text-[var(--egvox-text-secondary)]">
                  {locale === 'id'
                    ? 'Ikuti empat aturan perekaman berikut agar video Anda lolos seleksi kualitas, bebas pelanggaran privasi, dan dihitung penuh oleh Tim QA EgvoX.'
                    : 'Use these four recording guidelines as preparation. Final acceptance criteria will be defined by each future project specification.'}
                </p>

                <div className="mt-5 divide-y divide-[var(--egvox-border-default)]">
                  {CAPTURE_STANDARDS_RULES.map((rule) => (
                    <div key={rule.num} className="py-3.5 first:pt-0 last:pb-0">
                      <div className="flex items-baseline gap-2.5">
                        <span className="text-xs font-mono font-bold text-[#027F86] dark:text-[#04B8B4] tabular-nums shrink-0">
                          {rule.num}.
                        </span>
                        <div>
                          <h4 className="text-sm font-bold text-[var(--egvox-text-primary)]">
                            {locale === 'id' ? rule.titleId : rule.titleEn}
                          </h4>
                          <p className="mt-1 text-xs leading-relaxed text-[var(--egvox-text-secondary)]">
                            {locale === 'id' ? rule.descId : rule.descEn}
                          </p>
                        </div>
                      </div>
                    </div>
                  ))}
                </div>
              </div>

              <div className="pt-2 border-t border-[var(--egvox-border-default)] flex flex-wrap items-center justify-between gap-3 text-xs">
                <span className="text-[var(--egvox-text-muted)]">
                  {locale === 'id'
                    ? 'Validasi durasi dan payout akan mengikuti workflow QA serta pembayaran pada fase lanjutan'
                    : 'Duration validation and payouts depend on later QA and payment workflows'}
                </span>
                <Link
                  href="/onboarding/freelancer"
                  className="inline-flex items-center gap-1.5 font-semibold text-[#027F86] dark:text-[#04B8B4] hover:underline whitespace-nowrap shrink-0"
                >
                  <span>{locale === 'id' ? 'Daftar sebagai Freelancer' : 'Apply as a Freelancer'}</span>
                  <ArrowRight className="h-3.5 w-3.5" />
                </Link>
              </div>
            </div>

            {/* Right: Data Security Architecture for Egocentric Video */}
            <div className="lg:col-span-6 rounded-2xl border border-[var(--egvox-border-default)] bg-[var(--egvox-bg-surface)] p-6 sm:p-8 flex flex-col justify-between space-y-6">
              <div>
                <div className="flex items-center gap-2.5">
                  <EyeOff className="h-5 w-5 text-[#027F86] dark:text-[#04B8B4]" />
                  <h3 className="text-lg font-bold text-[var(--egvox-text-primary)]">
                    {locale === 'id'
                      ? 'Lapisan Keamanan Data Pribadi Egocentric Video'
                      : 'Personal Data Security in Egocentric Video Ops'}
                  </h3>
                </div>
                <p className="mt-1.5 text-xs sm:text-sm text-[var(--egvox-text-secondary)]">
                  {locale === 'id'
                    ? 'Perlindungan berlapis bagi kontributor dan pihak ketiga sekaligus menjamin keabsahan lisensi dataset bagi perusahaan AI dan robotika.'
                    : 'Multi-layered protection for contributors and bystanders while guaranteeing clean commercial dataset provenance for AI teams.'}
                </p>

                <div className="mt-5 grid gap-3.5 sm:grid-cols-2">
                  {INDUSTRY_SECURITY_CONTROLS.map((ctrl) => (
                    <div
                      key={ctrl.titleEn}
                      className="rounded-xl border border-[var(--egvox-border-default)] bg-[var(--egvox-bg-canvas)] p-4"
                    >
                      <h4 className="text-xs sm:text-sm font-bold text-[var(--egvox-text-primary)]">
                        {locale === 'id' ? ctrl.titleId : ctrl.titleEn}
                      </h4>
                      <p className="mt-1.5 text-xs leading-relaxed text-[var(--egvox-text-secondary)]">
                        {locale === 'id' ? ctrl.descId : ctrl.descEn}
                      </p>
                    </div>
                  ))}
                </div>
              </div>

              <div className="pt-2 border-t border-[var(--egvox-border-default)] flex flex-wrap items-center justify-between gap-3 text-xs">
                <span className="text-[var(--egvox-text-muted)]">
                  {locale === 'id'
                    ? 'Rancangan kontrol audit · Akses berbasis peran · Perlindungan hak data'
                    : 'Audit-control design · Role-based access · Data rights protection'}
                </span>
                <Link
                  href="/enterprise/partnership"
                  className="inline-flex items-center gap-1.5 font-semibold text-[#FC840E] hover:underline whitespace-nowrap shrink-0"
                >
                  <span>{locale === 'id' ? 'Ajukan Brief Enterprise' : 'Submit Enterprise Brief'}</span>
                  <ArrowRight className="h-3.5 w-3.5" />
                </Link>
              </div>
            </div>
          </div>
        </div>
      </section>

      {/* 6. EKOSISTEM EGVOX, INDUSTRI & TRUST */}
      <section className="mx-auto max-w-7xl px-4 py-14 sm:px-6 lg:px-8 space-y-14">
        <div className="grid gap-6 lg:grid-cols-3">
          {[
            {
              title: locale === 'id' ? 'Kontributor / Freelancer' : 'Contributors / Freelancers',
              desc:
                locale === 'id'
                  ? 'Bergabung sebagai Contributor video egocentric, Data Annotator, atau QA Specialist; tawarkan kapabilitas Anda lewat Freelancer Service Catalog.'
                  : 'Join as an egocentric video Contributor, Data Annotator or QA Specialist and offer your capabilities through the Freelancer Service Catalog.',
              href: '/onboarding/freelancer',
              cta: locale === 'id' ? 'Daftar Freelancer' : 'Join as Freelancer',
              icon: Camera,
            },
            {
              title: 'Dataset Vendor / Provider',
              desc:
                locale === 'id'
                  ? 'Daftarkan organisasi Vendor; publikasi project dan recruitment akan tersedia setelah fase katalog dan matching.'
                  : 'Register a Vendor organization; project publishing and recruitment will follow the catalog and matching phases.',
              href: '/onboarding/vendor',
              cta: locale === 'id' ? 'Daftar Dataset Vendor' : 'Register Dataset Vendor',
              icon: Building2,
            },
            {
              title: locale === 'id' ? 'Perusahaan / Enterprise' : 'Enterprise Buyers',
              desc:
                locale === 'id'
                  ? 'Kontrak proyek terkelola resmi dengan EgvoX untuk collection, annotation, QA, hingga delivery dataset.'
                  : 'Contract directly with EgvoX for managed capture, annotation, QA, and dataset packaging.',
              href: '/enterprise/partnership',
              cta: locale === 'id' ? 'Ajukan Enterprise Request' : 'Submit Enterprise Request',
              icon: FileCheck2,
            },
          ].map((card) => {
            const Icon = card.icon;
            return (
              <Link
                key={card.title}
                href={card.href}
                className="group flex flex-col justify-between rounded-2xl border border-[var(--egvox-border-default)] bg-[var(--egvox-bg-surface)] p-6 hover:border-[#027F86] transition-colors"
              >
                <div>
                  <span className="inline-flex h-11 w-11 items-center justify-center rounded-xl bg-[#027F86]/10 text-[#027F86] dark:text-[#04B8B4]">
                    <Icon className="h-5 w-5" />
                  </span>
                  <h3 className="mt-4 text-lg font-bold text-[var(--egvox-text-primary)]">
                    {card.title}
                  </h3>
                  <p className="mt-2 text-sm text-[var(--egvox-text-secondary)]">
                    {card.desc}
                  </p>
                </div>
                <div className="mt-5 inline-flex items-center gap-1.5 text-sm font-semibold text-[#027F86] dark:text-[#04B8B4] group-hover:underline">
                  <span>{card.cta}</span>
                  <ArrowRight className="h-4 w-4" />
                </div>
              </Link>
            );
          })}
        </div>

        {/* Solusi Industri */}
        <div>
          <h2 className="text-xl sm:text-2xl font-bold text-[var(--egvox-text-primary)]">
            {t.landing.industriesTitle}
          </h2>
          <div className="mt-5 grid grid-cols-2 sm:grid-cols-3 lg:grid-cols-6 gap-3">
            {[
              { icon: Car, name: locale === 'id' ? 'Otomotif' : 'Automotive', slug: 'automotive' },
              { icon: Factory, name: locale === 'id' ? 'Manufaktur' : 'Manufacturing', slug: 'manufacturing' },
              { icon: Store, name: locale === 'id' ? 'Ritel' : 'Retail', slug: 'retail' },
              { icon: Truck, name: locale === 'id' ? 'Gudang' : 'Warehouse', slug: 'warehouse' },
              { icon: HeartPulse, name: locale === 'id' ? 'Kesehatan' : 'Healthcare', slug: 'healthcare' },
              { icon: GraduationCap, name: locale === 'id' ? 'Riset & Edukasi' : 'Research & Edu', slug: 'office' },
            ].map((ind) => {
              const Icon = ind.icon;
              return (
                <Link
                  key={ind.name}
                  href={`/categories/${ind.slug}`}
                  className="flex flex-col items-center justify-center gap-2 rounded-xl border border-[var(--egvox-border-default)] bg-[var(--egvox-bg-surface)] p-4 text-center hover:border-[#027F86] transition-colors"
                >
                  <Icon className="h-5 w-5 text-[#027F86] dark:text-[#04B8B4]" />
                  <span className="text-xs font-semibold text-[var(--egvox-text-primary)]">
                    {ind.name}
                  </span>
                </Link>
              );
            })}
          </div>
        </div>

        {/* Trust, Rights & Quality */}
        <div className="rounded-2xl border border-[var(--egvox-border-default)] bg-[var(--egvox-bg-surface)] p-6 sm:p-8">
          <div className="flex items-start gap-3">
            <Lock className="h-6 w-6 shrink-0 text-[#027F86] dark:text-[#04B8B4] mt-0.5" />
            <div>
              <h2 className="text-xl font-bold text-[var(--egvox-text-primary)]">
                {t.landing.trustTitle}
              </h2>
              <p className="mt-1 text-sm text-[var(--egvox-text-secondary)]">
                {locale === 'id'
                  ? 'Setiap aset video melewati tata kelola privasi, consent, dan QA berlapis sebelum dikirimkan ke buyer.'
                  : 'Every media asset passes privacy screening, explicit participant consent, and multi-stage QA prior to delivery.'}
              </p>
            </div>
          </div>
          <div className="mt-6 grid gap-4 sm:grid-cols-2 lg:grid-cols-4">
            {(locale === 'id'
              ? [
                  { title: 'Penanganan Video Mentah Privat', desc: 'Video mentah hanya diunggah untuk Work Order yang berwenang ke penyimpanan privat dan melewati karantina (checksum, format, pemindaian malware) sebelum direview.' },
                  { title: 'Data Rights & Consent', desc: 'Mencatat izin kontributor, pihak ketiga, lokasi kerja, retensi, dan batasan lisensi.' },
                  { title: 'Acceptance Criteria Objektif', desc: 'Penolakan wajib disertai kode alasan dan bukti; mendukung partial acceptance.' },
                  { title: 'Audit & RBAC Isolasi', desc: 'Setiap perubahan peran, kontrak, lisensi, dan unduhan media tercatat di audit log.' },
                ]
              : [
                  { title: 'Private Raw Video Handling', desc: 'Raw video is uploaded only for an authorized Work Order into private storage and passes quarantine (checksum, format, malware scan) before review.' },
                  { title: 'Data Rights & Consent', desc: 'Tracks contributor, bystander, and workplace site consent alongside retention bounds.' },
                  { title: 'Objective Acceptance Criteria', desc: 'Rejections require structured QA reason codes and support partial batch approvals.' },
                  { title: 'Audit & RBAC Isolation', desc: 'Every role change, contract snapshot, and media download event is logged.' },
                ]
            ).map((tr) => (
              <div key={tr.title} className="rounded-xl bg-[var(--egvox-bg-canvas)] p-4">
                <p className="text-xs font-bold text-[var(--egvox-text-primary)]">{tr.title}</p>
                <p className="mt-1 text-xs leading-relaxed text-[var(--egvox-text-secondary)]">{tr.desc}</p>
              </div>
            ))}
          </div>
        </div>
      </section>

      {cmsLanding.filter((item) => item.slug !== 'public-introduction').length > 0 && (
        <section className="border-t border-[var(--egvox-border-default)] bg-[var(--egvox-bg-surface)] py-10">
          <div className="mx-auto grid max-w-7xl gap-4 px-4 sm:px-6 lg:px-8 md:grid-cols-2">
            {cmsLanding.filter((item) => item.slug !== 'public-introduction').map((item) => (
              <article key={item.id} className="rounded-xl border border-[var(--egvox-border-default)] bg-[var(--egvox-bg-canvas)] p-5">
                <h2 className="text-lg font-bold">{item.title}</h2>
                {item.summary && <p className="mt-2 text-sm font-medium text-[var(--egvox-text-secondary)]">{item.summary}</p>}
                <p className="mt-3 whitespace-pre-wrap text-sm leading-relaxed text-[var(--egvox-text-secondary)]">{item.body}</p>
              </article>
            ))}
          </div>
        </section>
      )}

      {/* 7. ENTERPRISE PARTNERSHIP REQUEST FORM & FAQ */}
      <section className="border-t border-[var(--egvox-border-default)] bg-[var(--egvox-bg-surface)] py-14">
        <div className="mx-auto max-w-7xl px-4 sm:px-6 lg:px-8 grid gap-10 lg:gap-12 lg:grid-cols-12">
          <div className="lg:col-span-6 min-w-0">
            <h2 className="text-2xl font-bold text-[var(--egvox-text-primary)]">
              {t.landing.enterpriseFormTitle}
            </h2>
            <p className="mt-1.5 text-sm text-[var(--egvox-text-secondary)]">
              {t.landing.enterpriseFormSubtitle}
            </p>

            {inquirySubmitted ? (
              <div className="mt-6 rounded-2xl border border-[#16835D]/30 bg-[#16835D]/8 p-6 space-y-3">
                <div className="flex items-center gap-2 text-[#16835D] font-bold">
                  <CheckCircle2 className="h-5 w-5" />
                  <span>
                    {locale === 'id'
                      ? 'Permintaan Enterprise Tercatat (Status: submitted)'
                      : 'Enterprise Inquiry Recorded (Status: submitted)'}
                  </span>
                </div>
                <p className="text-sm text-[var(--egvox-text-secondary)]">
                  {locale === 'id'
                    ? 'Permintaan Anda telah tersimpan untuk ditinjau tim Partnership. Pengiriman formulir belum menghasilkan proposal atau kontrak otomatis.'
                    : 'Your inquiry has been recorded for Partnership team review. Submission does not automatically create a proposal or contract.'}
                </p>
                <button
                  type="button"
                  onClick={() => setInquirySubmitted(false)}
                  className="rounded-lg border border-[#027F86] px-4 py-2 text-xs font-semibold text-[#027F86]"
                >
                  {locale === 'id' ? 'Kirim Permintaan Lain' : 'Submit Another Request'}
                </button>
              </div>
            ) : (
              <>
              {inquirySubmitError && <p role="alert" className="mt-4 rounded-lg border border-red-300 bg-red-50 p-3 text-xs text-red-800">{inquirySubmitError}</p>}
              <form onSubmit={handleInquirySubmit} className="mt-6 space-y-4">
                <div aria-hidden="true" className="absolute -left-[10000px] h-px w-px overflow-hidden"><label>Fax number<input name="fax_number" type="text" tabIndex={-1} autoComplete="off" /></label></div>
                <div className="grid gap-4 sm:grid-cols-2">
                  <div>
                    <label className="block text-xs font-semibold text-[var(--egvox-text-primary)]">
                      {locale === 'id' ? 'Nama Perusahaan *' : 'Company Name *'}
                    </label>
                    <input
                      type="text"
                      value={companyName}
                      onChange={(e) => setCompanyName(e.target.value)}
                      placeholder={locale === 'id' ? 'PT Contoh Teknologi' : 'Acme Robotics Inc.'}
                      className="mt-1 w-full rounded-lg border border-[var(--egvox-border-default)] bg-[var(--egvox-bg-canvas)] px-3.5 py-2.5 text-sm focus:border-[#027F86] focus:outline-none"
                    />
                    {inquiryErrors.companyName && (
                      <p className="mt-1 text-xs text-[#C43D3D]">{inquiryErrors.companyName}</p>
                    )}
                  </div>
                  <div>
                    <label className="block text-xs font-semibold text-[var(--egvox-text-primary)]">
                      {locale === 'id' ? 'Negara *' : 'Country *'}
                    </label>
                    <select
                      value={country}
                      onChange={(e) => setCountry(e.target.value)}
                      className="mt-1 w-full rounded-lg border border-[var(--egvox-border-default)] bg-[var(--egvox-bg-canvas)] px-3.5 py-2.5 text-sm focus:border-[#027F86] focus:outline-none"
                    >
                      <option value="Indonesia">Indonesia</option>
                      <option value="Singapore">{locale === 'id' ? 'Singapura' : 'Singapore'}</option>
                      <option value="Japan">{locale === 'id' ? 'Jepang' : 'Japan'}</option>
                      <option value="United States">{locale === 'id' ? 'Amerika Serikat' : 'United States'}</option>
                      <option value="Germany">{locale === 'id' ? 'Jerman' : 'Germany'}</option>
                    </select>
                  </div>
                </div>

                <div className="grid gap-4 sm:grid-cols-2">
                  <div>
                    <label className="block text-xs font-semibold text-[var(--egvox-text-primary)]">
                      {locale === 'id' ? 'Email Bisnis *' : 'Business Email *'}
                    </label>
                    <input
                      type="email"
                      value={businessEmail}
                      onChange={(e) => setBusinessEmail(e.target.value)}
                      placeholder="procurement@company.com"
                      className="mt-1 w-full rounded-lg border border-[var(--egvox-border-default)] bg-[var(--egvox-bg-canvas)] px-3.5 py-2.5 text-sm focus:border-[#027F86] focus:outline-none"
                    />
                    {inquiryErrors.businessEmail && (
                      <p className="mt-1 text-xs text-[#C43D3D]">{inquiryErrors.businessEmail}</p>
                    )}
                  </div>
                  <div>
                    <label className="block text-xs font-semibold text-[var(--egvox-text-primary)]">
                      {locale === 'id' ? 'Website Perusahaan (Opsional)' : 'Company Website (Optional)'}
                    </label>
                    <input
                      type="text"
                      value={website}
                      onChange={(e) => setWebsite(e.target.value)}
                      placeholder="https://company.com"
                      className="mt-1 w-full rounded-lg border border-[var(--egvox-border-default)] bg-[var(--egvox-bg-canvas)] px-3.5 py-2.5 text-sm focus:border-[#027F86] focus:outline-none"
                    />
                  </div>
                </div>

                <div className="grid gap-4 sm:grid-cols-2">
                  <div>
                    <label className="block text-xs font-semibold text-[var(--egvox-text-primary)]">
                      {locale === 'id' ? 'Kontak Penanggung Jawab *' : 'Contact Person *'}
                    </label>
                    <input
                      type="text"
                      value={contactPerson}
                      onChange={(e) => setContactPerson(e.target.value)}
                      placeholder={locale === 'id' ? 'Nama & Jabatan' : 'Full Name & Role'}
                      className="mt-1 w-full rounded-lg border border-[var(--egvox-border-default)] bg-[var(--egvox-bg-canvas)] px-3.5 py-2.5 text-sm focus:border-[#027F86] focus:outline-none"
                    />
                    {inquiryErrors.contactPerson && (
                      <p className="mt-1 text-xs text-[#C43D3D]">{inquiryErrors.contactPerson}</p>
                    )}
                  </div>
                  <div>
                    <label className="block text-xs font-semibold text-[var(--egvox-text-primary)]">
                      {locale === 'id' ? 'Nomor Telepon / WhatsApp PIC *' : 'PIC Phone / WhatsApp Number *'}
                    </label>
                    <input
                      type="tel"
                      value={contactPhone}
                      onChange={(e) => setContactPhone(e.target.value)}
                      placeholder={locale === 'id' ? 'Contoh: +62 812-3456-7890' : 'e.g. +62 812-3456-7890'}
                      className="mt-1 w-full rounded-lg border border-[var(--egvox-border-default)] bg-[var(--egvox-bg-canvas)] px-3.5 py-2.5 text-sm tabular-nums focus:border-[#027F86] focus:outline-none"
                    />
                    {inquiryErrors.contactPhone && (
                      <p className="mt-1 text-xs text-[#C43D3D]">{inquiryErrors.contactPhone}</p>
                    )}
                  </div>
                </div>

                <div className="grid gap-4 sm:grid-cols-2">
                  <div>
                    <label className="block text-xs font-semibold text-[var(--egvox-text-primary)]">
                      {locale === 'id' ? 'Kategori Domain Data *' : 'Data Domain Category *'}
                    </label>
                    <select
                      value={domainCategory}
                      onChange={(e) => setDomainCategory(e.target.value)}
                      className="mt-1 w-full rounded-lg border border-[var(--egvox-border-default)] bg-[var(--egvox-bg-canvas)] px-3.5 py-2.5 text-sm focus:border-[#027F86] focus:outline-none"
                    >
                      {ACTIVITY_CATEGORIES.map((cat) => (
                        <option key={cat.slug} value={cat.nameEn}>
                          {locale === 'id' ? cat.nameId : cat.nameEn}
                        </option>
                      ))}
                    </select>
                  </div>
                  <div>
                    <label className="block text-xs font-semibold text-[var(--egvox-text-primary)]">
                      {locale === 'id' ? 'Estimasi Volume / Durasi (Per Jam) *' : 'Estimated Volume (Hours) *'}
                    </label>
                    <select
                      value={estimatedVolume}
                      onChange={(e) => setEstimatedVolume(e.target.value)}
                      className="mt-1 w-full rounded-lg border border-[var(--egvox-border-default)] bg-[var(--egvox-bg-canvas)] px-3.5 py-2.5 text-sm focus:border-[#027F86] focus:outline-none"
                    >
                      <option value="20 – 50 jam">
                        {locale === 'id' ? 'Estimasi 20 – 50 jam video' : 'Estimated 20 – 50 video hours'}
                      </option>
                      <option value="50 – 250 jam">
                        {locale === 'id' ? 'Estimasi 50 – 250 jam video' : 'Estimated 50 – 250 video hours'}
                      </option>
                      <option value="250 – 1.000 jam">
                        {locale === 'id' ? '250 – 1.000 jam (Skala Enterprise)' : '250 – 1,000 hours (Enterprise Scale)'}
                      </option>
                      <option value="1.000+ jam">
                        {locale === 'id' ? '1.000+ jam (Kustom Multi-Lokasi)' : '1,000+ hours (Multi-Region Custom)'}
                      </option>
                    </select>
                  </div>
                </div>

                <div className="grid gap-4 sm:grid-cols-2">
                  <div>
                    <label className="block text-xs font-semibold text-[var(--egvox-text-primary)]">
                      {locale === 'id' ? 'Format Delivery & Anotasi *' : 'Delivery & Annotation Format *'}
                    </label>
                    <select
                      value={deliveryFormat}
                      onChange={(e) => setDeliveryFormat(e.target.value)}
                      className="mt-1 w-full rounded-lg border border-[var(--egvox-border-default)] bg-[var(--egvox-bg-canvas)] px-3.5 py-2.5 text-sm focus:border-[#027F86] focus:outline-none"
                    >
                      <option value="MP4 + JSONL">MP4 + JSONL (Temporal & BBox)</option>
                      <option value="MP4 + COCO JSON">MP4 + COCO JSON</option>
                      <option value="MP4 + CSV">MP4 + CSV Manifest</option>
                      <option value="Raw MP4 + Rights Manifest">Raw MP4 + Rights Manifest Only</option>
                    </select>
                  </div>
                  <div>
                    <label className="block text-xs font-semibold text-[var(--egvox-text-primary)]">
                      {locale === 'id' ? 'Target Tenggat Waktu' : 'Target Timeline / Deadline'}
                    </label>
                    <input
                      type="text"
                      value={targetDeadline}
                      onChange={(e) => setTargetDeadline(e.target.value)}
                      placeholder="Q2 2026 / 8 minggu"
                      className="mt-1 w-full rounded-lg border border-[var(--egvox-border-default)] bg-[var(--egvox-bg-canvas)] px-3.5 py-2.5 text-sm focus:border-[#027F86] focus:outline-none"
                    />
                  </div>
                </div>

                <div>
                  <label className="block text-xs font-semibold text-[var(--egvox-text-primary)]">
                    {locale === 'id' ? 'Kebutuhan Data & Spesifikasi *' : 'Data Requirements & Specs *'}
                  </label>
                  <textarea
                    rows={3}
                    value={requirementSummary}
                    onChange={(e) => setRequirementSummary(e.target.value)}
                    placeholder={
                      locale === 'id'
                        ? 'Jelaskan kategori aktivitas, format anotasi, lokasi perekaman, dan target waktu...'
                        : 'Describe target activities, annotation schemas, regions, and timeline...'
                    }
                    className="mt-1 w-full rounded-lg border border-[var(--egvox-border-default)] bg-[var(--egvox-bg-canvas)] px-3.5 py-2.5 text-sm focus:border-[#027F86] focus:outline-none"
                  />
                  {inquiryErrors.requirementSummary && (
                    <p className="mt-1 text-xs text-[#C43D3D]">{inquiryErrors.requirementSummary}</p>
                  )}
                </div>

                <label className="flex items-start gap-2.5 text-xs text-[var(--egvox-text-secondary)]">
                  <input
                    type="checkbox"
                    checked={consentToContact}
                    onChange={(e) => setConsentToContact(e.target.checked)}
                    className="mt-0.5 h-4 w-4 rounded text-[#027F86]"
                  />
                  <span>
                    {locale === 'id'
                      ? 'Saya menyetujui tim EgvoX menghubungi saya untuk proses kualifikasi kebutuhan enterprise.'
                      : 'I consent to EgvoX contacting me to scope this enterprise dataset request.'}
                  </span>
                </label>
                {inquiryErrors.consentToContact && (
                  <p className="text-xs text-[#C43D3D]">{inquiryErrors.consentToContact}</p>
                )}

                <button
                  type="submit"
                  disabled={inquirySubmitting}
                  className="inline-flex h-11 items-center gap-2 rounded-xl bg-[#027F86] px-6 text-sm font-semibold text-white hover:bg-[#039998] transition-colors disabled:opacity-60"
                >
                  <span>
                    {inquirySubmitting ? (locale === 'id' ? 'Mengirim…' : 'Submitting…') : (locale === 'id' ? 'Kirim Permintaan Kemitraan' : 'Submit Partnership Request')}
                  </span>
                  <ArrowRight className="h-4 w-4" />
                </button>
              </form>
              </>
            )}
          </div>

          {/* FAQ */}
          <div className="lg:col-span-6 min-w-0">
            <h2 className="text-2xl font-bold text-[var(--egvox-text-primary)]">
              {t.landing.faqTitle}
            </h2>
            <div className="mt-6 space-y-3">
              {cmsFaq.length === 0 ? (
                <p className="rounded-xl border border-dashed border-[var(--egvox-border-default)] p-5 text-sm text-[var(--egvox-text-muted)]">
                  {locale === 'id' ? 'FAQ akan ditampilkan setelah konten tersedia.' : 'FAQ content will appear when published content is available.'}
                </p>
              ) : cmsFaq.map((item, idx) => {
                const isOpen = openFaqIdx === idx;
                return (
                  <div key={item.id} className="rounded-xl border border-[var(--egvox-border-default)] bg-[var(--egvox-bg-canvas)]">
                    <button type="button" onClick={() => setOpenFaqIdx(isOpen ? null : idx)} className="flex w-full items-center justify-between gap-4 px-5 py-4 text-left text-sm font-semibold text-[var(--egvox-text-primary)]">
                      <span>{item.title}</span>
                      <ChevronDown className={`h-4 w-4 shrink-0 text-[var(--egvox-text-muted)] transition-transform ${isOpen ? 'rotate-180' : ''}`} />
                    </button>
                    {isOpen && <div className="border-t border-[var(--egvox-border-default)] px-5 py-3.5 text-sm leading-relaxed text-[var(--egvox-text-secondary)] whitespace-pre-wrap">{item.body}</div>}
                  </div>
                );
              })}
            </div>
          </div>
        </div>
      </section>
    </div>
  );
};
