import { useCallback, useEffect, useState } from 'react';
import { Platform } from 'react-native';
import { Stack } from 'expo-router';
import * as Device from 'expo-device';
import { useApi } from '../src/api';
import { obtainPushToken, rememberPushToken, rememberedPushToken } from '../src/push';
import { Body, Button, Card, Empty, H2, Loading, Notice, Screen } from '../src/ui';
import { useI18n, formatDateTime } from '../src/i18n';

type Item = { id: string; title: string; body: string; read_at: string | null; created_at: string };

export default function Notifications() {
  const api = useApi(); const { t } = useI18n();
  const [items, setItems] = useState<Item[] | null>(null); const [error, setError] = useState('');
  const load = useCallback(async () => { try { setItems((await api<{ items: Item[] }>('/notifications')).items); } catch (e) { setError(e instanceof Error ? e.message : t('Unable to load notifications', 'Tidak dapat memuat notifikasi')); } }, [api, t]);
  useEffect(() => { void load(); }, [load]);
  const [pushToken, setPushToken] = useState<string | null>(null); const [pushNotice, setPushNotice] = useState('');
  useEffect(() => { void rememberedPushToken().then(setPushToken); }, []);
  const enablePush = async () => {
    setError(''); setPushNotice('');
    const r = await obtainPushToken();
    if ('error' in r) {
      setError(r.error === 'denied' ? t('Notification permission was denied. Enable it in system settings.', 'Izin notifikasi ditolak. Aktifkan di pengaturan sistem.')
        : r.error === 'not_device' ? t('Push notifications need a physical device.', 'Notifikasi push memerlukan perangkat fisik.')
        : r.error === 'not_configured' ? t('Push notifications are not configured for this build yet.', 'Notifikasi push belum dikonfigurasi untuk build ini.')
        : t('Push notifications are unavailable right now.', 'Notifikasi push sedang tidak tersedia.'));
      return;
    }
    try {
      await api('/me/push-tokens', { method: 'POST', body: { token: r.token, platform: Platform.OS === 'ios' ? 'ios' : 'android', device_name: Device.modelName || undefined } });
      await rememberPushToken(r.token); setPushToken(r.token); setPushNotice(t('Push notifications are on for this device.', 'Notifikasi push aktif untuk perangkat ini.'));
    } catch (e) { setError(e instanceof Error ? e.message : t('Could not enable push notifications', 'Tidak dapat mengaktifkan notifikasi push')); }
  };
  const disablePush = async () => {
    if (!pushToken) return;
    try { await api('/me/push-tokens/revoke', { method: 'POST', body: { token: pushToken } }); await rememberPushToken(null); setPushToken(null); setPushNotice(t('Push notifications are off for this device.', 'Notifikasi push nonaktif untuk perangkat ini.')); }
    catch (e) { setError(e instanceof Error ? e.message : t('Could not disable push notifications', 'Tidak dapat menonaktifkan notifikasi push')); }
  };
  return <Screen title={t('Notifications', 'Notifikasi')} subtitle={t('System notifications only — no messaging.', 'Hanya notifikasi sistem — tanpa pesan.')}><Stack.Screen options={{ title: t('Notifications', 'Notifikasi') }} /><Notice error={error} notice={pushNotice} />
    <Card><H2>{t('Push notifications', 'Notifikasi push')}</H2><Body muted>{t('Get system notifications about offers, Work Orders, QA and payments on this device.', 'Terima notifikasi sistem tentang penawaran, Work Order, QA, dan pembayaran di perangkat ini.')}</Body>
      {pushToken ? <Button variant="secondary" label={t('Turn off on this device', 'Matikan di perangkat ini')} onPress={() => void disablePush()} /> : <Button label={t('Turn on push notifications', 'Aktifkan notifikasi push')} onPress={() => void enablePush()} />}</Card>
    {!items ? <Loading /> : items.length === 0 ? <Empty text={t('No notifications yet.', 'Belum ada notifikasi.')} /> : items.map((n) => <Card key={n.id} onPress={n.read_at ? undefined : async () => { try { await api('/notifications/' + n.id + '/read', { method: 'POST', body: {} }); await load(); } catch { /* keep unread on failure */ } }}>
      <H2>{n.title}{n.read_at ? '' : ' •'}</H2><Body>{n.body}</Body><Body muted>{formatDateTime(n.created_at)}</Body></Card>)}
  </Screen>;
}
