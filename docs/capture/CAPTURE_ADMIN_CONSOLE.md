# EgvoX Capture: layar admin di konsol web (C3)

**Status:** acuan rancangan fase C3. Kontrak: `packages/api-contracts/capture/openapi-c2-c5.draft.yaml`. Gerbang hak:
[CAPTURE_RIGHTS_CHECKLIST.md](CAPTURE_RIGHTS_CHECKLIST.md).

Layar ini untuk Super Admin dan Data Operations di konsol yang sudah ada. Tidak ada konsol, gaya, atau komponen baru: pakai
`card`, `input`, `primaryBtn`, `secondaryBtn`, `Notice`, `LoadingBlock`, dan `StatusPill` dari `recruitment-ui.tsx`, serta pola
teks `t(en, id)`. Tanpa gradasi. Tabel boleh bergulir ke samping di dalam kartunya sendiri.

## 1. Penempatan

| Bagian | Tempat |
|---|---|
| Task Capture, Profil rekam | Menu "Capture tasks & profiles" / "Task & Profil Capture" di `/ops` dan `/admin`, dengan tab Task, Profil, dan sejak C5 Pemrosesan (§4a) |
| Usia minimum | Formulir negara di `GlobalOperationsViews.tsx` |

Bagian hanya tampil bila pengguna punya izin `capture.task.manage` atau `capture.profile.manage`. Server tetap memeriksa.

Semua aksi tulis perlu AAL2 dan TOTP 10 menit terakhir. Bila server menolak karena MFA, tampilkan pesan dan tautan ke pengaturan
MFA yang sudah ada, dan **pertahankan isi formulir**.

## 2. Task Capture

Alur: buat draf → periksa hak → rilis → cabut bila perlu. Draf tidak dapat diubah atau dihapus lewat API. Karena itu formulir
menampilkan ringkasan sebelum menyimpan, dan daftar menyediakan "Salin sebagai draf baru".

### 2.1 Daftar

Kolom: judul, sumber, jendela waktu, negara, rekaman tertahan (`slots_held` / `slots_total`), status. Terbaru di atas, tombol
"Muat lagi" memakai `next_cursor`. Baris membuka detail di bawahnya.

| State | Tampilan |
|---|---|
| Memuat | `LoadingBlock` |
| Kosong | "Belum ada task Capture" dan aksi buat |
| Gagal | `Notice` error dan "Coba lagi". Jangan tampil sebagai kosong |
| Belum ada profil terbit | Tombol buat nonaktif, dengan penjelasan di sebelahnya |
| `draft` dengan `window_end` lewat | Tidak dapat dirilis; tawarkan salin |

### 2.2 Formulir

| Kelompok | Field | Aturan tampilan |
|---|---|---|
| Sumber | `source` | Pilih jenis lebih dulu: Work Order atau paket kerja Official Project. Pilih dari daftar berjudul, bukan mengetik UUID. Untuk Work Order, `binding_version` diambil dari ikatan terbaru dan ditampilkan |
| Judul | `title` | 3 sampai 180 karakter. Terlihat oleh kontributor |
| Isi | `content` | Dua kolom, English dan Indonesia, berdampingan; bertumpuk di bawah 640 px. Kedua bahasa wajib. Langkah dan kriteria dapat ditambah, dihapus, dan diurutkan dengan tombol |
| Profil | `profile_version_id` | Hanya profil terbit. Tampilkan resolusi, fps, durasi, dan audio |
| Objek wajib | `required_objects` | Baris berasal dari profil terpilih. Kunci hanya dibaca; staf mengisi label EN dan ID |
| Kuota | `slots_total`, `slots_per_contributor` | Untuk Work Order, kolom kedua disembunyikan dan nilainya disamakan |
| Waktu | `window_start`, `window_end` | Masukan memakai zona waktu browser yang namanya ditulis; kirim UTC dengan milidetik |
| Negara | `allowed_countries` | Kotak centang dari konfigurasi negara. `ZZ` tidak ditawarkan. Beri tanda bila usia minimum atau dokumennya belum ada |
| Batas reservasi | `reservation_ttl_seconds` | Diisi dalam jam dan menit. Tanpa nilai bawaan: angka ini belum diputuskan owner |

