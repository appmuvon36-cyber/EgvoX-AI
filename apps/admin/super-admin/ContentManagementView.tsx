'use client';
import React, { useCallback, useEffect, useState } from 'react';
import { egvoxApi } from '@/lib/egvox-api';
import { useAppState } from '@/lib/hooks/useAppState';
import type { AdminContentDTO, EnterpriseInquiryDTO, PublicContentCreateRequest, PublicContentType, PublicContentUpdateRequest } from '@/packages/api-contracts';

type FormState = { content_type: PublicContentType; slug: string; locale: 'id'|'en'; title: string; summary: string; body: string; seo_title: string; seo_description: string; featured_image_url: string; sort_order: number };
const blank: FormState = { content_type:'landing_section',slug:'',locale:'id',title:'',summary:'',body:'',seo_title:'',seo_description:'',featured_image_url:'',sort_order:0 };
const input = 'w-full rounded-lg border border-[var(--egvox-border-default)] bg-[var(--egvox-bg-canvas)] px-3 py-2 text-sm';
const label = 'mb-1 block text-xs font-semibold text-[var(--egvox-text-secondary)]';

export const ContentManagementView: React.FC = () => {
 const {locale}=useAppState(); const isId=locale==='id';
 const [tab,setTab]=useState<'content'|'inquiries'>('content');
 const [items,setItems]=useState<AdminContentDTO[]>([]);
 const [leads,setLeads]=useState<EnterpriseInquiryDTO[]>([]);
 const [form,setForm]=useState<FormState>(blank);
 const [editing,setEditing]=useState<string|null>(null);
 const [schedule,setSchedule]=useState('');
 const [preview,setPreview]=useState(false);
 const [loading,setLoading]=useState(true);
 const [saving,setSaving]=useState(false);
 const [uploading,setUploading]=useState(false);
 const [error,setError]=useState('');
 const [notice,setNotice]=useState('');
 const load=useCallback(async()=>{
  setLoading(true);setError('');
  try{
   const content=await egvoxApi<{items:AdminContentDTO[]}>('/admin/content');
   setItems(content.items);
  }catch(e){setError(e instanceof Error?e.message:'Unable to load CMS content');}
  finally{setLoading(false);}
 },[]);
 const loadInquiries=useCallback(async()=>{
  setLoading(true);setError('');
  try{
   const inquiries=await egvoxApi<{items:EnterpriseInquiryDTO[]}>('/admin/enterprise-inquiries');
   setLeads(inquiries.items);
  }catch(e){setError(e instanceof Error?e.message:'Unable to load enterprise inquiries');}
  finally{setLoading(false);}
 },[]);
 useEffect(()=>{
  let active=true;
  void Promise.resolve().then(()=>{if(active)return load();});
  return ()=>{active=false;};
 },[load]);
 const setField=<K extends keyof FormState>(key:K,value:FormState[K])=>setForm(old=>({...old,[key]:value}));
 const reset=()=>{setEditing(null);setForm(blank);setPreview(false);};
 const edit=(item:AdminContentDTO)=>{
  setEditing(item.id);setForm({content_type:item.content_type,slug:item.slug,locale:item.locale,title:item.title,summary:item.summary||'',body:item.body,seo_title:item.seo_title||'',seo_description:item.seo_description||'',featured_image_url:item.featured_image_url||'',sort_order:item.sort_order});setPreview(false);
 };
 const save=async(e:React.FormEvent)=>{
  e.preventDefault();setSaving(true);setError('');setNotice('');
  const fields:PublicContentUpdateRequest={slug:form.slug,locale:form.locale,title:form.title,
   summary:form.summary||null,body:form.body,seo_title:form.seo_title||null,
   seo_description:form.seo_description||null,featured_image_url:form.featured_image_url||null,
   sort_order:form.sort_order};
  try{
   if(editing){await egvoxApi<AdminContentDTO>('/admin/content/'+editing,{method:'PATCH',body:JSON.stringify(fields)});setNotice(isId?'Konten diperbarui.':'Content updated.');}
   else{
    const createPayload:PublicContentCreateRequest={content_type:form.content_type,...fields,
     slug:form.slug,locale:form.locale,title:form.title,body:form.body};
    await egvoxApi<AdminContentDTO>('/admin/content',{method:'POST',body:JSON.stringify(createPayload)});
    setNotice(isId?'Draft dibuat.':'Draft created.');
   }
   reset();await load();
  }catch(e){setError(e instanceof Error?e.message:'Unable to save content');}
  finally{setSaving(false);}
 };
 const uploadFeaturedImage=async(event:React.ChangeEvent<HTMLInputElement>)=>{
  const file=event.target.files?.[0];
  if(!file)return;
  setUploading(true);setError('');setNotice('');
  try{
   const data=new FormData();data.set('file',file);
   const result=await egvoxApi<{url:string;mime_type:string;size_bytes:number}>('/admin/content/media',{method:'POST',body:data});
   setField('featured_image_url',result.url);
   setNotice(isId?'Featured image berhasil diunggah dan siap disimpan.':'Featured image uploaded and ready to save.');
  }catch(e){setError(e instanceof Error?e.message:'Unable to upload image');}
  finally{setUploading(false);event.target.value='';}
 };
 const publish=async(id:string)=>{
  setSaving(true);setError('');
  try{await egvoxApi('/admin/content/'+id+'/publish',{method:'POST',body:JSON.stringify(schedule?{publish_at:new Date(schedule).toISOString()}:{})});setNotice(isId?'Status publikasi diperbarui.':'Publication state updated.');setSchedule('');await load();}
  catch(e){setError(e instanceof Error?e.message:'Unable to publish');}finally{setSaving(false);}
 };
 const archive=async(id:string)=>{
  setSaving(true);setError('');
  try{await egvoxApi('/admin/content/'+id+'/archive',{method:'POST',body:'{}'});setNotice(isId?'Konten diarsipkan.':'Content archived.');await load();}
  catch(e){setError(e instanceof Error?e.message:'Unable to archive');}finally{setSaving(false);}
 };
 const updateLead=async(id:string,status:string)=>{
  setSaving(true);setError('');
  try{await egvoxApi('/admin/enterprise-inquiries/'+id,{method:'PATCH',body:JSON.stringify({status})});await loadInquiries();}
  catch(e){setError(e instanceof Error?e.message:'Unable to update inquiry');}finally{setSaving(false);}
 };
 const nextInquiryStatuses: Record<EnterpriseInquiryDTO['status'], EnterpriseInquiryDTO['status'][]> = {
  submitted:['submitted','reviewing','closed'],reviewing:['reviewing','contacted','qualified','closed'],
  contacted:['contacted','qualified','closed'],qualified:['qualified','closed'],closed:['closed'],
 };
 return <div className="space-y-5">
  <header><h1 className="text-xl font-bold">Content Management System</h1><p className="mt-1 text-sm text-[var(--egvox-text-secondary)]">{isId?'Kelola landing page, FAQ, resources, publikasi, dan inquiry partnership.':'Manage landing page, FAQ, resources, publishing and partnership inquiries.'}</p></header>
  <div className="flex gap-2 border-b border-[var(--egvox-border-default)]">
   <button type="button" onClick={()=>setTab('content')} className={tab==='content'?'border-b-2 border-[#027F86] px-4 py-2 text-sm font-semibold text-[#027F86]':'px-4 py-2 text-sm'}>{isId?'Konten Publik':'Public Content'}</button>
   <button type="button" onClick={()=>{setTab('inquiries');void loadInquiries();}} className={tab==='inquiries'?'border-b-2 border-[#027F86] px-4 py-2 text-sm font-semibold text-[#027F86]':'px-4 py-2 text-sm'}>Enterprise Inquiries ({leads.length})</button>
  </div>
  {error&&<p role="alert" className="rounded-lg border border-red-300 bg-red-50 p-3 text-sm text-red-800">{error}</p>}
  {notice&&<p role="status" className="rounded-lg border border-green-300 bg-green-50 p-3 text-sm text-green-800">{notice}</p>}
  {loading?<p className="py-8 text-sm text-[var(--egvox-text-muted)]">{isId?'Memuat data…':'Loading…'}</p>:tab==='content'?
   <div className="grid gap-5 xl:grid-cols-2">
    <section className="space-y-3">
     <div className="flex items-center justify-between"><h2 className="font-bold">{isId?'Daftar Konten':'Content Items'}</h2><button type="button" onClick={reset} className="rounded-lg bg-[#027F86] px-3 py-2 text-xs font-semibold text-white">{isId?'Konten Baru':'New Content'}</button></div>
     {items.length===0?<p className="rounded-xl border border-dashed p-6 text-sm text-[var(--egvox-text-muted)]">{isId?'Belum ada konten.':'No content yet.'}</p>:items.map(item=><article key={item.id} className="rounded-xl border border-[var(--egvox-border-default)] bg-[var(--egvox-bg-surface)] p-4">
      <p className="text-xs font-semibold uppercase text-[#027F86]">{item.content_type} · {item.locale}</p><h3 className="mt-1 font-bold">{item.title}</h3><p className="text-xs text-[var(--egvox-text-muted)]">/{item.slug} · {item.status}</p>
      <div className="mt-3 flex flex-wrap gap-2"><button type="button" onClick={()=>edit(item)} className="rounded-md border px-3 py-1.5 text-xs">Edit</button>{item.status!=='published'&&<button type="button" disabled={saving} onClick={()=>void publish(item.id)} className="rounded-md bg-[#027F86] px-3 py-1.5 text-xs font-semibold text-white disabled:opacity-50">{isId?'Publikasikan':'Publish'}</button>}{item.status!=='archived'&&<button type="button" disabled={saving} onClick={()=>void archive(item.id)} className="rounded-md border border-red-300 px-3 py-1.5 text-xs text-red-700">Archive</button>}</div>
     </article>)}
     <div className="rounded-xl border p-4"><label className={label}>{isId?'Jadwalkan publikasi (opsional)':'Schedule publication (optional)'}</label><input type="datetime-local" className={input} value={schedule} onChange={e=>setSchedule(e.target.value)}/><p className="mt-1 text-xs text-[var(--egvox-text-muted)]">{isId?'Pilih draft lalu klik Publikasikan untuk menerapkan jadwal.':'Select a draft, then click Publish to schedule it.'}</p></div>
    </section>
    <section className="rounded-xl border border-[var(--egvox-border-default)] bg-[var(--egvox-bg-surface)] p-4">
     <h2 className="mb-4 font-bold">{editing?(isId?'Edit Konten':'Edit Content'):(isId?'Buat Draft':'Create Draft')}</h2>
     <form onSubmit={save} className="space-y-3">
      <div className="grid gap-3 sm:grid-cols-2">
       <label><span className={label}>Type</span><select className={input} value={form.content_type} onChange={e=>setField('content_type',e.target.value as PublicContentType)}><option value="landing_section">Landing section</option><option value="faq">FAQ</option><option value="resource">Resource</option></select></label>
       <label><span className={label}>Locale</span><select className={input} value={form.locale} onChange={e=>setField('locale',e.target.value as 'id'|'en')}><option value="id">Bahasa Indonesia</option><option value="en">English</option></select></label>
      </div>
      <label><span className={label}>Slug</span><input required className={input} value={form.slug} onChange={e=>setField('slug',e.target.value.toLowerCase().replace(/[^a-z0-9-]/g,'-').replace(/-+/g,'-'))}/></label>
      <label><span className={label}>{isId?'Judul':'Title'}</span><input required className={input} value={form.title} onChange={e=>setField('title',e.target.value)}/></label>
      <label><span className={label}>Summary</span><input className={input} value={form.summary} onChange={e=>setField('summary',e.target.value)}/></label>
      <label><span className={label}>Body</span><textarea required rows={7} className={input} value={form.body} onChange={e=>setField('body',e.target.value)}/></label>
      <div className="grid gap-3 sm:grid-cols-2"><label><span className={label}>SEO title</span><input className={input} value={form.seo_title} onChange={e=>setField('seo_title',e.target.value)}/></label><label><span className={label}>SEO description</span><input className={input} value={form.seo_description} onChange={e=>setField('seo_description',e.target.value)}/></label></div>
      <label><span className={label}>{isId?'Unggah Featured Image':'Upload Featured Image'}</span><input type="file" accept="image/jpeg,image/png,image/webp" className={input} disabled={uploading||saving} onChange={uploadFeaturedImage}/><span className="mt-1 block text-[11px] text-[var(--egvox-text-muted)]">{isId?'JPEG, PNG, atau WebP · Maksimal 4 MiB · metadata gambar dibersihkan.':'JPEG, PNG or WebP · Maximum 4 MiB · image metadata is stripped.'}</span></label>
      <label><span className={label}>Featured image URL</span><input type="url" className={input} value={form.featured_image_url} onChange={e=>setField('featured_image_url',e.target.value)}/></label>
      {form.featured_image_url&&<a href={form.featured_image_url} target="_blank" rel="noreferrer" className="inline-flex text-xs font-semibold text-[#027F86] hover:underline">{isId?'Buka gambar terpilih':'Open selected image'}</a>}
      <label><span className={label}>Sort order</span><input type="number" className={input} value={form.sort_order} onChange={e=>setField('sort_order',Number(e.target.value))}/></label>
      <div className="flex flex-wrap gap-2"><button type="submit" disabled={saving||uploading} className="rounded-lg bg-[#027F86] px-4 py-2.5 text-sm font-semibold text-white disabled:opacity-50">{saving?'Saving…':(isId?'Simpan Draft':'Save Draft')}</button><button type="button" onClick={()=>setPreview(!preview)} className="rounded-lg border px-4 py-2.5 text-sm">{isId?'Pratinjau':'Preview'}</button>{editing&&<button type="button" onClick={reset} className="rounded-lg border px-4 py-2.5 text-sm">Cancel</button>}</div>
     </form>
     {preview&&<div className="mt-5 rounded-lg bg-[var(--egvox-bg-canvas)] p-4">
      <p className="text-xs font-semibold text-[#027F86]">{form.content_type} · {form.locale}</p>
      {form.featured_image_url&&<img src={form.featured_image_url} alt={form.title||'Featured image'} loading="lazy" className="mt-3 max-h-56 w-full rounded-lg object-cover"/>}
      <h3 className="mt-3 text-lg font-bold">{form.title||'—'}</h3>
      {form.summary&&<p className="mt-2 text-sm font-medium text-[var(--egvox-text-secondary)]">{form.summary}</p>}
      <p className="mt-3 whitespace-pre-wrap text-sm leading-relaxed">{form.body}</p>
      <div className="mt-4 border-t border-[var(--egvox-border-default)] pt-3"><p className="text-xs font-semibold">Search preview</p><p className="mt-1 text-sm font-semibold text-[#027F86]">{form.seo_title||form.title||'—'}</p><p className="text-xs text-[var(--egvox-text-muted)]">{form.seo_description||form.summary||form.body.slice(0,160)}</p></div>
     </div>}
    </section>
   </div>:
   <section className="overflow-x-auto rounded-xl border border-[var(--egvox-border-default)] bg-[var(--egvox-bg-surface)]">
    {leads.length===0?<p className="p-6 text-sm text-[var(--egvox-text-muted)]">{isId?'Belum ada inquiry partnership.':'No partnership inquiries yet.'}</p>:<table className="w-full min-w-[900px] text-left text-xs"><thead className="bg-[var(--egvox-bg-canvas)]"><tr>{['Company','Contact','Requirement','Created','Status'].map(x=><th key={x} className="px-3 py-3 font-semibold">{x}</th>)}</tr></thead><tbody className="divide-y divide-[var(--egvox-border-default)]">{leads.map(lead=><tr key={lead.id}><td className="px-3 py-3"><b>{lead.company_name}</b><p>{lead.country}</p><p>{lead.business_email}</p></td><td className="px-3 py-3">{lead.contact_person}<p>{lead.contact_phone}</p></td><td className="max-w-sm px-3 py-3"><b>{lead.domain_category} · {lead.estimated_volume}</b><p className="line-clamp-3">{lead.requirement_summary}</p></td><td className="px-3 py-3">{new Date(lead.created_at).toLocaleDateString()}</td><td className="px-3 py-3"><select className={input} disabled={saving} value={lead.status} onChange={e=>void updateLead(lead.id,e.target.value)}>{nextInquiryStatuses[lead.status].map(s=><option key={s} value={s}>{s}</option>)}</select></td></tr>)}</tbody></table>}
   </section>}
 </div>;
};
