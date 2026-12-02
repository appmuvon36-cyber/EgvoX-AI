// Phase 18 native push: asks for permission only when the user enables it, obtains the Expo push token for this install and
// registers it with FastAPI for the signed-in user. The token is remembered locally so sign-out can revoke it.
import { Platform } from 'react-native';
import Constants from 'expo-constants';
import * as Device from 'expo-device';
import * as Notifications from 'expo-notifications';
import * as SecureStore from 'expo-secure-store';

export const PUSH_TOKEN_KEY = 'egvox.push.token.v1';

Notifications.setNotificationHandler({
  handleNotification: async () => ({ shouldShowBanner: true, shouldShowList: true, shouldPlaySound: true, shouldSetBadge: false }),
});

export type PushResult = { token: string } | { error: 'not_device' | 'denied' | 'not_configured' | 'unavailable' };

function projectId(): string | undefined {
  const extra = Constants.expoConfig?.extra as { eas?: { projectId?: string } } | undefined;
  return extra?.eas?.projectId || (Constants as unknown as { easConfig?: { projectId?: string } }).easConfig?.projectId;
}

export async function obtainPushToken(): Promise<PushResult> {
  if (!Device.isDevice) return { error: 'not_device' };
  const id = projectId();
  if (!id) return { error: 'not_configured' };
  if (Platform.OS === 'android') {
    await Notifications.setNotificationChannelAsync('default', { name: 'EgvoX', importance: Notifications.AndroidImportance.HIGH });
  }
  let status = (await Notifications.getPermissionsAsync()).status;
  if (status !== 'granted') status = (await Notifications.requestPermissionsAsync()).status;
  if (status !== 'granted') return { error: 'denied' };
  try {
    const token = (await Notifications.getExpoPushTokenAsync({ projectId: id })).data;
    return { token };
  } catch {
    return { error: 'unavailable' };
  }
}

export async function rememberedPushToken(): Promise<string | null> { return SecureStore.getItemAsync(PUSH_TOKEN_KEY); }
export async function rememberPushToken(token: string | null): Promise<void> {
  if (token) await SecureStore.setItemAsync(PUSH_TOKEN_KEY, token); else await SecureStore.deleteItemAsync(PUSH_TOKEN_KEY);
}
