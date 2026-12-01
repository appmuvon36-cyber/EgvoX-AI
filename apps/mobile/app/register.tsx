import { useState } from 'react';
import { router } from 'expo-router';
import { useAuth } from '../src/auth';
import { useI18n } from '../src/i18n';
import { Body, Button, Card, Field, Notice, Screen } from '../src/ui';

export default function Register() {
  const { signUp } = useAuth(); const { t, webUrl } = useI18n();
  const [name, setName] = useState(''); const [email, setEmail] = useState(''); const [password, setPassword] = useState('');
  const [error, setError] = useState(''); const [notice, setNotice] = useState('');
  const submit = async () => { setError(''); try { const r = await signUp(email.trim(), password, name.trim()); if (r === 'signed_in') router.replace('/(tabs)'); else setNotice(t('Check your email to verify the account, then sign in.', 'Periksa email Anda untuk verifikasi akun, lalu masuk.')); } catch (e) { setError(e instanceof Error ? e.message : t('Registration failed', 'Pendaftaran gagal')); } };
  return <Screen title={t('Create account', 'Buat akun')}><Card><Notice error={error} notice={notice} />
    <Field label={t('Full name', 'Nama lengkap')} value={name} onChangeText={setName} />
    <Field label="Email" value={email} onChangeText={setEmail} autoCapitalize="none" keyboardType="email-address" />
    <Field label={t('Password (min. 12 characters)', 'Kata sandi (min. 12 karakter)')} value={password} onChangeText={setPassword} secureTextEntry />
    <Button label={t('Register', 'Daftar')} onPress={submit} disabled={!name || !email || password.length < 12} />
    <Body muted>{t('Persona onboarding (freelancer roles, Vendor organization and KYB) is completed in the Web PWA: ', 'Onboarding persona (peran freelancer, organisasi Vendor, dan KYB) diselesaikan di Web PWA: ') + webUrl('/onboarding')}</Body>
  </Card></Screen>;
}
