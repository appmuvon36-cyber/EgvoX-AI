import { Stack } from 'expo-router';
import { StatusBar } from 'expo-status-bar';
import { SafeAreaProvider } from 'react-native-safe-area-context';
import { AuthProvider } from '../src/auth';
import { colors } from '../src/theme';

export default function RootLayout() {
  return <SafeAreaProvider><AuthProvider><StatusBar style="dark" />
    <Stack screenOptions={{ headerTintColor: colors.brand, headerStyle: { backgroundColor: colors.surface }, contentStyle: { backgroundColor: colors.canvas } }}>
      <Stack.Screen name="index" options={{ headerShown: false }} />
      <Stack.Screen name="login" options={{ headerShown: false }} />
      <Stack.Screen name="register" options={{ title: 'Register' }} />
      <Stack.Screen name="(tabs)" options={{ headerShown: false }} />
    </Stack>
  </AuthProvider></SafeAreaProvider>;
}
