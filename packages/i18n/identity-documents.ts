// Static explanatory guidance for verification uploads. These are examples of
// commonly issued government photo IDs, not a statement of legal acceptance
// rules; the verification reviewer makes the final decision on each document.
type Locale = string;
type Text = { en: string; id: string };

/** Local names of the national photo ID card, keyed by ISO 3166-1 alpha-2. */
const NATIONAL_ID: Record<string, Text> = {
  ID: { en: 'KTP-el (Indonesian electronic identity card)', id: 'KTP-el (Kartu Tanda Penduduk elektronik)' },
  MY: { en: 'MyKad', id: 'MyKad' },
  SG: { en: 'NRIC', id: 'NRIC' },
  PH: { en: 'PhilSys National ID (PhilID / ePhilID)', id: 'PhilSys National ID (PhilID / ePhilID)' },
  TH: { en: 'Thai National ID Card', id: 'Kartu Identitas Nasional Thailand (Thai National ID Card)' },
  VN: { en: 'Citizen Identity Card (Căn cước / CCCD)', id: 'Kartu Identitas Warga (Căn cước / CCCD)' },
  CN: { en: 'Resident Identity Card (居民身份证)', id: 'Resident Identity Card (居民身份证)' },
  PK: { en: 'CNIC / SNIC', id: 'CNIC / SNIC' },
  BD: { en: 'National ID Card (NID)', id: 'Kartu Identitas Nasional (NID)' },
  LK: { en: 'National Identity Card (NIC)', id: 'Kartu Identitas Nasional (NIC)' },
  NG: { en: 'National Identity Card (NIN)', id: 'Kartu Identitas Nasional (NIN)' },
  KE: { en: 'National ID Card', id: 'Kartu Identitas Nasional' },
  ZA: { en: 'Smart ID Card', id: 'Smart ID Card' },
  EG: { en: 'National ID Card', id: 'Kartu Identitas Nasional' },
  TR: { en: 'Turkish Identity Card (T.C. Kimlik Kartı)', id: 'Kartu Identitas Turki (T.C. Kimlik Kartı)' },
  BR: { en: 'RG or CIN identity card', id: 'Kartu identitas RG atau CIN' },
  MX: { en: 'INE voter credential', id: 'Kredensial pemilih INE' },
  AR: { en: 'DNI', id: 'DNI' },
  CO: { en: 'Cédula de ciudadanía', id: 'Cédula de ciudadanía' },
  CL: { en: 'Cédula de identidad', id: 'Cédula de identidad' },
  PE: { en: 'DNI', id: 'DNI' },
  DE: { en: 'Personalausweis (national identity card)', id: 'Personalausweis (kartu identitas nasional)' },
  FR: { en: "Carte nationale d'identité", id: "Carte nationale d'identité" },
  ES: { en: 'DNI', id: 'DNI' },
  IT: { en: "Carta d'identità elettronica", id: "Carta d'identità elettronica" },
  NL: { en: 'Identiteitskaart', id: 'Identiteitskaart' },
  BE: { en: 'eID card', id: 'Kartu eID' },
  PT: { en: 'Cartão de Cidadão', id: 'Cartão de Cidadão' },
  PL: { en: 'Dowód osobisty', id: 'Dowód osobisty' },
};

/** Countries without a general national ID card, where a photo licence or state ID is the usual alternative. */
const LICENCE_ID: Record<string, Text> = {
  US: { en: "Driver's license or state ID card", id: 'SIM (driver\'s license) atau state ID card' },
  GB: { en: 'Photocard driving licence', id: 'SIM berfoto (photocard driving licence)' },
  CA: { en: "Driver's licence or provincial photo ID card", id: 'SIM atau kartu identitas berfoto provinsi' },
  AU: { en: 'Driver licence or state photo card', id: 'SIM atau photo card negara bagian' },
  NZ: { en: 'Driver licence', id: 'SIM (driver licence)' },
  JP: { en: "Driver's license (運転免許証)", id: 'SIM Jepang (運転免許証)' },
  IN: { en: 'Voter ID (EPIC) or PAN card', id: 'Kartu Pemilih (EPIC) atau kartu PAN' },
};

