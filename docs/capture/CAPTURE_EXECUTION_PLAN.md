# EgvoX Capture: ringkasan, konflik, dan rencana eksekusi C0 sampai C12

Tanggal 2026-12-27. Dokumen ini merangkum dan merinci `CAPTURE_IMPLEMENTATION_PHASES.md`. Bila berbeda, dokumen fase dan
AGENTS.md yang berlaku. Bukti inspeksi live ada di `../engineering/CAPTURE_PHASE_C0.md`.

## 1. Ringkasan pemahaman

1. **Produk.** Capture adalah aplikasi native untuk kontributor: Kotlin/Compose dan Swift/SwiftUI. Ia berbagi akun, database,
   API, dan ledger dengan Marketplace yang sudah berjalan.
2. **Aplikasi.** Klien hanya memanggil FastAPI `/api/v1`. Dua pengecualian sempit: sign-in Supabase Auth, dan upload TUS ke satu
   object key yang tokennya dibuat server.
3. **Server.** FastAPI tetap satu-satunya API publik. Rust hanya untuk service baru di belakangnya, mulai C8, bila benchmark
   membuktikan perlu dan owner menyetujui.
4. **Supabase.** Satu database untuk semuanya. RLS aktif di setiap tabel, `anon` dan `authenticated` tanpa grant.
5. **Worker.** Antrean `media_processing_jobs` dengan lease. Worker menghasilkan bukti, tidak pernah keputusan QA atau uang.
6. **Tabel dipakai ulang.** Identitas dan verifikasi, Work Order dan termin, spesifikasi/SOP/acknowledgement, media dan validasi,
   `qa_*`, `acceptance_records`, `annotation_*`, `ledger_*`, payout, hak, retensi, audit, dan idempotensi.
7. **Tabel diperluas.** `capture_sessions`, `media_upload_sessions`, `media_processing_jobs`, dan
   `device_push_tokens`. Semuanya aditif.
8. **Tabel baru.** C2: `capture_devices`, `capture_device_attestations`. C3: `capture_profile_versions`, `capture_tasks`,
   `capture_task_reservations`. C4: `capture_recordings`, `capture_recording_events`. C6: `model_versions`. C7:
   `capture_prompt_catalog_versions`. C9: `inference_jobs`, `annotation_proposals`. C10: `capture_qa_policy_versions`,
   `capture_qa_evaluations`.
9. **Invariant media.** File privat dan versinya immutable. Server menghitung ulang SHA-256. Salinan lokal hanya dihapus setelah
   server mengonfirmasi hash.
10. **Invariant keputusan.** Deteksi di perangkat dan AI server hanya saran. Keputusan final dibuat manusia independen di domain QA.
    Hard gate tidak pernah dirata-rata.
11. **Invariant uang.** Integer minor unit. Production Unit adalah `acceptance_records`; earning hanya lewat ledger yang ada. Klien
    tidak pernah mengirim harga atau status diterima.
12. **Invariant privasi.** Tidak ada koordinat GPS, secret di bundle, data mock di produksi, staging, atau uji dengan pengguna nyata.
13. **Invariant rilis.** Migrasi aditif, commit langsung ke `main`, dan tidak ada deploy otomatis. Migrasi produksi dan deploy butuh
    izin rilis dari owner.
14. **Batas AI.** Deteksi di perangkat, proposal anotasi, dan bukti QA diizinkan ADR-0005. ADR-0006 yang
    diterima bertahap menambah router deterministik, memori terstruktur di tabel yang ada, dan LLM teks untuk staf di fase C13.
    VLM, agent, dan memori vektor tetap di luar cakupan.
15. **Keputusan owner yang terbuka.** Lihat tabel berikut.

| ID | Keputusan | Yang tertahan | Yang tetap bisa berjalan |
|---|---|---|---|
| OD-C1 | Protokol evaluasi internal dan ambang | Pengaktifan C6 dan C7, matriks perangkat C4, angka akurasi C10 | Kode dan tes state machine, semua fitur nonaktif |
| OD-C2 | Akun Apple/Google dan id aplikasi | Build store, App Attest, Play Integrity | Build lokal dan CI dengan id sementara |
| OD-C3 | Dasar Production Unit. **Diputuskan 2026-12-28:** mengikuti `price_basis` tiap Work Order | Tidak ada lagi | C11 |
| OD-C4 | Host GPU | Inferensi C9 | Tabel, antrean, dan alur anotasi manusia |
| OD-C5 | Usia minimum dan adegan terlarang per negara | Rilis task nyata di C3 | Mekanisme konfigurasi dan gate-nya |
| OD-C6 | Default kebijakan audio | Rilis task nyata di C3 | Skema: profil tanpa keputusan audio tidak dapat dipublikasikan |

## 2. Konflik dan celah

