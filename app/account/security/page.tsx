'use client';
import React,{useState} from 'react';
import Link from 'next/link';
import {egvoxAuth} from '@/lib/egvox-api';
import {MfaSettingsPanel} from '@/apps/web/shared/MfaSettingsPanel';
import {useAppState} from '@/lib/hooks/useAppState';
export default function AccountSecurityPage(){
 const {locale}=useAppState();const id=locale==='id';const [error,setError]=useState('');
 const logout=async()=>{try{await egvoxAuth('signout');window.location.assign('/login');}catch(e){setError(e instanceof Error?e.message:(id?'Gagal keluar':'Sign out failed'));}};
 return <main className="mx-auto max-w-2xl space-y-5 px-4 py-10"><div><h1 className="text-2xl font-bold">{id?'Keamanan akun':'Account security'}</h1><p className="text-sm text-[var(--egvox-text-secondary)]">{id?'Kelola autentikator dan sesi Anda.':'Manage authenticator factors and session.'}</p></div>
 <MfaSettingsPanel/>
 <section className="rounded-2xl border border-[var(--egvox-border-default)] p-5"><h2 className="font-semibold">{id?'Sesi':'Session'}</h2><button onClick={logout} className="mt-3 h-10 rounded-lg border px-4 text-sm">{id?'Keluar dari semua sesi':'Sign out (global)'}</button></section>
 {error&&<p role="alert" className="text-sm text-red-600">{error}</p>}<nav className="flex gap-4 text-sm text-[#027F86]"><Link href="/account/profile">{id?'Profil':'Profile'}</Link><Link href="/account/organizations">{id?'Organisasi':'Organizations'}</Link><Link href="/account/verification">{id?'Verifikasi':'Verification'}</Link></nav></main>;
}