Imbalan tidak ada di formulir. Nilainya selalu dari term Work Order atau Official Project.

### 2.3 Daftar periksa hak

Tampil di detail draf. Enam butir dibuktikan server dan **hanya dibaca**; dua butir dikonfirmasi staf dan selalu mulai kosong.

| Butir | Sumber | Yang harus dilakukan bila belum |
|---|---|---|
| `purpose_recorded` | Server | Isi tujuan dalam dua bahasa |
| `contributor_consent_ready` | Server | Terbitkan dokumen persetujuan untuk setiap negara, dalam en dan id |
| `bystander_rules_ready` | Server | Ikat spesifikasi yang punya SOP |
| `prohibited_scenes_ready` | Server | Terbitkan daftar adegan terlarang dan isi usia minimum setiap negara |
| `audio_policy_decided` | Server | Pilih profil terbit dengan audio on atau off |
| `retention_ready` | Server | Setujui kebijakan retensi |
| `training_permission_recorded` | Staf | Baca term. "Tidak diizinkan" adalah jawaban yang sah |
| `export_scope_recorded` | Staf | Baca term |

Setiap butir: ikon, nama, status dalam teks, dan tindakan bila belum. "Rilis task" aktif hanya bila kedelapannya terpenuhi. Kirim
nilai server apa adanya; jangan mengirim `true` untuk butir yang belum terbukti. Bila server menjawab `rights_gate_incomplete`, muat
ulang dan arahkan fokus ke butir pertama di `details.missing`.

Rilis memakai konfirmasi, karena kontributor langsung dapat melihat task. Cabut memakai konfirmasi dengan nama task, alasan 5 sampai
500 karakter, dan jumlah reservasi yang berakhir (`slots_held` adalah perkiraan terbaik dan ditulis "sekitar").

## 3. Profil rekam

Daftar: `profile_key`, versi, resolusi, fps, audio, status, `published_at`. Profil terbit hanya dibaca, dengan aksi "Buat versi baru"
yang menyalin isinya ke draf ber-`profile_version_id` baru dan `version` + 1.

| Kelompok | Field | Aturan tampilan |
|---|---|---|
| Identitas | `profile_key`, `version` | Kunci: huruf kecil, angka, tanda hubung |
| Video | `min_width`, `min_height`, `orientation`, `fps`, `codec`, `container`, durasi | Durasi diisi dalam menit dan detik, dikirim dalam milidetik |
| Audio | `video.audio` | "Belum diputuskan", mati, hidup. Tidak ada pilihan bawaan selain "Belum diputuskan" (OD-C6) |
| Sensor, pemasangan | `sensors.imu`, `mounting` | Kotak centang |
| Batas persiapan | `preflight` | Semua opsional. Kosong berarti hanya informasi dan tidak menahan kontributor |
| Objek wajib | `detection.required_objects[].key` | Hanya kunci. Ambang tidak ditampilkan |
| Upload | `upload.network` | `chunk_bytes` tetap dan tidak ditampilkan |

Deteksi dan panduan suara tidak punya sakelar di C3; tulis keterangan bahwa keduanya belum tersedia. Formulir mengirim `enabled` dan
`voice_enabled` bernilai `false`, ID bernilai `null`, dan setiap ambang sebagai penanda `{"owner_decision": …, "status": "unset"}` seperti
di `packages/json-schemas/capture/examples/capture-profile.json`. **Jangan mengirim angka ambang.**

Terbitkan memakai konfirmasi: profil ditandatangani dan tidak dapat diubah lagi.

## 4. Usia minimum negara