| # | Temuan | Dampak | Penanganan |
|---|---|---|---|
| 1 | API produksi login ke database sebagai `postgres`, bukan `egvox_app` (threat model F0) | Celah keamanan yang berlaku sekarang | Owner memperbaiki `DATABASE_URL` |
| 2 | Supabase berada di paket Free, batas 50 MB per file (C0 F1) | Rekaman panjang ditolak storage | Owner menaikkan paket sebelum upload nyata |
| 3 | Pemindai malware gagal di atas 100 MB (C0 F2, threat model F1) | File besar berakhir di dead letter | C5: segmen rekaman atau batas pemindai baru |
| 4 | Worker media: sekali storage gagal, file tertahan di `technical_validation`. Lease dan job type juga tidak aman | Rekaman hilang tanpa terlihat | Diperbaiki paling awal di C5 |
| 5 | Satu Work Order punya tepat satu freelancer, padahal spec memakai `slots_total` | Slot lintas kontributor tidak mungkin pada task WO | Slot WO menghitung rekaman. Multi kontributor lewat work package |
| 6 | Sesi upload kedaluwarsa dalam 2 jam lalu objeknya dihapus | Upload offline yang lama akan hilang (FR-C-32) | C5: pembaruan sesi |
| 7 | Push hanya menerima token Expo | Notifikasi native tidak jalan (FR-C-80) | Perluasan aditif |
| 8 | PRD menaruh anotasi sebelum QA. Database hanya menerima media yang sudah lolos QA | Urutan C9 dan C10 | Proposal sebelum QA, tugas anotasi manusia sesudahnya |
| 9 | PRD menyebut `ACCEPTED` otomatis, tetapi `qa_decisions` wajib punya reviewer manusia | Penerimaan otomatis tidak mungkin | Kelas itu hanya rute. Skema QA Policy tidak punya auto accept |
| 10 | Spec meminta job `probe` dan `integrity`, padahal `validate` sudah melakukannya | Pekerjaan ganda | Pakai `validate` saja |
| 11 | Tidak ada jenis dokumen consent Capture, dan tidak ada data usia di skema | Gate rights tidak bisa lengkap | C3 menambah jenisnya; isinya OD-C5 |
| 12 | Katalog spesifikasi masih menawarkan `precise_with_consent` | Bertentangan dengan larangan GPS | C3 menolak spesifikasi itu |
| 13 | Handler error global selalu mengembalikan `HTTP_ERROR` | Kode seperti `device_revoked` tidak sampai ke aplikasi | C2: handler tambahan yang aditif |
| 14 | Hadiah per unit tidak selalu bulat dalam minor unit | Aplikasi dapat menampilkan angka salah | API mengirim total dan volume; aplikasi menandainya estimasi |
| 15 | Contoh UI "per menit diterima" tidak punya `price_basis` yang cocok | Layar earning | Layar menampilkan `price_basis` Work Order-nya (OD-C3), antara lain jam video, klip, atau task |
| 16 | Nilai audio berbeda: `off/on` di profil, `required/optional/forbidden` di katalog | Profil dan spesifikasi bisa bertentangan | C3 memeriksa kecocokannya saat rilis task |
| 17 | Image `egvox-api` hanya berisi `/backend` | Skema tidak tersedia saat runtime | C3: salinan yang dijaga tes sinkronisasi |
| 18 | Spec tidak memuat daftar perangkat, challenge attestation, serta daftar profil dan task admin | FR-C-04, 03, 90, 91 tidak terpenuhi | Ditambahkan di OpenAPI dengan tanda `x-proposed` |

## 3. Rencana per fase

Semua fase: satu commit kecil per bagian di `main`, bukti di `docs/engineering/CAPTURE_PHASE_Cxx.md`, dan CI hijau. Singkatan path:
`android` = `apps/capture/android`, `ios` = `apps/capture/ios`, `domain` = `backend/domains/capture`. Setiap migrasi berada di
`supabase/migrations` dan setiap tes database di `supabase/tests`, dan didaftarkan di `.github/workflows/ci.yml`.

