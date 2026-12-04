import { useState } from 'react';
import { Link, router } from 'expo-router';
import { Text, View } from 'react-native';
import { useAuth } from '../src/auth';
import { useI18n } from '../src/i18n';
import { Body, Button, Card, Field, Notice, Screen } from '../src/ui';
import { colors } from '../src/theme';
import { PlatformStats } from '../src/PlatformStats';
import { PasswordField } from '../src/PasswordFields';

export default function Login() {
  const { signIn } = useAuth(); const { t, locale, setLocale } = useI18n();
  const [email, setEmail] = useState(''); const [password, setPassword] = useState(''); const [error, setError] = useState(''); const [busy, setBusy] = useState(false);
  const submit = async () => { setBusy(true); setError(''); try { await signIn(email.trim(), password); router.replace('/(tabs)'); } catch (e) { setError(e instanceof Error ? e.message : t('Sign in failed', 'Gagal masuk')); } finally { setBusy(false); } };
  return <Screen title={t('Sign in to EgvoX', 'Masuk ke EgvoX')} subtitle={t('Marketplace & managed data operations — egocentric video, annotation and QA.', 'Marketplace & operasi data terkelola — video egosentris, anotasi, dan QA.')}>
    <Card><Notice error={error} />
      <Field label="Email" value={email} onChangeText={setEmail} autoCapitalize="none" keyboardType="email-address" autoComplete="email" />
      <PasswordField label={t('Password', 'Kata sandi')} value={password} onChangeText={setPassword} autoComplete="password" />
      <Button label={busy ? t('Signing in…', 'Sedang masuk…') : t('Sign in', 'Masuk')} onPress={submit} disabled={busy || !email || !password} />
      <Body muted>{t('Accounts with platform roles must use the Web control plane with MFA.', 'Akun dengan peran platform harus memakai control plane Web dengan MFA.')}</Body>
    </Card>
    <PlatformStats />
    <Link href="/register"><Text style={{ color: colors.brand, fontWeight: '600' }}>{t('Create an account →', 'Buat akun →')}</Text></Link>
    <View style={{ marginTop: 16 }}><Button variant="secondary" label={locale === 'id' ? 'English' : 'Bahasa Indonesia'} onPress={() => setLocale(locale === 'id' ? 'en' : 'id')} /></View>
  </Screen>;
}
