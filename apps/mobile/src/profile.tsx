// Current user + persona roles from FastAPI (/me, /me/roles). Persona decides native tab content.
import { useEffect, useState } from 'react';
import { useApi } from './api';
import { useAuth } from './auth';
import { setUserTimezone } from './i18n';

export type Persona = 'freelancer' | 'vendor' | 'enterprise';
export type Profile = { me: { id: string; display_name: string | null; locale: string; timezone: string } | null; roles: string[]; personas: Persona[]; vendorOrgId: string | null };

export function useProfile() {
  const api = useApi();
  const { session } = useAuth();
  const [profile, setProfile] = useState<Profile | null>(null);
  const [error, setError] = useState('');
  useEffect(() => {
    if (!session) return;
    let active = true;
    (async () => {
      try {
        const [meResponse, roles, orgs] = await Promise.all([
          api<{ user_id: string; profile: { id: string; display_name: string | null; locale: string; timezone: string } }>('/me'),
          api<{ items: { id: string }[] }>('/me/roles'),
          api<{ items: { id: string; kind: string }[] }>('/organizations').catch(() => ({ items: [] })),
        ]);
        const me = { id: meResponse.profile.id, display_name: meResponse.profile.display_name, locale: meResponse.profile.locale, timezone: meResponse.profile.timezone };
        setUserTimezone(me.timezone);
        const ids = roles.items.map((r) => r.id);
        const personas: Persona[] = [];
        if (ids.some((r) => r.startsWith('freelancer_'))) personas.push('freelancer');
        if (ids.some((r) => r.startsWith('vendor_'))) personas.push('vendor');
        if (ids.some((r) => r.startsWith('enterprise_'))) personas.push('enterprise');
        const vendor = orgs.items.find((o) => o.kind === 'vendor');
        if (vendor) await api('/organizations/' + vendor.id + '/context', { method: 'POST', body: {} }).catch(() => undefined);
        if (active) setProfile({ me, roles: ids, personas, vendorOrgId: vendor?.id || null });
      } catch (e) {
        if (active) setError(e instanceof Error ? e.message : 'Unable to load profile');
      }
    })();
    return () => { active = false; };
  }, [api, session]);
  return { profile, error };
}