Kolom angka opsional di formulir negara, 1 sampai 120. Kosong berarti belum diputuskan dan menahan rilis task. Jangan mengisi atau
menyarankan angka. Kolom yang tidak disentuh tidak ikut dikirim; mengosongkan nilai yang sudah ada mengirim `null` dan memerlukan
konfirmasi. Daftar negara menampilkan nilainya atau "belum diisi".

## 4a. Pemrosesan (C5, FR-C-96)

Tab ketiga di menu yang sama. Daftar terbuka pada status Gagal. Tiap baris memuat jenis pekerjaan, status, ID rekaman, jumlah
percobaan, dan galat terakhir. "Antrekan lagi" hanya ada pada pekerjaan gagal dan meminta alasan yang masuk log audit. Teksnya ada di
`apps/web/workspace/CaptureProcessingView.tsx`; layar jadinya (0c6ca4a) sudah ditinjau dan menjadi acuan.

## 4b. Ponsel, Model AI, dan Teks panduan (C6, C7)

Teks layarnya ada di `CaptureDevicesView.tsx`, `CaptureModelsView.tsx`, dan `CapturePromptsView.tsx`. Aturan yang mengikat:

- **Ponsel** hanya untuk Super Admin. Sinyal adalah alasan memeriksa, bukan bukti. Konfirmasi pencabutan menyebut model, akun, dan
  waktu terdaftar, karena banyak ponsel bermodel sama. Konfirmasi juga menjelaskan bahwa kontributor dapat masuk lagi dan
  mendaftarkan ponsel itu; pendaftaran barunya diberi tanda. Mencabut ponsel tidak memblokir akun.
- **Model AI**: layar selalu menyatakan bahwa menerbitkan bundel tidak menyalakan deteksi.
- **Teks panduan**: menerbitkan berarti menyetujui kedua bahasa. Draf awal ada di CAPTURE_SCREEN_STATES.md §7.2.
- Di bawah 640 px, tombol sebuah baris pindah ke bawah teksnya.

## 4c. Aturan kualitas dan bukti pemeriksaan otomatis (C10)

Teks layarnya ada di `CaptureQualityViews.tsx` dan `CaptureEvidence.tsx`. Aturan yang mengikat:

- Pemeriksaan hanya memberi saran. Tidak ada angka bawaan atau angka yang disarankan; batas yang belum diputuskan tertulis begitu.
- `hard` ditulis "pemeriksaan wajib" / "required check", bukan "ketat" / "strict", karena bedanya terletak pada akibatnya, bukan pada
  besar batasnya. Pilihan di "Bila gagal" menjelaskan akibat itu: menerima rekaman perlu toleransi yang ditulis peninjau.
- Selama server menyembunyikan hasil, layar tinjauan mengatakannya dan tidak menampilkan kelasnya.
- Kode alasan yang tidak dikenal tidak ditampilkan mentah.

## 5. Teks

### 5.1 Task

| Tempat | English | Indonesia |
|---|---|---|
| Judul bagian | Capture tasks | Task Capture |
| Penjelasan | A released task is visible to eligible contributors in the EgvoX Capture app. | Task yang dirilis dapat dilihat kontributor yang memenuhi syarat di aplikasi EgvoX Capture. |
| Kosong | No Capture tasks yet | Belum ada task Capture |
| Buat | Create draft task | Buat draf task |
| Perlu profil | Publish a recording profile first. | Terbitkan profil rekam lebih dulu. |
| Salin | Copy as new draft | Salin sebagai draf baru |
| Draf tetap | A saved draft cannot be edited. Check it before you save. | Draf yang tersimpan tidak dapat diubah. Periksa sebelum menyimpan. |
| Simpan | Save draft | Simpan draf |
| Sumber | Source | Sumber |
| Pilihan sumber | Work Order / Official Project work package | Work Order / Paket kerja Official Project |
| Versi ikatan | Bound specification version {version} | Versi spesifikasi terikat {version} |
| Judul task | Title shown to contributors | Judul yang dilihat kontributor |
| Tujuan | Why this video is recorded | Tujuan video ini direkam |
| Langkah | Steps in order | Langkah berurutan |
| Kriteria | Acceptance criteria | Kriteria penerimaan |
| Objek | Required objects, from the profile | Objek wajib, dari profil |
| Kuota | Total recordings / Recordings per contributor | Jumlah rekaman / Rekaman per kontributor |
| Waktu | Opens / Closes ({timezone}) | Dibuka / Ditutup ({timezone}) |
| Negara | Allowed countries | Negara yang diizinkan |
| Negara belum siap | Documents or minimum age missing | Dokumen atau usia minimum belum ada |
| Reservasi | Reservation time limit | Batas waktu reservasi |
| Tertahan | Held: {held} of {total} | Tertahan: {held} dari {total} |
| Jendela lewat | The closing date has passed. Copy this task to use it again. | Tanggal tutup sudah lewat. Salin task ini untuk memakainya lagi. |
| Tersimpan | Draft saved. | Draf disimpan. |

