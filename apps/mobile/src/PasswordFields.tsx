// Native port of the Web PWA password inputs (apps/web/marketplace/AuthViews.tsx: PasswordInput, NewPasswordFields).
// Same shared policy (packages/security/password-policy.ts) as the browser and the auth BFF, same checklist and messages.
// Documented platform deviation: the Web Eye/EyeOff icon is a text toggle ("Show"/"Hide") because the app ships no icon library.
import { useState } from 'react';
import { Pressable, Text, TextInput, View } from 'react-native';
import { passwordIssues, passwordIssueText, PASSWORD_MAX, type PasswordIssue } from '../../../packages/security/password-policy';
import { useI18n } from './i18n';
import { colors, font, radius, space } from './theme';

export function PasswordField({ label, value, onChangeText, autoComplete }: { label: string; value: string; onChangeText: (v: string) => void; autoComplete?: 'password' | 'new-password' }) {
  const { t } = useI18n(); const [show, setShow] = useState(false);
  return <View style={{ marginBottom: space[3] }}>
    <Text style={{ fontSize: font.xs, fontWeight: '600', color: colors.text, marginBottom: 4 }}>{label}</Text>
    <View style={{ flexDirection: 'row', alignItems: 'center', borderWidth: 1, borderColor: colors.border, borderRadius: radius.control, backgroundColor: colors.canvas }}>
      <TextInput value={value} onChangeText={(v) => onChangeText(v.slice(0, PASSWORD_MAX))} secureTextEntry={!show} autoCapitalize="none" autoCorrect={false}
        autoComplete={autoComplete} textContentType={autoComplete === 'new-password' ? 'newPassword' : 'password'} maxLength={PASSWORD_MAX}
        placeholderTextColor={colors.textMuted} style={{ flex: 1, padding: space[3], color: colors.text, fontSize: font.sm }} />
      <Pressable onPress={() => setShow(!show)} accessibilityRole="button" accessibilityState={{ checked: show }}
        accessibilityLabel={show ? t('Hide password', 'Sembunyikan kata sandi') : t('Show password', 'Tampilkan kata sandi')} style={{ paddingHorizontal: space[3], minHeight: 44, justifyContent: 'center' }}>
        <Text style={{ color: colors.brand, fontWeight: '600', fontSize: font.xs }}>{show ? t('Hide', 'Sembunyikan') : t('Show', 'Tampilkan')}</Text>
      </Pressable>
    </View>
  </View>;
}

const CHECKS: PasswordIssue[] = ['length', 'variety', 'pattern', 'common', 'personal'];

/** Returns the first problem with a new password and its confirmation, or '' when both are acceptable. */
export function newPasswordError(password: string, confirm: string, id: boolean, ctx: { email?: string; name?: string } = {}): string {
  const issues = passwordIssues(password, ctx);
  if (issues.length) return passwordIssueText(issues[0], id);
  if (password !== confirm) return id ? 'Konfirmasi kata sandi tidak sama.' : 'Passwords do not match.';
  return '';
}

export function NewPasswordFields({ password, setPassword, confirm, setConfirm, email, name }: { password: string; setPassword: (v: string) => void; confirm: string; setConfirm: (v: string) => void; email?: string; name?: string }) {
  const { t, locale } = useI18n(); const id = locale === 'id';
  const issues = passwordIssues(password, { email, name });
  return <View>
    <PasswordField label={t('Password', 'Kata sandi')} value={password} onChangeText={setPassword} autoComplete="new-password" />
    {password ? <View accessibilityLabel={t('Password requirements', 'Syarat kata sandi')} style={{ marginTop: -space[2], marginBottom: space[3] }}>
      {CHECKS.map((c) => { const ok = !issues.includes(c) && !(c === 'length' && issues.includes('too_long'));
        return <Text key={c} style={{ fontSize: 11, color: ok ? colors.success.fg : colors.textMuted }}>{ok ? '✓ ' : '• '}{passwordIssueText(c, id)}</Text>; })}
    </View> : null}
    <PasswordField label={t('Confirm password', 'Konfirmasi kata sandi')} value={confirm} onChangeText={setConfirm} autoComplete="new-password" />
    {confirm && confirm !== password ? <Text accessibilityRole="alert" style={{ marginTop: -space[2], marginBottom: space[3], fontSize: 11, color: colors.danger.fg }}>{t('Passwords do not match.', 'Konfirmasi kata sandi tidak sama.')}</Text> : null}
  </View>;
}
