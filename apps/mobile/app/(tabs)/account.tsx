import { router } from 'expo-router';
import { Linking } from 'react-native';
import { useAuth } from '../../src/auth';
import { useI18n } from '../../src/i18n';
import { useProfile } from '../../src/profile';
import { Body, Button, Card, H2, Notice, Screen } from '../../src/ui';

export default function Account() {
  const { signOut } = useAuth(); const { profile, error } = useProfile(); const { t, locale, setLocale, webUrl } = useI18n();
  const freelancer = !!profile?.personas.includes('freelancer'); const vendor = !!profile?.vendorOrgId;
  return <Screen title={t('Account', 'Akun')} subtitle={profile?.me?.display_name || undefined}>
    <Notice error={error} />
    <Card><H2>{t('Roles', 'Peran')}</H2><Body>{profile?.roles.join(', ') || '—'}</Body></Card>
    <Card><H2>{t('Language', 'Bahasa')}</H2><Body muted>{locale === 'id' ? 'Bahasa Indonesia' : 'English'}</Body>
      <Button variant="secondary" label={locale === 'id' ? 'Switch to English' : 'Ganti ke Bahasa Indonesia'} onPress={() => setLocale(locale === 'id' ? 'en' : 'id')} /></Card>
    {freelancer ? <Card><H2>Freelancer</H2>
      <Button variant="secondary" label={t('My services', 'Layanan saya')} onPress={() => router.push('/services' as never)} />
      <Button variant="secondary" label={t('My applications', 'Pengajuan saya')} onPress={() => router.push('/applications' as never)} />
      <Button variant="secondary" label={t('Screening & conflict declarations', 'Screening & deklarasi konflik')} onPress={() => router.push('/screening' as never)} />
      <Button variant="secondary" label={t('Annotation tasks', 'Tugas anotasi')} onPress={() => router.push('/annotation' as never)} />
      <Button variant="secondary" label={t('Rights & deliveries', 'Hak & pengiriman')} onPress={() => router.push('/delivery' as never)} />
      <Button variant="secondary" label={t('Privacy & my data', 'Privasi & data saya')} onPress={() => router.push('/privacy' as never)} />
      <Button variant="secondary" label={t('Enterprise requests', 'Permintaan enterprise')} onPress={() => router.push('/enterprise' as never)} />
      <Button variant="secondary" label={t('Official Project invitations', 'Undangan Official Project')} onPress={() => router.push('/allocations' as never)} />
      <Button variant="secondary" label={t('Earnings & payouts', 'Pendapatan & payout')} onPress={() => router.push('/earnings' as never)} /></Card> : null}
    {vendor ? <Card><H2>Vendor</H2><Button variant="secondary" label={t('Recruitment Balance & billing', 'Recruitment Balance & penagihan')} onPress={() => router.push('/billing' as never)} /></Card> : null}
    <Card><H2>{t('Notifications', 'Notifikasi')}</H2><Button variant="secondary" label={t('Open notifications', 'Buka notifikasi')} onPress={() => router.push('/notifications' as never)} /></Card>
    <Card><H2>Web PWA</H2><Body muted>{t('Profile, verification/KYB, MFA, project and offer authoring are managed in the Web PWA.', 'Profil, verifikasi/KYB, MFA, serta penyusunan proyek dan penawaran dikelola di Web PWA.')}</Body>
      <Button variant="secondary" label={t('Open account settings', 'Buka pengaturan akun')} onPress={() => void Linking.openURL(webUrl('/account/profile'))} /></Card>
    <Button variant="accent" label={t('Sign out', 'Keluar')} onPress={async () => { await signOut(); router.replace('/login'); }} />
  </Screen>;
}
