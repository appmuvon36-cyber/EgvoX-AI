import { Redirect, Tabs } from 'expo-router';
import { useAuth } from '../../src/auth';
import { useI18n } from '../../src/i18n';
import { colors } from '../../src/theme';

export default function TabsLayout() {
  const { ready, session } = useAuth(); const { t } = useI18n();
  if (ready && !session) return <Redirect href="/login" />;
  return <Tabs screenOptions={{ headerShown: false, tabBarActiveTintColor: colors.brand, tabBarInactiveTintColor: colors.textMuted, tabBarStyle: { backgroundColor: colors.surface, borderTopColor: colors.border } }}>
    <Tabs.Screen name="index" options={{ title: t('Home', 'Beranda') }} />
    <Tabs.Screen name="catalog" options={{ title: t('Catalog', 'Katalog') }} />
    <Tabs.Screen name="offers" options={{ title: t('Offers', 'Penawaran') }} />
    <Tabs.Screen name="work" options={{ title: t('Work Orders', 'Work Order') }} />
    <Tabs.Screen name="account" options={{ title: t('Account', 'Akun') }} />
  </Tabs>;
}
