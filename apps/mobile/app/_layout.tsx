import { useEffect } from 'react';
import { Stack, router } from 'expo-router';
import * as Notifications from 'expo-notifications';
import '../src/push';
import { StatusBar } from 'expo-status-bar';
import { SafeAreaProvider } from 'react-native-safe-area-context';
import { AuthProvider } from '../src/auth';
import { I18nProvider, useI18n } from '../src/i18n';
import { colors } from '../src/theme';

function Screens() {
  const { t } = useI18n();
  // Opening a push notification lands on the in-app notification list (system notifications only — no messaging).
  const response = Notifications.useLastNotificationResponse();
  useEffect(() => { if (response) router.push('/notifications'); }, [response]);
  return <Stack screenOptions={{ headerTintColor: colors.brand, headerStyle: { backgroundColor: colors.surface }, contentStyle: { backgroundColor: colors.canvas } }}>
      <Stack.Screen name="index" options={{ headerShown: false }} />
      <Stack.Screen name="login" options={{ headerShown: false }} />
      <Stack.Screen name="register" options={{ title: t('Register', 'Daftar') }} />
      <Stack.Screen name="(tabs)" options={{ headerShown: false }} />
    </Stack>;
}

export default function RootLayout() {
  return <SafeAreaProvider><I18nProvider><AuthProvider><StatusBar style="dark" /><Screens /></AuthProvider></I18nProvider></SafeAreaProvider>;
}