### 5.2 Hak, rilis, dan pencabutan

| Tempat | English | Indonesia |
|---|---|---|
| Judul | Rights checklist | Daftar periksa hak |
| Status server | Verified by the system / Missing | Terbukti di sistem / Belum ada |
| `purpose_recorded` | Purpose is written in English and Indonesian | Tujuan tertulis dalam bahasa Inggris dan Indonesia |
| `contributor_consent_ready` | Consent document is published for every country | Dokumen persetujuan terbit untuk setiap negara |
| `bystander_rules_ready` | Procedure covers other people in view | Prosedur mengatur orang lain yang terekam |
| `prohibited_scenes_ready` | Prohibited scenes and minimum age are set for every country | Adegan terlarang dan usia minimum ada untuk setiap negara |
| `audio_policy_decided` | Audio is set to on or off | Audio ditetapkan hidup atau mati |
| `retention_ready` | Retention policy is approved | Kebijakan retensi disetujui |
| `training_permission_recorded` | I checked that the terms state whether AI training is allowed | Saya sudah memeriksa bahwa term menyatakan boleh atau tidaknya pelatihan AI |
| `export_scope_recorded` | I checked that the terms state who may receive the videos | Saya sudah memeriksa bahwa term menyatakan siapa yang boleh menerima video |
| Rilis | Release task | Rilis task |
| Konfirmasi rilis | Release "{title}"? Eligible contributors can take it as soon as it opens. | Rilis "{title}"? Kontributor yang memenuhi syarat dapat mengambilnya begitu task dibuka. |
| Dirilis | Task released. | Task dirilis. |
| Cabut | Revoke task | Cabut task |
| Konfirmasi cabut | Revoke "{title}"? About {held} open reservations end now. Submitted recordings are kept. This cannot be undone. | Cabut "{title}"? Sekitar {held} reservasi terbuka langsung berakhir. Rekaman yang sudah dikirim tetap disimpan. Tindakan ini tidak dapat dibatalkan. |
| Alasan | Reason (5 to 500 characters) | Alasan (5 sampai 500 karakter) |
| Dicabut | Task revoked. | Task dicabut. |

### 5.3 Profil

