import { useState } from 'react';
import { Link, router } from 'expo-router';
import { Text } from 'react-native';
import { useAuth } from '../src/auth';
import { Body, Button, Card, Field, Notice, Screen } from '../src/ui';
import { colors } from '../src/theme';

export default function Login() {
  const { signIn } = useAuth();
  const [email, setEmail] = useState(''); const [password, setPassword] = useState(''); const [error, setError] = useState(''); const [busy, setBusy] = useState(false);
  const submit = async () => { setBusy(true); setError(''); try { await signIn(email.trim(), password); router.replace('/(tabs)'); } catch (e) { setError(e instanceof Error ? e.message : 'Sign in failed'); } finally { setBusy(false); } };
  return <Screen title="Masuk ke EgvoX" subtitle="Marketplace & managed data operations — egocentric video, annotation and QA.">
    <Card><Notice error={error} />
      <Field label="Email" value={email} onChangeText={setEmail} autoCapitalize="none" keyboardType="email-address" autoComplete="email" />
      <Field label="Password" value={password} onChangeText={setPassword} secureTextEntry autoComplete="password" />
      <Button label={busy ? 'Signing in…' : 'Sign in'} onPress={submit} disabled={busy || !email || !password} />
      <Body muted>Accounts with platform roles must use the Web control plane with MFA.</Body>
    </Card>
    <Link href="/register"><Text style={{ color: colors.brand, fontWeight: '600' }}>Create an account →</Text></Link>
  </Screen>;
}
