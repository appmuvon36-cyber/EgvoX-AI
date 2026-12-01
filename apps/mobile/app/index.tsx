import { Redirect } from 'expo-router';
import { useAuth } from '../src/auth';
import { configError } from '../src/config';
import { useI18n } from '../src/i18n';
import { Body, Loading, Notice, Screen } from '../src/ui';

export default function Index() {
  const { ready, session } = useAuth(); const { t } = useI18n();
  if (configError) return <Screen title={t('Configuration required', 'Konfigurasi diperlukan')}><Notice error={t(configError, 'EgvoX mobile belum dikonfigurasi: atur EXPO_PUBLIC_API_URL, EXPO_PUBLIC_SUPABASE_URL, dan EXPO_PUBLIC_SUPABASE_PUBLISHABLE_KEY.')} />
    <Body>{t('No demo data is shown when the app is not connected to the EgvoX API.', 'Tidak ada data contoh yang ditampilkan saat aplikasi tidak terhubung ke API EgvoX.')}</Body></Screen>;
  if (!ready) return <Loading />;
  return <Redirect href={session ? '/(tabs)' : '/login'} />;
}