| Fase | Deliverable | File dan direktori | Tes | Gate |
|---|---|---|---|---|
| **C0** Rekonsiliasi (selesai) | Perbandingan live dan repo, pemetaan tabel | `docs/engineering/CAPTURE_PHASE_C0.md` | Perbandingan skema, hanya baca | Tidak ada domain ganda |
| **C1** Kontrak | Skema, tanda tangan, OpenAPI C2–C5, checklist rights, threat model | `packages/json-schemas/capture`, `packages/api-contracts/capture`, `domain/contracts.py`, `docs/capture`, `docs/security` | pytest: contoh valid/tidak valid, vektor tanda tangan, OpenAPI | Kontrak berversi, ditinjau owner, dan lulus di CI |
| **C2** Fondasi native | Kedua shell aplikasi, sign-in, penyimpanan token, DB lokal terenkripsi, navigasi, string EN/ID, perangkat dan attestation, telemetri | `android/app`, `android/core`, `ios/EgvoxCapture`, `ios/Tests`, `packages/design-system/capture`, `domain/api`, migrasi `capture_devices` | Unit dan UI test di emulator/simulator, pgTAP, matriks otorisasi pytest | Akun yang sama masuk di kedua aplikasi. Perangkat yang dicabut ditolak |
| **C3** Task dan profil | Publikasi profil bertanda tangan, rilis task, gate rights, reservasi, bundle. Layar Tasks, Detail, Pre-flight, Consent. Console Profil dan Task | `domain`, migrasi profil/task/reservasi, `packages/json-schemas/capture`, `apps/admin`, `android/feature/tasks`, `ios/.../Tasks` | pgTAP transisi, race test slot, verifikasi bundle di Kotlin dan Swift | Hanya task yang dirilis dan memenuhi syarat dapat dimulai. Slot tahan akses serentak |
| **C4** Mesin rekam | CameraX dan AVFoundation, state machine lokal, pemulihan interupsi, staging terenkripsi, log event | `android/feature/capture`, `ios/.../Capture`, `domain`, migrasi rekaman/event, perluasan `capture_sessions` | Unit untuk setiap transisi, tes interupsi di emulator/simulator, pgTAP, pytest | Setiap transisi teruji. Matriks perangkat UNVERIFIED sampai OD-C1 |
| **C5** Upload dan offline | Perbaikan worker lebih dulu, lalu sesi upload yang dapat diperbarui, klien TUS, antrean offline, penyelesaian idempoten, monitor Processing | `backend/workers/media_pipeline.py`, `domain`, `android/core/upload`, `ios/.../Upload`, `apps/admin`, perluasan `media_upload_sessions` | Skenario 2, 7, 8, 9, 13, 16 | Upload yang putus dilanjutkan. Tidak ada media ganda. Checksum salah ditolak |
| **C6** Deteksi di perangkat | Registry model, bundle model bertanda tangan, sampler, detektor, state machine cakupan objek, overlay. Nonaktif | `android/feature/intelligence`, `ios/.../Intelligence`, `domain`, migrasi `model_versions`, `apps/admin` | State machine dengan input sintetis, revokasi model (17), termal | Tes lulus. Pengaktifan butuh laporan evaluasi OD-C1 |
| **C7** Panduan suara | Katalog prompt, TTS native, prioritas dan cooldown, audio session, fallback visual dan haptik. Nonaktif | `android/feature/guidance`, `ios/.../Guidance`, `domain`, migrasi katalog prompt | Unit resolver, skenario 3, 4, 5, TalkBack dan VoiceOver | Tes lulus. Tingkat prompt palsu diukur menurut OD-C1 sebelum aktif |
| **C8** Pipeline media | Ekstraksi frame, normalisasi, event temporal, bucket turunan privat, benchmark Python dan Rust | `backend/workers`, `services/egvox-media-worker` (hanya bila disetujui), migrasi job type | Crash, retry, duplikat; `cargo test` bila Rust | Idempoten. Service Rust hanya dengan benchmark dan izin owner |
| **C9** Anotasi | Job inferensi, proposal, tugas anotasi Phase 12, editor split/merge | `backend/domains/annotation`, `backend/workers`, `apps/web`, migrasi inferensi/proposal | Skenario 10; proposal tidak dapat diterima tanpa manusia | Kualitas memenuhi target proyek dari evaluasi. Butuh OD-C4 |
| **C10** QA | Versi QA Policy, evaluasi otomatis, rute ke `qa_reviews`, alur revisi, detail rekaman | `backend/domains/qa`, `domain`, `apps/web`, `android/feature/production`, `ios/.../Production`, migrasi kebijakan/evaluasi | Skenario 11, 12, 14; hard gate; konflik independensi | Hard gate teruji. Salah terima dan salah tolak diukur menurut OD-C1 |
| **C11** Earning | Posting dari acceptance ke ledger, ringkasan earning, layar Earnings, payout, sengketa | `backend/domains/payments`, `domain`, `android/feature/earnings`, `ios/.../Earnings`, migrasi fungsi posting | Skenario 15, dua posting serentak, ledger seimbang, referral | Kredit ganda gagal. Butuh OD-C3 |
| **C12** Siap produksi | Tinjauan keamanan dan privasi, uji beban, monitoring, runbook, materi store | `docs/operations`, `docs/security`, `docs/engineering` | 18 skenario, skenario 18 lintas tenant, uji beban lokal/CI | Semua gate arsitektur §24.4 selesai atau dikesampingkan owner. Rilis hanya atas izin owner. Butuh OD-C2 |

Urutan: C0, C1, C2, C3, C4, C5. Setelah itu C6 lalu C7 dapat berjalan bersamaan dengan C8, C9, C10, C11. C12 terakhir sebelum rilis.

**C13** (ADR-0006, setelah C10): bantuan LLM teks untuk staf di console. Fase ini tidak menahan C11, C12, atau rilis, dan
menunggu owner memilih penyedia LLM serta ambang evaluasinya. Router model dikerjakan di C9 atau sesudahnya, hanya bila satu
tujuan punya dua model yang disetujui.

Nama modul di dalam `android` dan `ios` adalah usulan. Struktur akhirnya ditetapkan di C2.
