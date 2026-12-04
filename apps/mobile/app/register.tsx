import { useState } from 'react';
import { router } from 'expo-router';
import { useAuth } from '../src/auth';
import { useI18n } from '../src/i18n';
import { Body, Button, Card, Field, Notice, Screen } from '../src/ui';
import { NewPasswordFields, newPasswordError } from '../src/PasswordFields';

export default function Register() {
  const { signUp } = useAuth(); const { t, webUrl, locale } = useI18n();
  const [name, setName] = useState(''); const [email, setEmail] = useState(''); const [password, setPassword] = useState(''); const [confirm, setConfirm] = useState(''); const [busy, setBusy] = useState(false);
  const [error, setError] = useState(''); const [notice, setNotice] = useState('');
  const submit = async () => { setError(''); setNotice('');
    if (name.trim().length < 2 || /[\u0000-\u001f\u007f<>{}]/.test(name)) { setError(t('Enter your full name (no < > { } characters).', 'Masukkan nama lengkap (tanpa karakter < > { }).')); return; }
    if (!/^[^\s@]{1,64}@[^\s@]+\.[^\s@]{2,}$/.test(email.trim())) { setError(t('Enter a valid email address.', 'Masukkan alamat email yang valid.')); return; }
    const pwErr = newPasswordError(password, confirm, locale === 'id', { email, name }); if (pwErr) { setError(pwErr); return; }
    setBusy(true); try { const r = await signUp(email.trim(), password, name.trim()); if (r === 'signed_in') router.replace('/(tabs)'); else setNotice(t('Check your email to verify the account, then sign in.', 'Periksa email Anda untuk verifikasi akun, lalu masuk.')); } catch (e) { setError(e instanceof Error ? e.message : t('Registration failed', 'Pendaftaran gagal')); } finally { setBusy(false); } };
  return <Screen title={t('Create account', 'Buat akun')}><Card><Notice error={error} notice={notice} />
    <Field label={t('Full name', 'Nama lengkap')} value={name} onChangeText={setName} maxLength={120} autoComplete="name" />
    <Field label="Email" value={email} onChangeText={setEmail} autoCapitalize="none" keyboardType="email-address" maxLength={254} autoComplete="email" />
    <NewPasswordFields password={password} setPassword={setPassword} confirm={confirm} setConfirm={setConfirm} email={email} name={name} />
    <Button label={busy ? t('Registering…', 'Mendaftar…') : t('Register', 'Daftar')} onPress={submit} disabled={busy || !name || !email || !password || !confirm} />
    <Body muted>{t('Persona onboarding (freelancer roles, Vendor organization and KYB) is completed in the Web PWA: ', 'Onboarding persona (peran freelancer, organisasi Vendor, dan KYB) diselesaikan di Web PWA: ') + webUrl('/workspace')}</Body>
  </Card></Screen>;
}
