// Public runtime configuration. Missing values fail closed: the app shows a configuration error instead of calling
// an unknown backend. Only publishable values belong here (no service-role key, no secrets).
export const config = {
  apiUrl: (process.env.EXPO_PUBLIC_API_URL || '').replace(/\/$/, ''),
  supabaseUrl: (process.env.EXPO_PUBLIC_SUPABASE_URL || '').replace(/\/$/, ''),
  supabaseKey: process.env.EXPO_PUBLIC_SUPABASE_PUBLISHABLE_KEY || '',
  webUrl: (process.env.EXPO_PUBLIC_WEB_URL || 'https://app.egvox.ai').replace(/\/$/, ''),
};
export const configError = !config.apiUrl || !config.supabaseUrl || !config.supabaseKey
  ? 'EgvoX mobile is not configured: set EXPO_PUBLIC_API_URL, EXPO_PUBLIC_SUPABASE_URL and EXPO_PUBLIC_SUPABASE_PUBLISHABLE_KEY.'
  : null;