| Tempat | English | Indonesia |
|---|---|---|
| Judul | Recording profiles | Profil rekam |
| Penjelasan | Video settings and phone limits, signed by the server when published. | Pengaturan video dan batas ponsel, ditandatangani server saat diterbitkan. |
| Kosong | No recording profiles yet | Belum ada profil rekam |
| Buat / versi baru | Create profile / Create new version | Buat profil / Buat versi baru |
| Kunci | Profile key | Kunci profil |
| Resolusi | Minimum width / Minimum height | Lebar minimum / Tinggi minimum |
| Orientasi | Landscape / Portrait | Mendatar / Tegak |
| Durasi | Shortest recording / Longest recording | Rekaman terpendek / Rekaman terpanjang |
| Audio | Not decided / Off / On | Belum diputuskan / Mati / Hidup |
| Audio belum | Choose on or off before you publish. | Pilih hidup atau mati sebelum menerbitkan. |
| Sensor | Record motion sensor data | Rekam data sensor gerak |
| Pemasangan | Head / Chest / Glasses / Handheld / Other | Kepala / Dada / Kacamata / Dipegang / Lainnya |
| Batas persiapan | Limits before recording | Batas sebelum merekam |
| Batas kosong | Leave empty to show the reading without blocking. | Kosongkan untuk menampilkan nilainya tanpa menahan. |
| Isi batas | Free storage (GB) / Battery (%) / Highest phone temperature | Penyimpanan kosong (GB) / Baterai (%) / Suhu ponsel tertinggi |
| Kunci objek | Required object keys | Kunci objek wajib |
| Deteksi | Object detection and voice guidance are not available yet. | Deteksi objek dan panduan suara belum tersedia. |
| Upload | Wi-Fi only / Any network, with contributor consent | Hanya Wi-Fi / Jaringan apa pun, dengan izin kontributor |
| Terbitkan | Publish and sign | Terbitkan dan tanda tangani |
| Konfirmasi | Publish {key} version {version}? It cannot be changed afterwards. | Terbitkan {key} versi {version}? Setelah itu profil tidak dapat diubah. |
| Terbit | Profile published. | Profil diterbitkan. |

### 5.4 Negara dan galat

| Tempat | English | Indonesia |
|---|---|---|
| Kolom usia | Minimum age for Capture contributors | Usia minimum kontributor Capture |
| Bantuan | Empty means not decided. Tasks for this country cannot be released. | Kosong berarti belum diputuskan. Task untuk negara ini tidak dapat dirilis. |
| Daftar negara | Capture age: {age} / Capture age: not set | Usia Capture: {age} / Usia Capture: belum diisi |
| Kosongkan | Clear the minimum age for {country}? New tasks for this country cannot be released. | Kosongkan usia minimum untuk {country}? Task baru untuk negara ini tidak dapat dirilis. |
| `rights_gate_incomplete` | Some rights items are still missing. | Masih ada butir hak yang belum terpenuhi. |
| `profile_specification_mismatch`, `fields` berisi | The profile does not match the specification: {fields}. | Profil tidak cocok dengan spesifikasi: {fields}. |
| `profile_specification_mismatch`, `fields` kosong | The specification changed. Copy this task to a new draft. | Spesifikasi berubah. Salin task ini ke draf baru. |
| `owner_decision_unset` | Some values are not decided yet: {fields}. | Ada nilai yang belum diputuskan: {fields}. |
| `profile_invalid` | Check these fields: {fields}. | Periksa kolom ini: {fields}. |
| `feature_not_available` | Detection and voice guidance cannot be enabled yet. | Deteksi dan panduan suara belum dapat diaktifkan. |
| `signing_unavailable` | Publishing is not available yet because the signing key is not set up. | Belum dapat diterbitkan karena kunci tanda tangan belum disiapkan. |
| MFA | Verify with your authenticator app, then try again. Your entries are kept. | Verifikasi dengan aplikasi autentikator, lalu coba lagi. Isian Anda tetap tersimpan. |

`{fields}` memakai label kolom di layar, bukan `path` atau kunci mentah. Galat lain memakai pesan server.

## 6. Aksesibilitas

- Setiap kolom punya label tetap, bukan hanya placeholder. Galat dihubungkan dengan kolomnya (`aria-describedby`).
- Status memakai ikon dan teks. Hasil aksi memakai `role="status"`, galat memakai `role="alert"` (sudah ada di `Notice`).
- Tombol pindah urutan punya nama, misalnya "Pindahkan langkah 2 ke atas" / "Move step 2 up".
- Dialog konfirmasi menahan fokus, dapat ditutup dengan Escape, dan mengembalikan fokus ke tombol asal.
- Lebar 375 px: formulir satu kolom, tanpa gulir samping di halaman.
