// Native primitives mirroring the Web PWA card / button / pill / notice patterns and tokens.
import { statusLabel } from '../../../packages/i18n/status-labels';
import { useI18n } from './i18n';
import React from 'react';
import { ActivityIndicator, Pressable, RefreshControl, ScrollView, StyleSheet, Text, TextInput, TextInputProps, View } from 'react-native';
import { SafeAreaView } from 'react-native-safe-area-context';
import { colors, font, radius, space } from './theme';

export const Screen: React.FC<{ title?: string; subtitle?: string; children: React.ReactNode; refreshing?: boolean; onRefresh?: () => void }> = ({ title, subtitle, children, refreshing, onRefresh }) =>
  <SafeAreaView style={s.safe} edges={['top']}>
    <ScrollView contentContainerStyle={s.scroll} refreshControl={onRefresh ? <RefreshControl refreshing={!!refreshing} onRefresh={onRefresh} tintColor={colors.brand} /> : undefined}>
      {title ? <View style={{ marginBottom: space[4] }}><Text style={s.eyebrow}>EgvoX</Text><Text style={s.title}>{title}</Text>{subtitle ? <Text style={s.subtitle}>{subtitle}</Text> : null}</View> : null}
      {children}
    </ScrollView>
  </SafeAreaView>;

export const Card: React.FC<{ children: React.ReactNode; onPress?: () => void }> = ({ children, onPress }) =>
  onPress ? <Pressable onPress={onPress} style={({ pressed }) => [s.card, pressed && { backgroundColor: colors.subtle }]} accessibilityRole="button">{children}</Pressable> : <View style={s.card}>{children}</View>;

export const Button: React.FC<{ label: string; onPress: () => void; variant?: 'primary' | 'secondary' | 'accent'; disabled?: boolean }> = ({ label, onPress, variant = 'primary', disabled }) =>
  <Pressable accessibilityRole="button" disabled={disabled} onPress={onPress}
    style={({ pressed }) => [s.button, variant === 'secondary' ? s.buttonSecondary : { backgroundColor: variant === 'accent' ? colors.accent : colors.brand }, (pressed || disabled) && { opacity: 0.7 }]}>
    <Text style={[s.buttonText, variant === 'secondary' && { color: colors.text }]}>{label}</Text>
  </Pressable>;

export const Pill: React.FC<{ value: string }> = ({ value }) => { const { locale } = useI18n(); return <View style={s.pill}><Text style={s.pillText}>{statusLabel(value, locale)}</Text></View>; };
export const H2: React.FC<{ children: React.ReactNode }> = ({ children }) => <Text style={s.h2}>{children}</Text>;
export const Body: React.FC<{ children: React.ReactNode; muted?: boolean }> = ({ children, muted }) => <Text style={[s.body, muted && { color: colors.textMuted, fontSize: font.xs }]}>{children}</Text>;
export const Field: React.FC<TextInputProps & { label: string }> = ({ label, style, ...props }) =>
  <View style={{ marginBottom: space[3] }}><Text style={s.label}>{label}</Text><TextInput placeholderTextColor={colors.textMuted} style={[s.input, style]} {...props} /></View>;

export const Notice: React.FC<{ error?: string; notice?: string }> = ({ error, notice }) => <>
  {error ? <View accessibilityRole="alert" style={[s.notice, { backgroundColor: colors.danger.bg, borderColor: colors.danger.border }]}><Text style={{ color: colors.danger.fg }}>{error}</Text></View> : null}
  {notice ? <View style={[s.notice, { backgroundColor: colors.success.bg, borderColor: colors.success.border }]}><Text style={{ color: colors.success.fg }}>{notice}</Text></View> : null}
</>;
export const Loading: React.FC = () => <View style={{ padding: space[6] }}><ActivityIndicator color={colors.brand} /></View>;
export const Empty: React.FC<{ text: string }> = ({ text }) => <View style={[s.card, { borderStyle: 'dashed' }]}><Text style={s.body}>{text}</Text></View>;

// API minor units: USD cents and IDR sen (x100). IDR is always whole rupiah, so it is shown and entered without decimals.
export function formatMinor(amount: number | null | undefined, currency: string): string {
  if (amount === null || amount === undefined) return '—';
  const whole = currency === 'IDR';
  return `${currency} ${(amount / 100).toLocaleString(whole ? 'id-ID' : 'en-US', { minimumFractionDigits: whole ? 0 : 2, maximumFractionDigits: whole ? 0 : 2 })}`;
}

/** Major-unit string to integer minor units, or null when invalid (IDR: whole rupiah only). */
export function toMinor(value: string, currency: string): number | null {
  const cleaned = value.trim().replace(/[ ,_]/g, '');
  if (!/^\d+(\.\d+)?$/.test(cleaned)) return null;
  const [whole, fraction = ''] = cleaned.split('.');
  if (fraction.length > (currency === 'IDR' ? 0 : 2)) return null;
  const minor = Number(whole) * 100 + Number((fraction + '00').slice(0, 2));
  return Number.isSafeInteger(minor) ? minor : null;
}

const s = StyleSheet.create({
  safe: { flex: 1, backgroundColor: colors.canvas },
  scroll: { padding: space[4], paddingBottom: space[6] * 3 },
  eyebrow: { color: colors.brand, fontSize: font.xs, fontWeight: '700', letterSpacing: 1, textTransform: 'uppercase' },
  title: { color: colors.text, fontSize: font.xxl, fontWeight: '700', marginTop: 2 },
  subtitle: { color: colors.textSecondary, fontSize: font.sm, marginTop: 4 },
  card: { backgroundColor: colors.surface, borderColor: colors.border, borderWidth: 1, borderRadius: radius.card, padding: space[4], marginBottom: space[3] },
  button: { borderRadius: radius.control, paddingVertical: space[3], paddingHorizontal: space[4], alignItems: 'center', marginTop: space[2], minHeight: 44, justifyContent: 'center' },
  buttonSecondary: { backgroundColor: colors.surface, borderWidth: 1, borderColor: colors.border },
  buttonText: { color: '#FFFFFF', fontWeight: '600', fontSize: font.sm },
  pill: { alignSelf: 'flex-start', backgroundColor: colors.subtle, borderRadius: radius.pill, paddingHorizontal: 10, paddingVertical: 4 },
  pillText: { fontSize: 11, fontWeight: '600', color: colors.text },
  h2: { fontSize: font.base, fontWeight: '700', color: colors.text, marginBottom: space[2] },
  body: { fontSize: font.sm, color: colors.textSecondary, lineHeight: 20 },
  label: { fontSize: font.xs, fontWeight: '600', color: colors.text, marginBottom: 4 },
  input: { borderWidth: 1, borderColor: colors.border, borderRadius: radius.control, padding: space[3], backgroundColor: colors.canvas, color: colors.text, fontSize: font.sm },
  notice: { borderWidth: 1, borderRadius: radius.control, padding: space[3], marginBottom: space[3] },
});
