// Native port of the Web PWA yellow "next steps" notice (apps/web/workspace/GettingStartedBanner.tsx).
// Same sources (GET /verification/status and the freelancer service or vendor project listings), same steps, states and
// copy. It hides itself once identity is approved and a catalog entry is approved or published, and says so when a status
// cannot be loaded instead of guessing. Identity onboarding, verification documents and catalog profiles are completed in
// the Web PWA (as elsewhere in the app), so each step opens the matching Web page.
// Documented platform deviation: the Web lucide icons are replaced by text markers (no icon library in the app).
import { useEffect, useState } from 'react';
import { Linking, Pressable, Text, View } from 'react-native';
import { useApi } from './api';
import { useI18n } from './i18n';
import { colors, font, radius, space } from './theme';

type Persona = 'freelancer' | 'vendor' | 'enterprise';
type StepState = 'todo' | 'pending' | 'fix' | 'done' | 'unknown';
type Case = { subject_type: string; subject_id: string; status: string };

function identityState(cases: Case[] | null, subjectType: 'freelancer' | 'organization', subjectId?: string | null): StepState {
  if (!cases) return 'unknown';
  const mine = cases.filter((c) => c.subject_type === subjectType && (!subjectId || c.subject_id === subjectId));
  if (mine.some((c) => c.status === 'approved')) return 'done';
  const latest = mine[0];
  if (!latest || latest.status === 'draft') return 'todo';
  if (latest.status === 'changes_requested' || latest.status === 'rejected') return 'fix';
  return 'pending';
}

function listingState(statuses: string[] | null): StepState {
  if (!statuses) return 'unknown';
  if (statuses.some((s) => s === 'approved' || s === 'published')) return 'done';
  if (statuses.some((s) => s === 'submitted' || s === 'under_review')) return 'pending';
  if (statuses.some((s) => s === 'changes_requested' || s === 'rejected')) return 'fix';
  return 'todo';
}

