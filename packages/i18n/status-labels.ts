// Shared display labels for API status/enum codes (PRD §13.1–13.2). Codes stay English in the API and database;
// clients show them in the selected language. Unknown codes fall back to the code with underscores removed.
const ID: Record<string, string> = {
  accepted: 'diterima', active: 'aktif', agreement_signed: 'perjanjian ditandatangani', answered: 'dijawab', appealed: 'dibanding',
  approved: 'disetujui', archived: 'diarsipkan', assigned: 'ditugaskan', authorized: 'diotorisasi', available: 'tersedia',
  billing_profile_missing: 'profil penagihan belum ada', canceled: 'dibatalkan', cancelled: 'dibatalkan', changes_requested: 'perlu perubahan',
  closed: 'ditutup', committed: 'dikomit', completed: 'selesai', contacted: 'dihubungi', countered: 'counteroffer', created: 'dibuat',
  currency_region_mismatch: 'mata uang/wilayah tidak cocok', dead_letter: 'gagal permanen', decision_proposed: 'keputusan diusulkan',
  declared: 'dideklarasikan', declined: 'ditolak', deleted: 'dihapus', delivered: 'dikirim', disabled: 'nonaktif', draft: 'draft', evidence_requested: 'bukti diminta',
  expired: 'kedaluwarsa', failed: 'gagal', filled: 'terpenuhi', finalized: 'difinalisasi', funding_confirmed: 'dana terkonfirmasi',
  funding_pending: 'menunggu dana', human_review: 'review manual', in_progress: 'dikerjakan', in_review: 'direview', inactive: 'nonaktif',
  insufficient: 'tidak mencukupi', invited: 'diundang', limited: 'terbatas', not_checked: 'belum dicek', not_payable: 'tidak dibayarkan',
  not_qualified: 'tidak memenuhi syarat', offer_pending: 'menunggu penawaran', offer_preparation: 'persiapan penawaran', open: 'terbuka',
  opened: 'dibuka', paid: 'dibayar', partially_filled: 'terpenuhi sebagian', partially_refunded: 'direfund sebagian', pending: 'tertunda',
  pending_provider: 'menunggu penyedia', planned: 'direncanakan', processing: 'diproses', proposed: 'diusulkan',
  provider_not_configured: 'penyedia belum dikonfigurasi', published: 'terbit', qualified: 'memenuhi syarat', quarantined: 'dikarantina',
  queued: 'antre', ready: 'siap', refunded: 'direfund', registered: 'terdaftar', rejected: 'ditolak', release_blocked: 'rilis tertahan',
  released: 'dirilis', removed: 'dihapus', requested: 'diminta', reserved: 'direservasi', resolved: 'selesai', responded: 'ditanggapi',
  retained: 'disimpan', retry: 'diulang', reversed: 'dibalik', review: 'review', reviewing: 'sedang direview', revision_requested: 'revisi diminta',
  revoked: 'dicabut', rework: 'rework', rework_required: 'perlu rework', running: 'berjalan', scheduled: 'terjadwal',
  screening_declined: 'screening ditolak', screening_invited: 'diundang screening', screening_responded: 'screening dijawab', sent: 'terkirim',
  settled: 'settle', shortlisted: 'masuk shortlist', signature_pending: 'menunggu tanda tangan', submitted: 'dikirim', succeeded: 'berhasil',
  sufficient: 'mencukupi', superseded: 'digantikan', suspended: 'ditangguhkan', takedown: 'diturunkan', technical_validation: 'validasi teknis',
  unavailable: 'tidak tersedia', under_review: 'sedang direview', unverified: 'belum terverifikasi', uploaded: 'terunggah', uploading: 'mengunggah',
  planning: 'perencanaan', paused: 'dijeda', ready_for_review: 'siap ditinjau', blocked: 'diblokir', replaced: 'diganti',
  lead_submitted: 'lead masuk', qualification: 'kualifikasi', discovery: 'discovery', requirements_defined: 'requirement ditetapkan', proposal_draft: 'draf proposal', proposal_sent: 'proposal terkirim', negotiation: 'negosiasi', contract_pending: 'menunggu kontrak', contract_signed: 'kontrak ditandatangani', disqualified: 'didiskualifikasi', pending_signature: 'menunggu tanda tangan', signed: 'ditandatangani',
  validated: 'tervalidasi', verified: 'terverifikasi', viewed: 'dilihat', withdrawn: 'ditarik', reviewer_assigned: 'reviewer ditugaskan', not_applicable: 'tidak berlaku',
  required: 'wajib', optional: 'opsional', upheld: 'dipertahankan', overturned: 'dibatalkan', partially_overturned: 'dibatalkan sebagian',
  pass: 'lolos', fail: 'gagal', warning: 'peringatan', release: 'rilis', reversal: 'pembalikan', none: 'tidak ada', acknowledged: 'diakui',
  configured: 'terkonfigurasi', not_configured: 'belum dikonfigurasi',
  refund_pending: 'menunggu refund', pending_approval: 'menunggu persetujuan', recorded: 'tercatat', overdue: 'lewat jatuh tempo', issued: 'diterbitkan',
  'awaiting acknowledgement': 'menunggu pengakuan', clean: 'bersih', infected: 'terinfeksi', error: 'galat', unpublished: 'belum terbit',
  live: 'aktif', moderation: 'moderasi', awaiting_moderation: 'menunggu moderasi', accepted_by_parties: 'diterima para pihak',
  appeal_decided: 'banding diputus', vendor_reviewer: 'reviewer vendor', platform_qa: 'QA platform', platform_reviewer: 'reviewer platform',
  qa_specialist: 'QA Specialist', contributor: 'kontributor', organization: 'organisasi', platform: 'platform', annotator: 'annotator',
  reviewer: 'reviewer', rejection: 'penolakan', rework_request: 'permintaan rework', acceptance: 'penerimaan', review_delay: 'keterlambatan review',
  other: 'lainnya', recruiter: 'perekrut', freelancer: 'freelancer',
};

export function statusLabel(code: string | null | undefined, locale: string): string {
  if (!code) return '—';
  if (locale === 'id' && ID[code]) return ID[code];
  return code.replaceAll('_', ' ');
}
