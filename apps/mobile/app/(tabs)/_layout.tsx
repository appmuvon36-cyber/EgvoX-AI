import { Redirect, Tabs } from 'expo-router';
import { useAuth } from '../../src/auth';
import { colors } from '../../src/theme';

export default function TabsLayout() {
  const { ready, session } = useAuth();
  if (ready && !session) return <Redirect href="/login" />;
  return <Tabs screenOptions={{ headerShown: false, tabBarActiveTintColor: colors.brand, tabBarInactiveTintColor: colors.textMuted, tabBarStyle: { backgroundColor: colors.surface, borderTopColor: colors.border } }}>
    <Tabs.Screen name="index" options={{ title: 'Beranda' }} />
    <Tabs.Screen name="catalog" options={{ title: 'Katalog' }} />
    <Tabs.Screen name="offers" options={{ title: 'Penawaran' }} />
    <Tabs.Screen name="work" options={{ title: 'Work Order' }} />
    <Tabs.Screen name="account" options={{ title: 'Akun' }} />
  </Tabs>;
}
