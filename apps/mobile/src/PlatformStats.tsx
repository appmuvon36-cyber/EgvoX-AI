// Native port of the Web PWA landing section "EgvoX dalam angka" (apps/web/corporate-site/PlatformStatsSection.tsx).
// Same public endpoint (GET /api/v1/public/platform-stats), labels, definitions and rules: every signed-up account and
// organization is counted, including those still in validation; cards whose count is 0 are hidden; nothing is invented.
// Documented platform deviation: the Web card icons (lucide) are omitted because the app ships no icon library.
import { useCallback, useEffect, useRef, useState } from 'react';
import { AppState, Text, View } from 'react-native';
import { useApi } from './api';
import { useI18n } from './i18n';
import { colors, font, radius, space } from './theme';

type Stats = {
  freelancers: number; video_contributors: number; data_annotators: number; qa_specialists: number; freelancer_countries: number;
  vendors: number; enterprises: number; catalog_projects: number; official_projects: number; approved_video_hours: number;
};

export function PlatformStats() {
  const api = useApi(); const { t, locale } = useI18n();
  const [stats, setStats] = useState<Stats | null>(null); const [failed, setFailed] = useState(false);
  const loaded = useRef(false);
  const load = useCallback(async () => {
    try { const s = await api<Stats>('public/platform-stats', { auth: false }); loaded.current = true; setStats(s); setFailed(false); }
    catch { if (!loaded.current) setFailed(true); }
  }, [api]);
  useEffect(() => {
    void load();
    const timer = setInterval(() => { if (AppState.currentState === 'active') void load(); }, 30000);
    const sub = AppState.addEventListener('change', (state) => { if (state === 'active') void load(); });
    return () => { clearInterval(timer); sub.remove(); };
  }, [load]);

  const n = (v: number, digits = 0) => new Intl.NumberFormat(locale === 'id' ? 'id-ID' : 'en-US', { maximumFractionDigits: digits }).format(v);
  const cards = stats ? [
    { raw: stats.catalog_projects + stats.official_projects, value: n(stats.catalog_projects + stats.official_projects), label: t('Projects', 'Proyek'),
      hint: t(`${n(stats.catalog_projects)} catalog · ${n(stats.official_projects)} Official EgvoX`, `${n(stats.catalog_projects)} katalog · ${n(stats.official_projects)} Official EgvoX`) },
    { raw: stats.freelancers, value: n(stats.freelancers), label: t('Registered freelancers', 'Freelancer terdaftar'),
      hint: t(`from ${n(stats.freelancer_countries)} countries`, `dari ${n(stats.freelancer_countries)} negara`) },
    { raw: stats.video_contributors, value: n(stats.video_contributors), label: t('Video contributors', 'Kontributor video'), hint: t('Egocentric capture', 'Perekaman egocentric') },
    { raw: stats.data_annotators, value: n(stats.data_annotators), label: 'Data Annotator', hint: t('Data annotation', 'Anotasi data') },
    { raw: stats.qa_specialists, value: n(stats.qa_specialists), label: 'QA Specialist', hint: t('Independent quality review', 'Review kualitas independen') },
    { raw: stats.vendors, value: n(stats.vendors), label: t('Dataset vendors', 'Vendor dataset'), hint: t('Registered vendor organizations', 'Organisasi vendor terdaftar') },
    { raw: stats.enterprises, value: n(stats.enterprises), label: t('Enterprise clients', 'Klien enterprise'), hint: t('Registered enterprise organizations', 'Organisasi enterprise terdaftar') },
    { raw: stats.approved_video_hours, value: n(stats.approved_video_hours, 1), label: t('QA-approved video hours', 'Jam video disetujui QA'), hint: t('Accepted by independent QA', 'Diterima QA independen') },
  ].filter((c) => c.raw > 0) : [];
  if (stats && cards.length === 0) return null;

  return <View accessibilityLabel={t('EgvoX in numbers', 'EgvoX dalam angka')} style={{ marginVertical: space[4] }}>
    <Text style={{ color: colors.brand, fontWeight: '600', fontSize: font.sm }}>{t('EgvoX in numbers', 'EgvoX dalam angka')}</Text>
    <Text style={{ color: colors.text, fontWeight: '700', fontSize: font.xl, marginTop: 4 }}>{t('Registered community and projects', 'Komunitas dan proyek yang sudah terdaftar')}</Text>
    <Text style={{ color: colors.textMuted, fontSize: font.xs, marginTop: 6 }}>{t('Live from the EgvoX database. Counts every account and organization that has signed up, including those still being validated.', 'Data langsung dari database EgvoX. Menghitung semua akun dan organisasi yang sudah mendaftar, termasuk yang masih dalam proses validasi.')}</Text>
    {failed
      ? <View style={{ marginTop: space[4], borderWidth: 1, borderStyle: 'dashed', borderColor: colors.border, borderRadius: radius.card, padding: space[5] }}>
          <Text accessibilityRole="alert" style={{ color: colors.textMuted, fontSize: font.sm, textAlign: 'center' }}>{t('Platform statistics could not be loaded. Pull to refresh or try again later.', 'Statistik platform belum dapat dimuat. Tarik untuk memuat ulang atau coba lagi nanti.')}</Text>
        </View>
      : <View style={{ marginTop: space[4], flexDirection: 'row', flexWrap: 'wrap', justifyContent: 'space-between', rowGap: 12 }}>
          {stats ? cards.map((c) => <View key={c.label} style={{ width: '48%', backgroundColor: colors.surface, borderWidth: 1, borderColor: colors.border, borderRadius: radius.card, padding: space[4] }}>
            <Text style={{ color: colors.textSecondary, fontSize: font.xs, fontWeight: '600' }}>{c.label}</Text>
            <Text style={{ color: colors.text, fontSize: font.xxl, fontWeight: '700', marginTop: space[3], fontVariant: ['tabular-nums'] }}>{c.value}</Text>
            <Text style={{ color: colors.textMuted, fontSize: 11, marginTop: 4 }}>{c.hint}</Text>
          </View>) : Array.from({ length: 4 }, (_, i) => <View key={i} accessibilityElementsHidden style={{ width: '48%', height: 110, borderRadius: radius.card, backgroundColor: colors.subtle }} />)}
        </View>}
  </View>;
}
