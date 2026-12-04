-- Referral program terms as a published legal document (owner decision, 2026-12-04; ADR-0004 revision 2).
-- The owner instructed EgvoX to adopt the Atlas Capture referral terms, because EgvoX runs the same milestone mechanism with
-- the same bonus values. The text below adapts the Atlas Capture referral rules and the related contributor-terms clauses
-- (misrepresentation of referral information, referral abuse, recovery of amounts attributable to fraud, verification
-- before payment, taxes) to EgvoX's implementation. Bonus amounts and milestones are not written into the text: they are
-- those of the active referral program shown on the freelancer dashboard, so the terms never contradict the configuration.
--  * adds the legal document kind `referral_terms`;
--  * publishes version 2026-12-04 for all countries (ZZ) in English and Indonesian, authored by the platform owner
--    (the first active Super Admin). On a database without a Super Admin nothing is inserted.

begin;

alter table public.country_legal_documents drop constraint if exists country_legal_documents_document_kind_check;
alter table public.country_legal_documents add constraint country_legal_documents_document_kind_check
  check (document_kind in ('organization_terms','freelancer_terms','recruiter_terms','privacy_notice','referral_terms'));

do $$
declare v_owner uuid; v_en uuid; v_id uuid;
begin
 select a.user_id into v_owner from public.user_role_assignments a
  where a.role_id='super_admin' and a.status='active' order by a.created_at limit 1;
 if v_owner is null then return; end if;
 if exists(select 1 from public.country_legal_documents where document_kind='referral_terms' and country_code='ZZ' and version='2026-12-04') then return; end if;

 insert into public.country_legal_documents(document_kind,country_code,locale,version,title,body,created_by)
 values('referral_terms','ZZ','en','2026-12-04','EgvoX Freelancer Referral Program Terms',
$en$These terms govern the EgvoX freelancer referral program ("Program"). They supplement the EgvoX Freelancer Terms. If they conflict, these terms apply to the Program only.

1. How the Program works
1.1 Every registered EgvoX freelancer receives one personal referral code and a referral link. Existing codes do not change when a new Program version starts.
1.2 When a freelancer you refer ("referred freelancer") accumulates approved video hours, you and the referred freelancer each earn a fixed bonus at each milestone of the Program version that applies to the referral.
1.3 The milestones, the bonus amount for each side and the currency are those of the active Program shown on your referral dashboard when the code is applied. Each milestone is paid once per referral.

2. Applying a referral code
2.1 The referred freelancer applies the code once, through the referral link at sign-up or in the dashboard, within the attribution window of the active Program counted from account creation, and before any of their work has been approved.
2.2 An account can have only one referrer. A code cannot be changed after it has been applied.
2.3 Self-referral, referring an account you control, and mutual referrals (two accounts referring each other) are not allowed.
2.4 A referral is bound to the Program version that was active when the code was applied. A later version applies to new referrals only.

3. Approved video hours
3.1 Approved video hours are the total duration of the referred freelancer's media items accepted by independent EgvoX quality assurance, including dispute adjustments, minus any later reversals.
3.2 Uploads, pending, rework and rejected items do not count. Only video contribution counts; annotation work does not count toward milestones.

4. Payment of bonuses
4.1 Bonuses are credited to each freelancer's EgvoX earnings balance and are withdrawn through the standard EgvoX payout workflow, including identity verification, the payout policy and finance review in force at the time.
4.2 Identity, country, tax, sanctions and payment details may be verified before a payout. If verification is incomplete or unsuccessful, payouts may be delayed or restricted as the payout workflow and applicable law require.
4.3 The earnings balance is a record of amounts payable to you through the payout workflow; it is not electronic money.
4.4 You are responsible for any taxes, registrations and filings that apply to bonuses you receive.

5. Fair use and fraud prevention
5.1 You must not misrepresent, conceal or manipulate your identity, country, location, device, account or referral information, and you must not use duplicate or fake accounts, account farms, purchased sign-ups, spam or any other referral abuse.
5.2 A suspended account does not earn bonuses while it is suspended.
5.3 EgvoX may stop a referral, withhold a bonus under review and void a bonus that was paid because of fraud, error, duplicate work or work that was not payable. A voided bonus is reversed with a compensating ledger entry and may be offset against future earnings to the extent permitted by law.

6. Changes and end of the Program
6.1 EgvoX may change, pause or end the Program for new referrals at any time by activating a new Program version or retiring the current one. Bonuses already earned for milestones reached before the change remain payable under these terms.
6.2 EgvoX publishes the current version of these terms on this page. The version and publication date are shown above.

7. Questions
Questions about a referral or a bonus can be raised through the structured support and verification channels in your EgvoX Workspace.$en$, v_owner)
 returning id into v_en;

 insert into public.country_legal_documents(document_kind,country_code,locale,version,title,body,created_by)
 values('referral_terms','ZZ','id','2026-12-04','Syarat Program Referral Freelancer EgvoX',
$id$Syarat ini mengatur program referral freelancer EgvoX ("Program"). Syarat ini melengkapi Ketentuan Freelancer EgvoX. Jika terdapat pertentangan, syarat ini hanya berlaku untuk Program.

1. Cara kerja Program
1.1 Setiap freelancer EgvoX yang terdaftar menerima satu kode referral pribadi dan satu tautan referral. Kode yang sudah ada tidak berubah ketika versi Program baru dimulai.
1.2 Ketika freelancer yang Anda referensikan ("freelancer yang direferensikan") mengumpulkan jam video yang disetujui, Anda dan freelancer tersebut masing-masing mendapatkan bonus tetap pada setiap milestone dari versi Program yang berlaku untuk referral itu.
1.3 Milestone, nilai bonus untuk masing-masing pihak, dan mata uangnya adalah yang tercantum pada Program aktif di dashboard referral Anda saat kode diterapkan. Setiap milestone dibayarkan satu kali per referral.

2. Menerapkan kode referral
2.1 Freelancer yang direferensikan menerapkan kode satu kali, melalui tautan referral saat mendaftar atau melalui dashboard, dalam jangka waktu atribusi Program aktif yang dihitung sejak akun dibuat, dan sebelum ada pekerjaannya yang disetujui.
2.2 Satu akun hanya dapat memiliki satu perujuk. Kode tidak dapat diganti setelah diterapkan.
2.3 Mereferensikan diri sendiri, mereferensikan akun yang Anda kendalikan, dan referral timbal balik (dua akun saling mereferensikan) tidak diperbolehkan.
2.4 Referral terikat pada versi Program yang aktif saat kode diterapkan. Versi berikutnya hanya berlaku untuk referral baru.

3. Jam video yang disetujui
3.1 Jam video yang disetujui adalah total durasi item media freelancer yang direferensikan yang diterima oleh quality assurance independen EgvoX, termasuk penyesuaian hasil sengketa, dikurangi pembatalan yang terjadi kemudian.
3.2 Unggahan, item yang masih menunggu, revisi, dan item yang ditolak tidak dihitung. Hanya kontribusi video yang dihitung; pekerjaan anotasi tidak dihitung untuk milestone.

4. Pembayaran bonus
4.1 Bonus dikreditkan ke saldo pendapatan EgvoX masing-masing freelancer dan ditarik melalui alur payout standar EgvoX, termasuk verifikasi identitas, kebijakan payout, dan review keuangan yang berlaku saat itu.
4.2 Identitas, negara, pajak, sanksi, dan detail pembayaran dapat diverifikasi sebelum payout. Jika verifikasi belum lengkap atau tidak berhasil, payout dapat ditunda atau dibatasi sesuai alur payout dan hukum yang berlaku.
4.3 Saldo pendapatan adalah catatan jumlah yang dapat dibayarkan kepada Anda melalui alur payout; saldo ini bukan uang elektronik.
4.4 Anda bertanggung jawab atas pajak, pendaftaran, dan pelaporan yang berlaku atas bonus yang Anda terima.

5. Penggunaan wajar dan pencegahan kecurangan
5.1 Anda dilarang memalsukan, menyembunyikan, atau memanipulasi identitas, negara, lokasi, perangkat, akun, atau informasi referral, dan dilarang menggunakan akun ganda atau palsu, peternakan akun, pendaftaran berbayar, spam, atau penyalahgunaan referral lainnya.
5.2 Akun yang ditangguhkan tidak mendapatkan bonus selama masa penangguhan.
5.3 EgvoX dapat menghentikan referral, menahan bonus yang sedang ditinjau, dan membatalkan bonus yang telah dibayarkan karena kecurangan, kesalahan, pekerjaan ganda, atau pekerjaan yang tidak layak dibayar. Bonus yang dibatalkan dibalik dengan entri buku besar kompensasi dan dapat diperhitungkan dengan pendapatan berikutnya sejauh diizinkan hukum.

6. Perubahan dan berakhirnya Program
6.1 EgvoX dapat mengubah, menjeda, atau mengakhiri Program untuk referral baru kapan saja dengan mengaktifkan versi Program baru atau menghentikan versi yang berjalan. Bonus yang sudah diperoleh untuk milestone yang tercapai sebelum perubahan tetap dibayarkan berdasarkan syarat ini.
6.2 EgvoX menerbitkan versi terbaru syarat ini di halaman ini. Versi dan tanggal terbit ditampilkan di atas.

7. Pertanyaan
Pertanyaan tentang referral atau bonus dapat diajukan melalui kanal dukungan dan verifikasi terstruktur di Workspace EgvoX Anda.$id$, v_owner)
 returning id into v_id;

 update public.country_legal_documents set status='published' where id in (v_en, v_id);
end $$;

commit;