export function GettingStartedBanner({ persona, organizationId, hasName }: { persona: Persona; organizationId?: string | null; hasName: boolean }) {
  const api = useApi(); const { t, webUrl } = useI18n();
  const [cases, setCases] = useState<Case[] | null | undefined>(undefined);
  const [listings, setListings] = useState<string[] | null | undefined>(undefined);

  useEffect(() => {
    let alive = true;
    api<{ items: Case[] }>('/verification/status').then((r) => { if (alive) setCases(r.items); }).catch(() => { if (alive) setCases(null); });
    const url = persona === 'freelancer' ? '/freelancer/services' : persona === 'vendor' && organizationId ? '/vendor/projects?organization_id=' + encodeURIComponent(organizationId) + '&limit=100' : null;
    (url ? api<{ items: { status: string }[] }>(url).then((r) => r.items.map((i) => i.status)) : Promise.resolve<string[]>([]))
      .then((items) => { if (alive) setListings(items); }).catch(() => { if (alive) setListings(null); });
    return () => { alive = false; };
  }, [api, persona, organizationId]);

  if (cases === undefined || listings === undefined) return null;
  const idState = persona === 'freelancer' ? identityState(cases, 'freelancer') : identityState(cases, 'organization', organizationId);
  const catState: StepState = persona === 'enterprise' ? 'done' : listingState(listings);
  const steps: { key: string; state: StepState; title: string; detail: string; path: string; cta: string }[] = [];
  if (!hasName) steps.push({ key: 'name', state: 'todo', title: t('Add your full name', 'Lengkapi nama lengkap'), detail: t('Your profile has no name yet. Reviewers need it to match your identity documents.', 'Profil Anda belum memiliki nama. Reviewer membutuhkannya untuk mencocokkan dokumen identitas.'), path: '/account/profile', cta: t('Open profile', 'Buka profil') });

  const identityCopy: Record<StepState, [string, string]> = {
    todo: [t('Submit identity verification', 'Ajukan verifikasi identitas'), persona === 'freelancer' ? t('Complete onboarding and upload a photo ID (passport or national ID card) so EgvoX can verify you.', 'Selesaikan onboarding dan unggah kartu identitas berfoto (KTP-el atau paspor) agar EgvoX dapat memverifikasi Anda.') : t('Submit your organization for legal-identity verification and upload its documents.', 'Ajukan verifikasi identitas legal organisasi dan unggah dokumennya.')],
    pending: [t('Identity verification awaiting review', 'Verifikasi identitas menunggu review'), persona === 'freelancer' ? t('Upload a photo ID if you have not yet: passport, or your national ID card (e.g. KTP-el in Indonesia). PDF/JPEG/PNG. We will notify you once it is reviewed.', 'Unggah kartu identitas berfoto jika belum: KTP-el atau paspor (WNA: paspor atau kartu identitas nasional negara Anda). PDF/JPEG/PNG. Anda akan diberi notifikasi setelah direview.') : t('Upload your organization documents (business registration, tax ID, representative ID) if you have not yet. We will notify you once it is reviewed.', 'Unggah dokumen organisasi (registrasi usaha, NPWP/nomor pajak, identitas perwakilan) jika belum. Anda akan diberi notifikasi setelah direview.')],
    fix: [t('Identity verification needs changes', 'Verifikasi identitas perlu diperbaiki'), t('A reviewer asked for changes. Open the verification page to see the reason and upload corrected documents.', 'Reviewer meminta perbaikan. Buka halaman verifikasi untuk melihat alasannya dan unggah dokumen yang benar.')],
    done: [t('Identity verified', 'Identitas terverifikasi'), ''],
    unknown: [t('Identity verification status unavailable', 'Status verifikasi identitas belum dapat dimuat'), t('Open the verification page to check it.', 'Buka halaman verifikasi untuk mengeceknya.')],
  };
  const identityPath = idState === 'todo' && persona === 'freelancer' && !cases?.some((c) => c.subject_type === 'freelancer') ? '/onboarding/freelancer'
    : idState === 'todo' && persona !== 'freelancer' && !organizationId ? '/onboarding/' + persona : '/account/verification';
  steps.push({ key: 'identity', state: idState, title: identityCopy[idState][0], detail: identityCopy[idState][1], path: identityPath, cta: t('Go to identity verification', 'Ke verifikasi identitas') });

  if (persona !== 'enterprise') {
    const copy: Record<StepState, [string, string]> = persona === 'freelancer' ? {
      todo: [t('Complete your catalog profile', 'Lengkapi profil katalog'), t('Create a capability profile (services, devices, skills) and submit it for review so vendors can find and recruit you.', 'Buat profil kapabilitas (layanan, perangkat, keahlian) lalu kirim untuk review agar vendor dapat menemukan dan merekrut Anda.')],
      pending: [t('Catalog profile awaiting review', 'Profil katalog menunggu review'), t('Your profile is in the review queue. It appears in the public catalog once approved.', 'Profil Anda sedang dalam antrean review. Profil tampil di katalog publik setelah disetujui.')],
      fix: [t('Catalog profile needs changes', 'Profil katalog perlu diperbaiki'), t('Open your capability profile to see the reviewer note, update it and submit again.', 'Buka profil kapabilitas untuk melihat catatan reviewer, perbarui, lalu kirim ulang.')],
      done: [t('Catalog profile published', 'Profil katalog terpublikasi'), ''],
      unknown: [t('Catalog profile status unavailable', 'Status profil katalog belum dapat dimuat'), t('Open your capability profile to check it.', 'Buka profil kapabilitas untuk mengeceknya.')],
    } : {
      todo: [t('Publish your first project in the catalog', 'Publikasikan proyek pertama di katalog'), t('Create a project listing and submit it for moderation so freelancers can apply.', 'Buat listing proyek dan kirim untuk moderasi agar freelancer dapat melamar.')],
      pending: [t('Project listing awaiting moderation', 'Listing proyek menunggu moderasi'), t('It appears in the public catalog once approved.', 'Listing tampil di katalog publik setelah disetujui.')],
      fix: [t('Project listing needs changes', 'Listing proyek perlu diperbaiki'), t('Open the project to see the moderator note and resubmit.', 'Buka proyek untuk melihat catatan moderator lalu kirim ulang.')],
      done: [t('Project published', 'Proyek terpublikasi'), ''],
      unknown: [t('Project listing status unavailable', 'Status listing proyek belum dapat dimuat'), t('Open your projects to check it.', 'Buka daftar proyek untuk mengeceknya.')],
    };
    steps.push({ key: 'catalog', state: catState, title: copy[catState][0], detail: copy[catState][1], path: '/workspace?tab=services', cta: persona === 'freelancer' ? t('Go to catalog profile', 'Ke profil katalog') : t('Go to projects', 'Ke proyek') });
  }

  const open = steps.filter((s) => s.state !== 'done');
  if (!open.length) return null;
  const w = colors.warning;
  return <View accessibilityLabel={t('Next steps', 'Langkah berikutnya')} style={{ backgroundColor: w.bg, borderColor: w.border, borderWidth: 1, borderRadius: radius.card, padding: space[4], marginBottom: space[3] }}>
    <Text style={{ color: w.fg, fontWeight: '700', fontSize: font.sm }}>⚠ {t('Complete your account to start working on EgvoX', 'Lengkapi akun Anda untuk mulai bekerja di EgvoX')}</Text>
    <Text style={{ color: w.fg, fontSize: font.xs, marginTop: 4 }}>{t(`${open.length} step${open.length > 1 ? 's' : ''} left. This notice disappears automatically once everything is verified.`, `Tersisa ${open.length} langkah. Peringatan ini hilang otomatis setelah semuanya terverifikasi.`)}</Text>
    {steps.map((s, i) => <View key={s.key} style={{ marginTop: space[3] }}>
      <Text style={{ color: w.fg, fontSize: font.xs, fontWeight: '600', textDecorationLine: s.state === 'done' ? 'line-through' : 'none', opacity: s.state === 'done' ? 0.7 : 1 }}>{s.state === 'done' ? '✓' : s.state === 'pending' ? '◷' : '○'} {i + 1}. {s.title}</Text>
      {s.state !== 'done' && s.detail ? <Text style={{ color: w.fg, fontSize: font.xs, marginTop: 2 }}>{s.detail}</Text> : null}
      {s.state !== 'done' ? <Pressable accessibilityRole="link" onPress={() => void Linking.openURL(webUrl(s.path))} style={{ alignSelf: 'flex-start', marginTop: 6, backgroundColor: '#F59E0B', borderRadius: radius.control, paddingHorizontal: space[3], minHeight: 36, justifyContent: 'center' }}>
        <Text style={{ color: '#451A03', fontWeight: '600', fontSize: font.xs }}>{s.cta} →</Text></Pressable> : null}
    </View>)}
  </View>;
}
