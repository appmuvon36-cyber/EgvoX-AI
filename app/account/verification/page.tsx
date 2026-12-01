'use client';
import React,{useEffect,useState} from 'react';
import {egvoxApi} from '@/lib/egvox-api';
import {useAppState} from '@/lib/hooks/useAppState';
import {statusLabel} from '@/packages/i18n/status-labels';
import type {VerificationCaseDTO,VerificationDocumentDTO} from '@/packages/api-contracts';
type Case=VerificationCaseDTO;
type Document=VerificationDocumentDTO;
export default function VerificationPage(){
 const {locale}=useAppState();const isId=locale==='id';
 const [items,setItems]=useState<Case[]>([]);const [documents,setDocuments]=useState<Document[]>([]);
 const [file,setFile]=useState<File|null>(null);const [caseId,setCaseId]=useState('');
 const [error,setError]=useState('');const [done,setDone]=useState('');
 useEffect(()=>{let active=true;egvoxApi<{items:Case[]}>('/verification/status').then(r=>{if(active)setItems(r.items);}).catch(e=>{if(active)setError(e.message);});return()=>{active=false;};},[]);
 const loadDocuments=async(id:string)=>{setCaseId(id);setError('');try{const r=await egvoxApi<{items:Document[]}>('/verification/'+id+'/documents');setDocuments(r.items);}catch(e){setError(e instanceof Error?e.message:(isId?'Tidak dapat memuat dokumen':'Unable to load documents'));}};
 const download=async(doc:Document)=>{try{const r=await egvoxApi<{url:string}>('/verification/'+caseId+'/documents/'+doc.id+'/download');window.location.assign(r.url);}catch(e){setError(e instanceof Error?e.message:(isId?'Unduhan gagal':'Download failed'));}};
 const upload=async(e:React.FormEvent)=>{e.preventDefault();if(!file||!caseId)return;setError('');setDone('');try{const form=new FormData();form.append('file',file);await egvoxApi('/verification/'+caseId+'/documents',{method:'POST',body:form});setDone((isId?'Dokumen diunggah ke penyimpanan verifikasi privat.':'Document uploaded to private verification storage.'));setFile(null);await loadDocuments(caseId);}catch(e){setError(e instanceof Error?e.message:(isId?'Unggah gagal':'Upload failed'));}};
 return <main className="mx-auto max-w-2xl space-y-5 px-4 py-10"><h1 className="text-2xl font-bold">{isId?'Verifikasi':'Verification'}</h1>
 <div className="rounded-2xl border p-5"><h2 className="font-semibold">{isId?'Status pengajuan':'Submission status'}</h2><div className="mt-3 space-y-2">{items.map(c=><div key={c.id} className="rounded-lg bg-[var(--egvox-bg-subtle)] p-3 text-sm"><p>{c.case_type} · <strong>{statusLabel(c.status,locale)}</strong></p><p className="text-xs text-[var(--egvox-text-muted)]">{c.id}</p>{c.review_reason&&<p className="text-xs">{c.review_reason}</p>}<button onClick={()=>loadDocuments(c.id)} className="mt-2 text-xs font-semibold text-[#027F86]">{isId?'Lihat dokumen':'View documents'}</button></div>)}</div></div>
 <form onSubmit={upload} className="space-y-3 rounded-2xl border p-5"><h2 className="font-semibold">{isId?'Unggah dokumen verifikasi':'Upload verification document'}</h2><select required value={caseId} onChange={e=>{setCaseId(e.target.value);setDocuments([]);}} className="w-full rounded-lg border p-3"><option value="">{isId?'Pilih kasus verifikasi':'Select verification case'}</option>{items.map(c=><option key={c.id} value={c.id}>{c.case_type} · {c.status}</option>)}</select><input required type="file" accept=".pdf,.png,.jpg,.jpeg,application/pdf,image/png,image/jpeg" onChange={e=>setFile(e.target.files?.[0]||null)} className="block w-full text-sm"/><p className="text-xs text-[var(--egvox-text-muted)]">{isId?'PDF, JPEG, atau PNG · maksimal 10 MB · penyimpanan privat':'PDF, JPEG or PNG · maximum 10 MB · private storage'}</p><button disabled={!file||!caseId} className="h-10 rounded-lg bg-[#027F86] px-4 text-sm font-semibold text-white">{isId?'Unggah dokumen':'Upload document'}</button>{error&&<p role="alert" className="text-sm text-red-600">{error}</p>}{done&&<p role="status" className="text-sm text-emerald-700">{done}</p>}</form>
 {documents.length>0&&<section className="rounded-2xl border p-5"><h2 className="font-semibold">{isId?'Dokumen privat':'Private documents'}</h2>{documents.map(d=><div key={d.id} className="flex items-center justify-between gap-3 border-t py-3 text-sm"><span className="min-w-0 truncate">{d.original_filename} · {(d.size_bytes/1024).toFixed(0)} KB</span><button onClick={()=>download(d)} className="shrink-0 text-xs font-semibold text-[#027F86]">{isId?'Unduh':'Download'}</button></div>)}</section>}
 </main>;
}
