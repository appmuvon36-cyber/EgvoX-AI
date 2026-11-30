import { useState } from 'react';
import { router } from 'expo-router';
import { useAuth } from '../src/auth';
import { config } from '../src/config';
import { Body, Button, Card, Field, Notice, Screen } from '../src/ui';

export default function Register() {
  const { signUp } = useAuth();
  const [name, setName] = useState(''); const [email, setEmail] = useState(''); const [password, setPassword] = useState('');
  const [error, setError] = useState(''); const [notice, setNotice] = useState('');
  const submit = async () => { setError(''); try { const r = await signUp(email.trim(), password, name.trim()); if (r === 'signed_in') router.replace('/(tabs)'); else setNotice('Check your email to verify the account, then sign in.'); } catch (e) { setError(e instanceof Error ? e.message : 'Registration failed'); } };
  return <Screen title="Create account"><Card><Notice error={error} notice={notice} />
    <Field label="Full name" value={name} onChangeText={setName} />
    <Field label="Email" value={email} onChangeText={setEmail} autoCapitalize="none" keyboardType="email-address" />
    <Field label="Password (min. 12 characters)" value={password} onChangeText={setPassword} secureTextEntry />
    <Button label="Register" onPress={submit} disabled={!name || !email || password.length < 12} />
    <Body muted>{`Persona onboarding (freelancer roles, Vendor organization and KYB) is completed in the Web PWA: ${config.webUrl}/onboarding`}</Body>
  </Card></Screen>;
}
