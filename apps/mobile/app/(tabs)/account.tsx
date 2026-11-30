import { router } from 'expo-router';
import { Linking } from 'react-native';
import { useAuth } from '../../src/auth';
import { config } from '../../src/config';
import { useProfile } from '../../src/profile';
import { Body, Button, Card, H2, Notice, Screen } from '../../src/ui';

export default function Account() {
  const { signOut } = useAuth(); const { profile, error } = useProfile();
  const freelancer = !!profile?.personas.includes('freelancer'); const vendor = !!profile?.vendorOrgId;
  return <Screen title="Account" subtitle={profile?.me?.display_name || undefined}>
    <Notice error={error} />
    <Card><H2>Roles</H2><Body>{profile?.roles.join(', ') || '—'}</Body></Card>
    {freelancer ? <Card><H2>Freelancer</H2><Button variant="secondary" label="My applications" onPress={() => router.push('/applications' as never)} /><Button variant="secondary" label="Screening & conflict declarations" onPress={() => router.push('/screening' as never)} /><Button variant="secondary" label="Earnings & payouts" onPress={() => router.push('/earnings' as never)} /></Card> : null}
    {vendor ? <Card><H2>Vendor</H2><Button variant="secondary" label="Recruitment Balance & billing" onPress={() => router.push('/billing' as never)} /></Card> : null}
    <Card><H2>Notifications</H2><Button variant="secondary" label="Open notifications" onPress={() => router.push('/notifications' as never)} /></Card>
    <Card><H2>Web PWA</H2><Body muted>Profile, verification/KYB, MFA, project and offer authoring are managed in the Web PWA.</Body>
      <Button variant="secondary" label="Open account settings" onPress={() => void Linking.openURL(config.webUrl + '/account/profile')} /></Card>
    <Button variant="accent" label="Sign out" onPress={async () => { await signOut(); router.replace('/login'); }} />
  </Screen>;
}