export type IdentityGuide = {
  /** Country-specific local document, when the country is known to this guide. */
  local?: string;
  accepted: string[];
  tips: string[];
};

const t = (x: Text, locale: Locale) => (locale === 'id' ? x.id : x.en);

export function identityDocumentGuide(countryCode: string | null | undefined, locale: Locale): IdentityGuide {
  const isId = locale === 'id';
  const cc = (countryCode || '').toUpperCase();
  const national = NATIONAL_ID[cc];
  const licence = LICENCE_ID[cc];
  const local = national ? t(national, locale) : licence ? t(licence, locale) : undefined;
  const accepted = [
    ...(local ? [local] : []),
    isId ? 'Paspor (dari negara mana pun)' : 'Passport (from any country)',
    ...(local
      ? []
      : [isId
        ? 'Kartu identitas nasional berfoto yang diterbitkan pemerintah negara Anda'
        : 'A government-issued national photo ID card from your country']),
  ];
  const tips = isId
    ? [
        'Dokumen asli dan masih berlaku (tidak kedaluwarsa).',
        'Foto jelas, tidak buram atau terpotong — keempat sudut kartu terlihat.',
        'Nama pada dokumen sama dengan nama lengkap di akun EgvoX Anda.',
        'Untuk kartu, unggah sisi depan; unggah sisi belakang sebagai file terpisah jika memuat data identitas.',
        'Jangan mengedit, menutup, atau memberi filter pada data di dokumen.',
      ]
    : [
        'Original document that is still valid (not expired).',
        'Clear photo, not blurry or cropped — all four corners of the card visible.',
        'The name on the document matches the full name on your EgvoX account.',
        'For cards, upload the front; upload the back as a separate file if it contains identity data.',
        'Do not edit, cover or filter any details on the document.',
      ];
  return { local, accepted, tips };
}

/** Business verification evidence examples for organization (vendor/enterprise) cases. */
export function organizationDocumentGuide(countryCode: string | null | undefined, locale: Locale): string[] {
  const isId = locale === 'id';
  if ((countryCode || '').toUpperCase() === 'ID') {
    return isId
      ? ['NIB (Nomor Induk Berusaha) dari OSS', 'Akta pendirian dan SK Kemenkumham', 'NPWP badan usaha', 'KTP-el atau paspor perwakilan berwenang', 'Surat kuasa, jika pengaju bukan direktur']
      : ['NIB (Business Identification Number) from OSS', 'Deed of establishment and Ministry of Law approval', 'Company tax ID (NPWP)', "Authorized representative's KTP-el or passport", 'Power of attorney, if the submitter is not a director'];
  }
  return isId
    ? ['Sertifikat pendirian / registrasi usaha', 'Dokumen nomor pajak perusahaan', 'Bukti alamat usaha', 'Kartu identitas berfoto atau paspor perwakilan berwenang', 'Surat kuasa, jika pengaju bukan direktur']
    : ['Certificate of incorporation / business registration', 'Company tax registration document', 'Proof of business address', "Authorized representative's photo ID or passport", 'Power of attorney, if the submitter is not a director'];
}

/** Human-readable verification case type. */
export function verificationCaseLabel(caseType: string, locale: Locale): string {
  const isId = locale === 'id';
  const labels: Record<string, Text> = {
    identity_and_capability: { en: 'Identity & capability verification', id: 'Verifikasi identitas & kapabilitas' },
    organization_legal_identity: { en: 'Organization legal identity', id: 'Identitas legal organisasi' },
    vendor_kyb: { en: 'Vendor business verification (KYB)', id: 'Verifikasi bisnis vendor (KYB)' },
  };
  const l = labels[caseType];
  return l ? (isId ? l.id : l.en) : caseType.replace(/_/g, ' ');
}

export function isOrganizationCase(caseType: string): boolean {
  return caseType === 'organization_legal_identity' || caseType === 'vendor_kyb';
}
