// Shared password policy for sign-up and password reset. The same rules run in the browser (instant feedback) and in the
// auth BFF (app/api/auth/[action]/route.ts), so a client that skips the form cannot set a weaker password.
// Rules: 12–256 characters; at least three of lowercase, uppercase, digit and symbol; no long runs of one character or
// simple sequences; not a well-known password; does not contain the email name or a name part (4+ characters).
export const PASSWORD_MIN = 12;
export const PASSWORD_MAX = 256;

export type PasswordIssue = 'length' | 'too_long' | 'variety' | 'pattern' | 'common' | 'personal';

const COMMON = ['password', 'passw0rd', 'qwerty', 'letmein', 'welcome', 'iloveyou', 'egvox', 'abc123', '123456',
  'sayang', 'rahasia', 'katasandi', 'indonesia', 'monkey', 'dragon', 'football', 'baseball', 'sunshine', 'princess'];

export function passwordClasses(password: string) {
  return { lower: /[a-z]/.test(password), upper: /[A-Z]/.test(password), digit: /\d/.test(password), symbol: /[^A-Za-z0-9]/.test(password) };
}

function hasSequence(value: string): boolean {
  const s = value.toLowerCase();
  let up = 1; let down = 1;
  for (let i = 1; i < s.length; i++) {
    const d = s.charCodeAt(i) - s.charCodeAt(i - 1);
    up = d === 1 ? up + 1 : 1; down = d === -1 ? down + 1 : 1;
    if (up >= 5 || down >= 5) return true;
  }
  return /(.)\1{3,}/.test(s);
}

export function passwordIssues(password: string, context: { email?: string; name?: string } = {}): PasswordIssue[] {
  const issues: PasswordIssue[] = [];
  if (password.length < PASSWORD_MIN) issues.push('length');
  if (password.length > PASSWORD_MAX) issues.push('too_long');
  if (Object.values(passwordClasses(password)).filter(Boolean).length < 3) issues.push('variety');
  if (hasSequence(password)) issues.push('pattern');
  const lower = password.toLowerCase();
  const folded = lower.replace(/[@4]/g, 'a').replace(/3/g, 'e').replace(/[1!]/g, 'i').replace(/0/g, 'o').replace(/\$/g, 's');
  if (COMMON.some((w) => lower.includes(w) || folded.includes(w))) issues.push('common');
  const local = (context.email || '').split('@')[0]?.toLowerCase() || '';
  const parts = [local, ...local.split(/[._+-]/), ...(context.name || '').toLowerCase().split(/\s+/)].filter((p) => p.length >= 4);
  if (parts.some((p) => lower.includes(p))) issues.push('personal');
  return issues;
}

export function passwordIssueText(issue: PasswordIssue, id: boolean): string {
  const t: Record<PasswordIssue, [string, string]> = {
    length: [`At least ${PASSWORD_MIN} characters`, `Minimal ${PASSWORD_MIN} karakter`],
    too_long: [`At most ${PASSWORD_MAX} characters`, `Maksimal ${PASSWORD_MAX} karakter`],
    variety: ['Three of: lowercase, uppercase, number, symbol', 'Tiga dari: huruf kecil, huruf besar, angka, simbol'],
    pattern: ['No repeated characters or simple sequences (aaaa, 12345, abcde)', 'Tanpa karakter berulang atau urutan sederhana (aaaa, 12345, abcde)'],
    common: ['Not a common or easily guessed password', 'Bukan kata sandi umum atau mudah ditebak'],
    personal: ['Does not contain your name or email', 'Tidak memuat nama atau email Anda'],
  };
  return t[issue][id ? 1 : 0];
}

// RFC 5321-length-bounded, conservative address shape check (Supabase Auth performs the authoritative validation).
const EMAIL = /^[A-Za-z0-9.!#$%&'*+/=?^_`{|}~-]{1,64}@[A-Za-z0-9](?:[A-Za-z0-9-]{0,61}[A-Za-z0-9])?(?:\.[A-Za-z0-9](?:[A-Za-z0-9-]{0,61}[A-Za-z0-9])?)+$/;
export function normalizeEmail(value: unknown): string | null {
  if (typeof value !== 'string') return null;
  const email = value.trim().toLowerCase();
  if (email.length < 3 || email.length > 254 || !EMAIL.test(email) || email.includes('..')) return null;
  return email;
}
