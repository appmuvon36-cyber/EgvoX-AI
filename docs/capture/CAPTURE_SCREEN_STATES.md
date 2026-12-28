# EgvoX Capture: alur layar dan state

- Versi 1.0, 27 Desember 2026. Turunan `CAPTURE_UI_UX_SPEC.md`; bila berbeda, spesifikasi itu yang berlaku kecuali pada §2.
- Acuan bersama Android dan iOS. Teks: `packages/design-system/capture/strings.json`. Token: `packages/design-system/capture/tokens.json`.
- Rancangan visual 34 layar (privat milik owner): <https://claude.ai/artifact/39tjTx95pMsZn91gfTUtqx>. Datanya contoh.
- Kolom **Fase** adalah fase paling awal layar boleh dibangun. Dokumen ini tidak mengotorisasi fase apa pun.

---

## 1. Alur utama

```text
Splash → Masuk → (Kode MFA) → Registrasi perangkat → Beranda
Beranda → Task → Detail task → Ambil task (reservasi) → Consent/SOP → Unduh bundle → Pemeriksaan ponsel
  → Izin kamera (mikrofon bila task merekam audio) → Tutorial headstrap (pertama kali) → Persiapan rekam → Rekam
Rekam → Simpan dan enkripsi → Tinjau → Kirim → Produksi/Upload → Produksi/Status → Diterima | Revisi | Ditolak
Diterima → Pendapatan → Tarik dana (workflow payout yang sudah ada)
Revisi → Detail status → Persiapan rekam
```

- Consent berada **setelah** reservasi, karena `GET /capture/tasks/{id}/bundle` menolak dengan `capture_acknowledgement_required`.
- Tab **Rekam** membuka Persiapan bila ada reservasi `HELD` atau `ACTIVE`. Tanpa reservasi, tampilkan `record_no_task_*`; jangan membuka kamera.
- Izin diminta tepat sebelum dibutuhkan. Notifikasi diminta setelah rekaman pertama terkirim, bukan saat login.
- Tombol kembali saat merekam memunculkan konfirmasi stop. Rekaman tidak pernah berhenti atau berjalan diam-diam.

---

## 2. Temuan pada spesifikasi dan penyelesaiannya

| # | Temuan | Penyelesaian di rancangan |
|---|---|---|
| U1 | §2.3 meminta teks putih ≥ 4,5:1 di kedua ujung gradasi. Putih di `teal700` 4,79:1, tetapi di `teal500` hanya 2,46:1 | `teal700` ditahan sampai 70%, baru menuju `teal500`. Teks dan ikon tidak boleh melewati 70%. Skrip token menolak pelanggaran |
| U2 | Merah rekam di atas `neutral.950` hanya 2,50:1, di bawah 3:1 untuk indikator | Titik REC diberi cincin putih dan selalu disertai teks REC serta timer |
| U3 | Putih di atas `orange600` 2,49:1 | Ikon dan teks di atas oranye memakai `neutral.950` (6,55:1) |
| U4 | `teal700` di atas `neutral.100` 4,48:1, sedikit di bawah 4,5:1 | Tautan dan label tab diletakkan di permukaan putih |
| U5 | §4.A meminta logo di atas gradasi. PRD §14.3 melarang artwork teal di latar gelap, dan varian putih belum ada di repo | Logo resmi di atas bidang putih. Dapat diganti bila owner menyediakan master monokrom putih |
| U6 | Wireframe menampilkan "Langkah 2/5", tetapi tidak ada sumber yang mengetahui langkah saat ini selama deteksi nonaktif | Layar bawaan menampilkan durasi dan target. Langkah tidak ditampilkan sampai ada sumber yang sah |
| U7 | Kartu task di spesifikasi menampilkan imbalan per unit dan sisa slot. Kontrak C1 mengirim nilai kotor untuk seluruh volume, dan slot berarti sisa rekaman kontributor itu sendiri | Tampilkan nilai, basis, dan volume dengan label "Estimasi sebelum biaya". Slot ditulis "Sisa rekaman". Klien tidak menghitung tarif per unit |
| U8 | Ponsel terpasang di kepala saat merekam, sehingga layar tidak terlihat dan suara belum boleh aktif (OD-C1) | Layar rekam mendatar. Hitung mundur 10 detik dengan haptik sebelum rekam (FR-C-27, disetujui owner 2026-12-27) |
| U9 | Spesifikasi §4.D meminta contoh gambar. Kontrak `Task` mengirim `purpose`, tetapi tidak mengirim gambar | "Tujuan" memakai `purpose` dan dibuka lebih dulu. Gambar tidak ditampilkan |
| U10 | Resolusi dan fps hanya ada di profil bertanda tangan, yang baru diterima bersama bundle | Sebelum bundle, "Durasi dan format video" hanya berisi durasi. Format ditambahkan setelah bundle terverifikasi |
| U11 | `GET /capture/tasks` tidak menerima parameter filter | Filter bekerja di klien, dan baru aktif setelah semua halaman (`cursor`) dimuat, supaya "tidak ada yang cocok" selalu benar |
| U12 | Persiapan ada di C3, perekam baru di C4 | Di C3 daftar periksa tampil dengan `preflight_recording_unavailable`, tanpa tombol rekam, rekam uji, atau konfirmasi tangan (belum ada preview) |
| U13 | Aturan dapat dibaca sebelum reservasi, sedangkan `POST /capture/tasks/{id}/consent` baru dapat dikirim sesudahnya | Dokumen dan prosedur dapat dibuka dari detail task. Kotak centang hanya ada di layar consent |

---

## 3. Aturan umum semua layar

| State | Tampilan | Larangan |
|---|---|---|
| Memuat | Di bawah 300 ms tanpa indikator; setelah itu skeleton sesuai bentuk isi dan `status_loading` untuk pembaca layar | Spinner tanpa label |
| Kosong | Judul, satu kalimat, dan aksi bila ada. Hanya setelah server menjawab daftar kosong | Menyatakan "belum ada data" ketika permintaan gagal atau API belum ada |
| Belum ada API | `feature_unavailable_*` (tab Task, Produksi, Pendapatan pada C2) | Angka nol, kartu kosong |
| Offline dengan cache | Banner `status_offline_*` berisi waktu data; isi tetap terbaca | Saldo lama tanpa waktu |
| Gagal | `error_network_*` atau `error_server_*` dengan `request_id`, tombol `action_retry` | Kode teknis mentah |
| Sesi berakhir | `session_expired_*`, lalu kembali ke layar asal setelah masuk | Menghapus rekaman lokal |
| Perangkat dicabut | `device_revoked_*`, hanya aksi masuk dan Bantuan | Menampilkan data cache |

- Isi layar Task, rekaman, dan Pendapatan disembunyikan dari pengalih aplikasi (SEC-APP-8).
- Teks task, SOP, dan alasan dari server ditampilkan sebagai teks biasa (SEC-API-9).
- Waktu ditampilkan dalam zona waktu pengguna; uang diformat dari minor unit dan kode mata uang.
- Satu gradasi per layar. Mode gelap mengikuti sistem; layar rekam selalu gelap.

---

## 4. Inventaris layar

### 4.1 Masuk dan akun

| Layar | Fase | Data | State khusus |
|---|---|---|---|
| Splash | C2 | Lokal | Konfigurasi hilang: `config_missing_*`. Versi lama: `app_update_required_*` |
| Masuk | C2 | Supabase Auth | Kosong, format email, tidak cocok, email belum dikonfirmasi, terlalu banyak percobaan, tanpa koneksi |
| Kode MFA | C2 | Supabase Auth | Hanya bila akun memiliki faktor MFA. Kode salah mengosongkan kolom dan mengembalikan fokus |
| Registrasi perangkat | C2 | `POST /capture/devices` | Berjalan, gagal dengan coba lagi, dicabut. Hasil integritas tidak ditampilkan sebagai tuduhan |
| Edukasi izin | C3 | OS | Belum ditanya, ditolak (`permission_denied_body` + buka pengaturan), dibatasi |
| Tutorial headstrap | C3 | Aset aplikasi | 3 langkah, dapat dilewati, dapat dibuka lagi dari Bantuan. **Foto asli belum tersedia** |
| Pemeriksaan ponsel | C3 | Bundle + kapabilitas | Lulus atau tidak per butir; satu gagal menahan task itu saja, dengan aksi pilih task lain atau `task_release`. Dijalankan setelah bundle terverifikasi (`compat_progress`) |
| Verifikasi identitas | C2 | `GET /verification/status` | Delapan status `verification_*`. Unggah dokumen dilanjutkan di Web |
| Profil dan pengaturan | C2 | Profil + lokal | Baris jaringan dan penyimpanan mulai C5, panduan suara mulai C7 |
| Perangkat | C2 | `/capture/devices` | Perangkat ini ditandai; pencabutan memakai konfirmasi bernama |
| Ponsel yang disarankan | C2 | `/capture/phone-models` | Lihat §4.1.1 |
| Keluar | C2 | Lokal | Mulai C5, bila ada rekaman tertunda: `signout_open_uploads` sebagai aksi utama, `signout_delete` sebagai aksi merah |
| Masuk lagi dengan rekaman tertunda | C5 | Lokal + server | Setelah sesi berakhir tanpa konfirmasi hapus: akun yang sama melihat `pending_restored_*` setelah server mengizinkan perangkat. Akun lain **tidak diberi tahu apa pun**, termasuk jumlah atau ruang yang terpakai |

#### 4.1.1 Pengenalan ponsel dan daftar ponsel (FR-C-07)

Daftar ini saran. Yang menentukan boleh atau tidaknya merekam tetap pemeriksaan ponsel di task (§4.2). Jangan memakai kata "tidak
didukung" untuk ponsel yang tidak ada di daftar.

| `Device.phone_model` | Layar Perangkat, baris ponsel ini |
|---|---|
| Tidak dikirim (server belum punya daftar) | Seperti sekarang: `model`. Semua bagian daftar ponsel disembunyikan |
| `null` | `model`, lalu `phone_not_listed` |
| `known` | `brand` dan `name`. Tanpa lencana, tanpa penilaian |
| `recommended` | `brand` dan `name`, lencana `phone_recommended`, `camera_note`, lalu sumbernya |

- Sumber: `team_tested` memakai `phone_source_tested`; semua nilai lain `phone_source_published`. Kata "teruji" tidak dipakai di tempat lain.
- Bila `name` sudah diawali `brand`, `brand` tidak diulang. Ponsel lain di layar Perangkat hanya memakai namanya, tanpa lencana.
  Konfirmasi pencabutan juga memakai nama itu.
- Kartu "Ponsel ini terdaftar" di Beranda Android menambah nama ponsel, tanpa lencana atau catatan. iOS tidak punya kartu itu dan
  tidak perlu menambahnya.
- `phones_action` membuka daftar dari dua tempat: layar Perangkat, dan layar pemeriksaan ponsel di bawah `compat_blocked`.
- Layar daftar: `phones_title`, `phones_body`, lalu pilihan `phones_android` dan `phones_iphone`. Pilihan awal mengikuti ponsel ini.
  Dikelompokkan per merek menurut urutan server; tiap baris memuat nama, `camera_note`, dan sumber. Ponsel ini ditandai
  `settings_device_this`. Platform tanpa isi menampilkan `phones_empty`.
- Tidak ada tautan toko, harga, atau gambar ponsel.

### 4.2 Beranda dan task

| Layar | Fase | Data | State khusus |
|---|---|---|---|
| Beranda | C3, bertambah C5/C10/C11 | `/capture/tasks`, `/capture/recordings`, `/capture/earnings/summary` | Setiap kartu hanya muncul bila datanya ada. Ringkasan saldo baru muncul di C11 |
| Daftar task | C3 | `GET /capture/tasks` | 3 skeleton, kosong, kosong karena filter (`tasks_filtered_empty_title` + hapus filter), gagal |
| Detail task | C3 | `GET /capture/tasks/{id}` | Lihat §4.2.1 dan §4.2.2 |
| Consent | C3 | SOP + `GET /global/legal/{kind}` | Lihat §4.2.3 |

Urutan C3: ambil task (reservasi) → consent → bundle → pemeriksaan ponsel → persiapan. Consent dilewati bila `consent.accepted`
sudah `true`. Kartu "Task aktif" di Beranda hanya muncul bila ada reservasi `HELD` atau `ACTIVE`.

#### 4.2.1 Bagian detail task dan sumber datanya

| Bagian | Field | Bila kosong |
|---|---|---|
| Ringkasan | `category.label_en`/`label_id`, durasi, `mounting` | Kategori `null` tidak ditulis |
| Durasi | `min_duration_ms`, `max_duration_ms` | `task_duration_range`, atau `task_duration_exact` bila keduanya sama |
| Lokasi | `allowed_countries` | Nama negara dari OS, bukan tabel di aplikasi |
| Imbalan | `reward` | Nilai, basis, dan volume apa adanya; tidak dihitung per unit (U7) |
| Tujuan, langkah, objek, kriteria | `purpose`, `steps`, `required_objects`, `acceptance_criteria` | Bagian disembunyikan |
| Prosedur | `sop` | Bagian disembunyikan. Teks biasa, tidak dirender sebagai markup |
| Yang dilarang direkam | `consent.prohibited_scenes_document` | `consent_legal_missing_*`. Aplikasi tidak membawa daftar bawaan (OD-C5) |
| Audio | `audio` | Selalu tampil: `task_audio_off` atau `task_audio_on` |

#### 4.2.2 Keadaan task dan reservasi

| Kondisi | Teks | Aksi |
|---|---|---|
| Belum ada reservasi | `task_slots_left`, `task_deadline` | `task_take`, lalu `task_take_progress` |
| `window_start` belum lewat | `task_opens`, `task_not_open_body` | `task_take` nonaktif |
| `ineligible_reasons` tidak kosong | `ineligible_title` dan semua alasan sebagai daftar, lihat §4.2.4 | `task_take` nonaktif |
| Dokumen atau `minimum_age` `null` | `consent_legal_missing_*`, atau `consent_age_missing_body` bila hanya usia yang belum ada | `task_take` nonaktif: reservasi yang tidak dapat dilanjutkan hanya menahan waktu |
| `HELD`/`ACTIVE`, ponsel ini | `home_reservation_left` | `task_prepare`; `task_release` dengan konfirmasi hanya saat `HELD` |
| `HELD`, `device_id` ponsel lain | `task_reserved_other_device_title`, `task_reserved_other_device_body` | `task_release` dengan konfirmasi. Mengambil ulang tanpa melepas tidak memindahkan reservasi |
| `ACTIVE`, `device_id` ponsel lain | `task_reserved_other_device_title`, `task_reserved_other_device_active_body` | Tidak ada |
| `EXPIRED` | `error_reservation_expired` | `task_take` bila `slots_remaining` > 0 |
| `REVOKED_BY_OPS` | `task_stopped_*`, menggantikan alasan `window_not_open` yang ikut dikirim | `record_no_task_action` |
| `RELEASED_BY_USER`, `SUBMITTED`, `CLOSED` | Tanpa banner; sama dengan belum ada reservasi | `task_take` bila `slots_remaining` > 0 |
| Offline | Cache dengan waktunya dan `task_offline_check` | Ambil, lepas, dan setujui nonaktif |

Sisa waktu dihitung dari `expires_at` server. Setelah nol, layar memuat ulang dari server dan tidak menyimpulkan statusnya sendiri.
Task yang kedaluwarsa atau dicabut saat ponsel offline tidak dapat dimulai (FR-C-17).

#### 4.2.3 Consent

| Kondisi | Tampilan |
|---|---|
| Siap | `sop.body` sebagai teks biasa dengan `consent_sop_version`; dua dokumen negara (`consent_documents`) dengan judul dan versi dari server; dua kotak centang yang selalu mulai kosong: `consent_checkbox` dan `consent_age_checkbox` |
| Usia | `{age}` diisi `consent.minimum_age`. Angka tidak pernah ditulis di aplikasi atau berkas teks |
| Menyimpan | `consent_progress`; tombol nonaktif |
| 409 `consent_outdated`, atau `id` dokumen dari `GET /global/legal/{kind}` berbeda dari `Task.consent` | Muat ulang task, tampilkan `consent_changed_*`, kosongkan kedua kotak |
| Dokumen atau `minimum_age` `null`, atau dokumen 404 | `consent_legal_missing_*`; bila hanya usia yang belum ada, isinya `consent_age_missing_body`. Tidak ada kotak centang atau tombol setuju. Aksi: pilih task lain atau lepaskan reservasi. Jangan menulis teks pengganti (OD-C5) |
| Gagal karena jaringan | `error_network_*`. Tidak boleh disamakan dengan dokumen belum terbit |

Dokumen diminta dengan `kind` `capture_consent` dan `capture_prohibited_scenes`, memakai negara dan bahasa dari `Task.consent`.

#### 4.2.4 Alasan belum dapat mengambil task

| `ineligible_reasons` | Teks | Aksi |
|---|---|---|
| `identity_not_verified` | `ineligible_identity_not_verified` | `home_check_verification` |
| `country_not_set` | `ineligible_country_not_set` | Tidak ada; dilengkapi di Web |
| `country_not_allowed`, `work_order_not_active`, `specification_changed`, `specification_incompatible` | `ineligible_<alasan>` | Tidak ada |
| `window_not_open` | `task_opens` dan `task_not_open_body` bila `window_start` di depan; selain itu `ineligible_window_not_open` | Tidak ada |
| Tidak dikenal | `error_task_not_eligible` | Tidak ada |

`error.details.reasons` pada `task_not_eligible` dipetakan dengan tabel yang sama.

### 4.3 Persiapan dan rekam

| Layar | Fase | Data | State khusus |
|---|---|---|---|
| Persiapan | C3 (checklist), C4 (rekam uji) | Capture Profile + sensor | Batas `preflight` yang tidak dikirim profil hanya informasi dan **tidak pernah menahan**. Posisi headstrap dikonfirmasi pengguna selama deteksi nonaktif |
| Hitung mundur | C4 | Lokal | 10 detik (FR-C-27). Dapat dibatalkan atau dilewati. State tetap `PREFLIGHT_PASSED`; tidak ada video yang ditulis. Haptik setiap detik pada 3 detik terakhir |
| Rekam | C4 | Lokal | Bawaan tanpa kotak objek dan suara, menampilkan `record_guidance_off` |
| Rekam dengan panduan | C6/C7 | Profil + katalog prompt | Terkunci sampai OD-C1. Teks peringatan berasal dari katalog, bukan `strings.json` |
| Terjeda | C4 | Lokal | Satu teks per `reason`: lihat §6. Selalu menyebut durasi yang tersimpan |
| Tinjau | C4 | Lokal | Menyimpan, siap, berkas rusak, buang dengan konfirmasi. Setelah server menerima semua berkas, rekaman tidak dapat dibuang |

Aturan layar C4:

- **"Mulai rekam" nonaktif:** alasannya tertulis tepat di atas tombol (`preflight_blocked_*`), bukan hanya di daftar yang dapat
  tergulir. Bila ada beberapa, tampilkan yang pertama menurut urutan daftar; daftar tetap memuat semuanya.
- **Hitung mundur:** angkanya terbaca dari jarak lengan, 144 dp/pt dan tidak ikut membesar dengan ukuran teks. Pada layar
  mendatar, angka di kiri, teks dan dua tombol di kanan.
- **Rekaman gagal tanpa bagian tersimpan:** `record_failed_empty_body`, bukan `record_failed_body` dengan 00:00. "Rekam ulang"
  langsung kembali ke persiapan tanpa `review_discard_*`, karena tidak ada video yang dihapus.
- **`review_send_later`:** hanya sampai C5. Setelah itu diganti tombol utama `review_send`.

**Batas ukuran video** (`Bundle.max_video_bytes`, C5). Aplikasi memperkirakan durasi terpanjang dari bit rate, lalu:

| Perkiraan | Tampilan |
|---|---|
| Sama dengan atau lebih dari `max_duration_ms` | Tidak ada teks tambahan |
| Di antara minimum dan maksimum | `preflight_max_length` di layar persiapan, sebagai informasi. `{max}` pada `record_target` memakai batas ponsel ini |
| Kurang dari `min_duration_ms` | "Mulai rekam" nonaktif dengan `preflight_blocked_length`, didahulukan dari alasan lain. Aksi: `record_no_task_action` dan `phones_action` bila daftar ponsel tersedia |

Durasi di `preflight_max_length` dan `{max}` dibulatkan ke bawah, supaya tidak menjanjikan lebih. Bila rekaman berakhir karena batas ini,
layar Tinjau terbuka seperti biasa dengan `review_ended_size` sebagai informasi, bukan galat. Pembaca layar mengumumkannya.

#### 4.3.1 Pendaftaran rekaman ditolak

`POST /capture/recordings` dikirim setelah rekaman selesai, jadi videonya sudah ada di ponsel. Penolakan apa pun
**tidak menghapus video**. Video hanya terhapus lewat `review_discard_action` dengan konfirmasi `review_discard_*`.

| Kode | Teks | Aksi |
|---|---|---|
| 409 `slot_already_recorded` | `error_slot_already_recorded`. Jangan mengulang otomatis: slot baru terbuka lagi bila rekaman sebelumnya perlu direvisi, ditolak, diblokir kebijakan, atau gagal diproses | `review_keep`, `review_discard_action` |
| 403 `task_not_eligible` | Semua alasan dari `error.details.reasons` menurut tabel §4.2.4, dengan `error_task_not_eligible` bila daftarnya kosong atau tidak dikenal | Aksi di tabel §4.2.4, `review_keep`, `review_discard_action` |

### 4.4 Produksi dan pendapatan

| Layar | Fase | Data | State khusus |
|---|---|---|---|
| Upload | C5 | Antrean lokal + `/capture/recordings` | Tujuh status spesifikasi §4.H |
| Status | C10 | `GET /capture/recordings` | Lihat §5 |
| Detail status | C10 | `GET /capture/recordings/{id}` | Alasan memakai `label_en`/`label_id` dari `GET /qa/reason-codes`; kode tak dikenal memakai label server, bukan kode mentah |
| Pendapatan | C11 | `/capture/earnings/summary`, `/capture/earnings` | Lihat §5.2 |
| Tarik dana | C11 | `/payments/{region}/payouts` (sudah ada) | Lihat §5.3 |

Aturan C5:

- `review_send_note` tampil di atas `review_send`. Setelah server mencatat rekaman, `review_retake` hilang. `review_discard_action`
  tetap ada sampai server menerima semua berkas; lihat §4.4.1. Bila server menolak pencatatan, §4.3.1 berlaku.
- Judul kartu upload: `upload_item_title` dengan `{date}` tanggal dan `{time}` **jam mulai rekam**. Durasi berada di baris sendiri
  dengan label `review_duration`, supaya tidak terbaca sebagai jam.
- Rekaman yang selesai tetapi belum dikirim ikut tampil dengan `upload_state_unsent` dan tombol `review_title`.
- `slot_already_recorded` dan `task_not_eligible` memakai lencana `upload_state_unsent`, bukan `upload_state_retry`. Aksinya
  `upload_retry` (manual) dan `review_discard_action`.
- Berkas ponsel rusak **sebelum** server mencatat: `review_integrity_failed` dan `review_discard_action`. **Sesudah** server mencatat:
  lencana `upload_state_unsendable`, `upload_damaged_discard_body`, dan `review_discard_action` menurut §4.4.1. Tidak ada "Rekam
  ulang" atau "Ulangi upload". Selama rute discard belum tersedia di server, `upload_damaged_registered` dan tombol Bantuan tetap dipakai.
- Server mengakhiri rekaman tanpa memverifikasinya (`REJECTED`, `POLICY_BLOCKED`, atau `PROCESSING_FAILED` dengan
  `sha256_verified` = false): lencana `upload_state_unsendable`, `upload_ended_body`, dan `review_discard_action` dengan konfirmasi
  biasa. "Buang" di sini hanya lokal, tanpa memanggil server. Alasannya tidak disebut sebelum C10, dan kartu tidak
  menjanjikan slot baru; layar task yang menunjukkan apakah task dapat diambil lagi.
- Kartu antrean di Beranda: `upload_state_retry` hanya bila ada rekaman yang memang punya tombol `upload_retry`. Bila semua yang
  gagal tidak dapat dikirim lagi, lencananya `upload_state_unsendable`.
- `upload_send_before` di Tinjau berada tepat di atas `review_send_note`, dalam area tombol, supaya terlihat tanpa menggulir.
  Warnanya teks sekunder di kedua platform.
- Tab Produksi berisi `production_segment_upload` (antrean ponsel ini) dan `production_segment_status` (riwayat server).
- Sampai C10, status server memakai `upload_state_uploaded` dan `upload_state_server_check` saja. Hasil QA tidak ditebak.

#### 4.4.1 Membuang rekaman yang sudah tercatat

Memakai `POST /capture/recordings/{id}/discard`, selama server belum menerima semua berkas.

| Keadaan | Tampilan |
|---|---|
| Menunggu, dijeda, atau `CHECKSUM_MISMATCH` | `review_discard_action` sebagai tombol terakhir; `reason` = `not_wanted` |
| Sedang mengunggah | Hanya `upload_pause`; jeda dulu, lalu "Buang" muncul |
| Berkas ponsel rusak | `review_discard_action`; `reason` = `local_file_damaged` |
| Konfirmasi | `review_discard_title`, `upload_discard_body`, `review_discard_action`, `review_keep`. Teks tidak menjanjikan bisa merekam ulang |
| Offline atau galat jaringan | `error_network_*`. Video lokal **baru dihapus setelah server menjawab 200** |
| 409 `recording_not_discardable` | `error_recording_not_discardable`, lalu muat ulang statusnya |
| Berhasil (`DISCARDED_BY_USER`) | Kartu hilang dari Upload. Tidak tampil di Status sebelum C10 |

#### 4.4.2 Masa tenggang 24 jam (FR-C-17, keputusan owner 2026-12-28)

Yang harus terjadi sebelum tenggat adalah pencatatan (`POST /capture/recordings`). Upload berkasnya boleh selesai sesudahnya.

| Keadaan | Tampilan |
|---|---|
| Belum tercatat, `Reservation.recording_accept_until` ada dan tidak `null` | `upload_send_before` di Tinjau dan di kartu Upload. Waktunya hanya untuk ditampilkan; server dapat menolak lebih awal bila slotnya sudah terpakai lagi |
| Belum tercatat, field itu tidak ada atau `null` | Tanpa kalimat tenggat. Aplikasi tidak menulis angka 24 jam dan tidak menghitungnya sendiri |
| Pencatatan dijawab 409 `reservation_expired` atau 410 `task_expired` | Lencana `upload_state_unsendable`, `upload_too_late_body`, `review_discard_action` (lokal). Bukan `error_reservation_expired` atau `error_task_expired`, karena keduanya tentang rekaman baru |
| Tenggat lewat menurut jam ponsel | Tetap kirim. Hanya server yang memutuskan terlambat, dan video tidak pernah dihapus otomatis |

---

## 5. Pemetaan status rekaman ke teks

| State kontrak | Teks | Aksi |
|---|---|---|
| `CREATED` | `upload_state_waiting` + alasan | Ubah jaringan bila menunggu Wi-Fi |
| `UPLOADING` | `upload_state_uploading` | Jeda |
| `UPLOADED` | `upload_state_verifying` | Tidak ada |
| `SERVER_REGISTERED` | `upload_state_uploaded`; "salinan dihapus" hanya bila `sha256_verified` = true dan berkas lokal memang sudah dihapus | Tidak ada |
| `CHECKSUM_MISMATCH` | `error_checksum_mismatch` | Ulangi upload |
| `SERVER_PROCESSING` | `production_step_processing` | Tidak ada |
| `QA_PENDING` | `production_step_qa` | Tidak ada |
| `REVIEW_REQUIRED` | `production_result_review` | Tidak ada |
| `ACCEPTED` | `production_result_accepted` | Tidak ada |
| `REVISION_REQUIRED` | `production_result_revision` | `review_retake` hanya bila `qa.record_again_until` terisi; sengketa |
| `REJECTED` | `production_result_rejected` | Sengketa bila ada keputusan QA; `review_retake` hanya bila `qa.record_again_until` terisi |
| `POLICY_BLOCKED` | `production_result_policy` | Sengketa bila ada keputusan QA; selain itu Bantuan |
| `PROCESSING_FAILED` | `production_result_failed` | Tidak menyalahkan pengguna; EgvoX yang mengulang |
| `DISCARDED_BY_USER` | `production_result_discarded` (C10) | Tidak ada |

State yang tidak dikenal menampilkan `production_step_active`, bukan galat.

### 5.1 Detail status dan QA (C10)

Data: `GET /capture/recordings/{id}`. Rekaman tidak masuk QA dengan sendirinya: kontributor yang mengirimnya.

**Linimasa** berisi empat langkah: `production_step_validation`, `production_step_processing`, `production_step_qa`, dan
`production_step_result`. Anotasi tidak ditampilkan, karena baru berjalan setelah QA menerima rekaman. "Review manusia" tidak
menjadi langkah sendiri, karena setiap keputusan QA dibuat manusia. Waktu hanya ditulis bila server memberikannya
(`submitted_at`, `decided_at`); selain itu `production_step_finished`.

Bila rekaman berakhir tanpa keputusan QA (`POLICY_BLOCKED`, `DISCARDED_BY_USER`), hanya langkah yang selesai dan `production_step_result`
yang tampil. Langkah yang dilewati tidak ditulis "Belum dimulai", karena tidak akan berjalan.

"Kirim ke QA" dan "Ajukan sengketa" boleh berupa layar tersendiri; pada teks 200% atau saat papan ketik terbuka, lembar terlalu sempit.
Tombol `settings_help` tampil di kartu alasan bila ada `production_reason_unknown`, atau `POLICY_BLOCKED` tanpa keputusan.

| Keadaan | Tampilan | Aksi |
|---|---|---|
| Belum dapat dikirim (`SERVER_REGISTERED` atau `SERVER_PROCESSING`, `can_submit` = false) | `production_checking_note` | Tidak ada |
| `can_submit` = true | Langkah QA memakai `production_submit_title`, lalu `production_submit_body` | `production_submit_action`, tombol utama |
| `review.status` = `submitted` | `production_submitted_at`, `production_review_due` | `production_withdraw_action` dengan konfirmasi |
| `review.status` = `in_review` | `production_result_review`, `production_review_due` | Tidak ada |
| `decision` = `accepted` | `production_result_accepted`. Nominal tidak ditampilkan sebelum C11 | Tidak ada |
| `decision` = `rework` | `production_result_revision`, alasan, sisa revisi | Lihat "Rekam ulang" di bawah; sengketa |
| `decision` = `rejected` | `production_result_rejected`, alasan, `production_rejected_final` | Sengketa |

**Kirim ke QA.** Satu pengiriman berisi satu rekaman, supaya tiap rekaman punya pendapatan sendiri (FR-C-71). Data berasal dari
`GET /work-orders/{id}/qa`.

| `terms.unit_basis` | Isi pengiriman | Tampilan |
|---|---|---|
| `count`, `duration` | Hanya rekaman yang sedang dibuka | Tanpa kotak centang. Rekaman lain dikirim dari layar detailnya sendiri |
| `milestone` | Semua rekaman Capture dari Work Order itu yang ada di `eligible_files` | Daftar `production_submit_select` tanpa kotak centang, dengan `production_submit_together` |

File Marketplace di `eligible_files` tidak ditampilkan. Milestone: bila hanya satu yang `pending`, pakai langsung; bila lebih,
kontributor memilih tanpa pilihan bawaan. `production_submit_note` tampil di atas tombol. Kirim dengan `Idempotency-Key` yang sama saat
mencoba lagi.

**Alasan.** Judul `production_reason_title` hanya untuk keputusan `rework`; selain itu `production_reason_heading`, karena tidak ada yang
dapat diperbaiki. Sesudahnya label dari `GET /qa/reason-codes?include_inactive=true`. Parameter itu wajib,
karena kode yang dipasang server (misalnya `sidecar_invalid`) berstatus tidak aktif. `dispute_decision` memakai
`production_reason_dispute`; kode lain yang tidak ada di daftar memakai `production_reason_unknown`, bukan kode mentah. Catatan
peninjau ditampilkan apa adanya sebagai teks biasa, tanpa tautan aktif. Bukti memakai `production_evidence_at` atau, bila `at_ms`
`null`, `production_evidence_whole`. Tidak ada pemutar, karena salinan di ponsel sudah dihapus.

**Rekam ulang.** `review_retake` hanya tampil bila `record_again_until` terisi, bersama `production_record_again_until`. Yang direkam
ulang adalah seluruh video, bukan satu segmen, melalui layar persiapan dengan reservasi yang sama. Bila `null` pada
`REVISION_REQUIRED`, tampilkan `production_no_replacement`. `production_revisions_left` = `revision_limit` - `revisions_used`, dan
tidak ditampilkan bila `revision_limit` atau `record_again_until` `null`. Aplikasi tidak menghitung kelayakan sendiri.

**Sengketa** memakai `POST /qa/disputes` dengan `review_id` = `qa.review.id`, `item_ids` = [`qa.review.item_id`], kategori `rejection`
atau `rework_request`, dan alasan 20 sampai 4000 karakter. Satu batch hanya boleh punya satu sengketa terbuka. Terbuka berarti
setiap status selain `resolved` dan `withdrawn`.

| `qa.dispute` | Tampilan | Tombol sengketa |
|---|---|---|
| `null` | Tidak ada baris sengketa | Tampil bila batch `finalized` dan keputusannya `rework` atau `rejected` |
| Terbuka, `includes_recording` = true | `production_dispute_open` | Tidak ada |
| Terbuka, `includes_recording` = false | `production_dispute_other` | Tidak ada |
| Selesai, `includes_recording` = true | `production_dispute_closed` | Seperti baris `null` |
| Selesai, `includes_recording` = false | Tidak ada baris sengketa | Seperti baris `null` |

Pada status `evidence_requested` dan `decision_proposed` tambahkan `production_dispute_reply`, bila `includes_recording` = true. Menjawab
sengketa belum tersedia di aplikasi; tempatnya di web yang sudah ada.

**Daftar Status** menampilkan `task_title` sebagai judul dan `production_submit_title` pada rekaman dengan `can_submit` = true; rekaman
itu berada paling atas. `task_title`, `work_order_id`, dan `can_submit` bersifat opsional: bila server belum mengirimnya, judul
memakai waktu rekaman dan tidak ada tanda siap kirim.

**Hasil otomatis** tidak pernah ditampilkan, juga bila sebuah respons memuatnya (`technical_outcome`, `technical_results`).

| Galat | Tampilan |
|---|---|
| 409 saat mengirim, menarik, atau membuka sengketa | Muat ulang lebih dulu. Bila statusnya memang berubah: `production_status_changed` |
| 409 saat mengirim, dan `can_submit` tetap true setelah dimuat ulang | `production_submit_blocked`, misalnya karena spesifikasi perlu disetujui ulang atau Work Order belum didanai |
| "Rekam ulang" ditekan saat slot lain belum selesai | `production_other_slot_first`, sebelum layar persiapan dibuka. Belum ada video, jadi bukan `error_other_slot_open` |
| 409 `other_slot_open` saat mencatat rekaman | Lencana `upload_state_unsent`, `error_other_slot_open`, `upload_retry`, dan `review_discard_action`. Bukan `upload_state_retry` |
| Offline | Data terakhir dengan `error_network_title`. Mengirim ke QA, menarik, dan sengketa tidak diantrekan |

**Beranda.** `home_latest_qa` memuat paling banyak tiga keputusan terbaru dan hanya muncul bila ada keputusan.

### 5.2 Pendapatan (C11)

Semua nominal berasal dari server, dalam minor unit. Aplikasi tidak menjumlahkan wilayah atau mata uang, dan tidak menghitung tarif.
IDR ditulis tanpa desimal.

**Ringkasan** diulang untuk setiap isi `balances`, menurut urutan server. Judul mata uang hanya tampil bila isinya lebih dari satu.

| Bagian | Isi |
|---|---|
| `earnings_account` | `earnings_available` sebagai angka terbesar, `earnings_account_note`, lalu `earnings_in_progress` dan `earnings_paid` bila lebih dari nol. Tombol `earnings_withdraw` |
| `earnings_capture` | `earnings_pending` dan `earnings_approved`, masing-masing dengan `earnings_recordings`, nominal, dan `earnings_estimate_note` |

- Kedua bagian terpisah, karena yang pertama mencakup seluruh akun dan yang kedua hanya Capture. Jangan menjumlahkannya.
- `available_minor` di bawah nol: tampilkan minusnya dan `earnings_negative_note`.
- `recordings_without_amount` lebih dari nol: nominal bagian itu tidak ditampilkan sama sekali, diganti `earnings_without_amount`.
- Baris dengan `recordings` = 0 disembunyikan. Bila keduanya nol, bagian `earnings_capture` tidak tampil.

**Riwayat** (`earnings_history`): satu kartu per entri, terbaru di atas, dengan `earnings_more` bila ada `next_cursor`. Judulnya
`task_title`; bila `recordings` lebih dari satu, `earnings_recordings`. Di bawahnya tanggal, nominal `net_minor`, dan lencana. Entri
`adjustment` menambah `earnings_adjustment`.

| `status` | Lencana | Warna | Nominal |
|---|---|---|---|
| `released` | `earnings_status_released` | sukses | `net_minor` |
| `reversed` | `earnings_status_reversed` | peringatan | Diawali tanda minus |
| `release_waiting` | `earnings_status_waiting` | info | `net_minor` dengan `earnings_estimate_note` |
| `not_payable` | `earnings_status_not_payable` | netral | Tidak ada |

Warna netral: `textSecondary` di atas `surfaceMuted` dengan garis `borderSubtle`.

**Rincian** (`earnings_detail_title`) dibuka dengan mengetuk entri:

- `earnings_units` memakai `task_reward_basis` dan `units_milli`; tidak tampil bila `units_milli` = 0. `price_basis` yang tidak dikenal
  hanya menampilkan angkanya.
- `earnings_gross`, `earnings_deductions`, `earnings_net`. Untuk `reversal`, baris terakhir memakai `earnings_net_reversed`. Ketiganya
  tidak tampil bila `direction` = `none`.
- `reason` memakai `earnings_reason_{kode}`. Kode yang tidak dikenal memakai `earnings_reason_other` dengan tombol `settings_help`.
- Lebih dari satu rekaman: `earnings_shared_amount`. `batch_files` lebih banyak dari `recordings`: `earnings_other_files`.
- Tiap rekaman memuat judul dan status (§5). `earnings_view_decision` membuka detail status rekaman itu.

**Beranda** menampilkan `home_balance_available` dari isi pertama `balances`, dan membuka tab Pendapatan. Kartunya disembunyikan bila
`available_minor` = 0. Estimasi tidak ditampilkan di Beranda.

**State:** kosong `earnings_empty_*`, hanya untuk riwayat; ringkasan tetap tampil. Offline: data terakhir beserta waktunya
(`status_offline_body`), dan `earnings_withdraw` nonaktif. `earnings_referral` membuka program referral di web.

### 5.3 Tarik dana (C11)

Memakai `GET /payments/{region}/payouts/eligibility`, `GET .../payout-accounts`, dan `GET` serta `POST .../payouts`. Rekening ditambah
dan diubah hanya di web, dengan `verification_action_web`. Aplikasi tidak meminta nomor rekening.

`eligible` dari server yang menentukan. `reason` dan `notice` hanya berbahasa Inggris, jadi tidak ditampilkan. Bila `eligible` = false,
formulir diganti satu alasan menurut `reason_code`:

| `reason_code` | Teks |
|---|---|
| `nothing_payable` | `withdraw_block_nothing` |
| `payout_account_missing` | `withdraw_block_account` + `verification_action_web` |
| `destination_cooling_off` | `withdraw_block_hold` dengan `payout_hold_until` |
| `payout_open` | `withdraw_block_open` |
| `below_minimum` | `withdraw_block_minimum` dengan `min_amount_minor` |
| Kode lain, tidak ada kode, atau 403 | `withdraw_block_other` + `verification_action_web` |

- Formulir: saldo tersedia, `withdraw_amount` yang awalnya kosong, `withdraw_minimum` bila `min_amount_minor` terisi, `withdraw_to` dengan
  `display_hint`, dan `withdraw_review_note`. Galat jumlah tampil di bawah kolomnya. IDR hanya rupiah bulat (`amount_minor` kelipatan
  100), jadi batas atasnya dibulatkan ke bawah.
- `earnings_withdraw` membuka konfirmasi `withdraw_confirm_title` yang memuat `withdraw_to` dan `withdraw_review_note`. Kirim dengan
  `Idempotency-Key` yang sama saat mencoba lagi. Tidak diantrekan saat offline.
- 409 atau 422: muat ulang kelayakan, lalu tampilkan alasannya. Bila masih `eligible`, tampilkan `withdraw_block_other`.
- Biometrik (FR-C-05) opsional dan bukan bagian C11.

| `payouts.status` | Teks | Tambahan |
|---|---|---|
| `requested`, `queued` | `withdraw_status_review` | `queued`: `withdraw_cancel` dengan konfirmasi |
| `approved` | `withdraw_status_approved` | |
| `pending_provider` | `withdraw_status_sending` | |
| `paid` | `withdraw_status_paid` | Tanggal `paid_at` |
| `rejected` | `withdraw_status_rejected` | `decided_reason` sebagai teks biasa, `withdraw_returned_note` |
| `failed` | `withdraw_status_failed` | `withdraw_returned_note`. `failure_reason` tidak ditampilkan |
| `cancelled` | `withdraw_status_cancelled` | `withdraw_returned_note` |
| `reversed` | `withdraw_status_returned` | `withdraw_returned_note` |

Status yang tidak dikenal memakai `production_step_active`. Bila pembatalan ditolak dengan 409, muat ulang dan tampilkan `withdraw_changed`.

## 6. Pemetaan kode galat dan interupsi

| Kode | Teks |
|---|---|
| `device_revoked` | `device_revoked_*` satu layar penuh |
| `task_not_eligible`, `reservation_expired`, `slots_exhausted`, `task_expired`, `rights_gate_incomplete`, `capture_acknowledgement_required`, `consent_outdated` | `error_<kode>` |
| `slot_already_recorded` | `error_slot_already_recorded`, lihat §4.3.1 |
| `recording_not_discardable` | `error_recording_not_discardable`, lihat §4.4.1 |
| `reservation_expired`, `task_expired` saat mencatat rekaman | `upload_too_late_body`, lihat §4.4.2 |
| `profile_signature_invalid` | `error_profile_signature_invalid`. Tidak ada pilihan "tetap lanjut" (SEC-APP-3) |
| `checksum_mismatch`, `upload_incomplete` | `error_<kode>` |
| `upload_session_expired`, `event_sequence_conflict`, `attestation_challenge_invalid` | Ditangani otomatis; bila tetap gagal, `error_server_*` |
| Kode lain | `error_server_*` dengan `request_id` |

| `reason` interupsi | Teks |
|---|---|
| `incoming_call` | `record_interrupted_call` |
| `app_backgrounded` | `record_interrupted_background` |
| `permission_revoked` | `record_interrupted_permission` |
| `storage_full` | `record_interrupted_storage` |
| `thermal_critical` | `record_interrupted_thermal` |
| `camera_unavailable` | `record_interrupted_camera` |
| `process_killed` | `record_interrupted_process`, ditampilkan saat aplikasi dibuka lagi |

---

## 7. Interaksi layar rekam

- **Stop:** tahan 1 detik (`motionMs.stopHold`) dengan progres pada tombol dan haptik saat selesai.
- **Stop tanpa menahan:** ketuk sekali membuka konfirmasi `record_stop_title`; rekaman tetap berjalan. Ini juga jalur TalkBack dan VoiceOver, serta "stop darurat" dari spesifikasi §4.F.
- **Urutan peringatan:** suhu, penyimpanan, baterai, lalu panduan objek. Satu banner saja, di tepi atas dan tidak pernah di tengah.
- **Ambang:** semua dari profil. Aplikasi tidak menulis angka sendiri; bila profil tidak mengirimnya, gunakan sinyal OS.
- **Teks besar (≥ 150%):** bilah atas menjadi dua baris; bilah bawah hanya memuat baterai, suhu, dan penyimpanan. Timer dan stop tidak pernah hilang.
- **Reduce motion:** titik REC statis, sheet muncul tanpa geser.

### 7.1 Panduan objek (C6)

| Keadaan | Tampilan |
|---|---|
| Objek terlihat | Kotak dengan nama dan chip `record_object_visible` |
| Objek hilang melewati ambang profil | Chip `record_object_missing`, tanpa kotak |
| Belum pernah terlihat, baru hilang sesaat, atau baru terlihat lagi tetapi belum stabil (`RECOVERING`) | Chip netral dengan nama saja. Chip tidak boleh menyebut "tidak terlihat" saat kotaknya tampil |
| Tangan | `record_hands_visible`. Bila tangan dekat tepi, chip peringatan berisi `record_hands_near_edge`; warna dan ikon saja tidak cukup |
| Tidak ada model, atau model berhenti memberi hasil | `record_guidance_off`; tidak ada kotak atau chip |

- Urutan chip: hilang, netral, tangan, terlihat. Paling banyak 4 chip objek, atau 2 pada teks besar dan pada layar mendatar; sisanya diringkas dalam
  `record_objects_more`. Objek yang hilang tidak boleh masuk ringkasan selama masih ada chip lain yang dapat diringkas.
- `advisory_label` selalu tampil di dekat chip. Di Tinjau, momen objek dikelompokkan di bawah `advisory_note`, terpisah dari
  durasi dan interupsi, karena hasil di ponsel tidak menentukan penerimaan (FR-C-44).

### 7.2 Draf teks panduan (C7)

Draf untuk katalog versi 1. Staf menyetujuinya dengan menerbitkannya di konsol; teksnya tidak masuk `strings.json`. `key` dan
`cooldown_key` sama dengan pemicunya. Semua kanal dicentang: layar, suara, dan getaran. Suara tetap mati sampai OD-C6 karena
diatur di profil. Lama jeda juga diatur di profil dan menunggu OD-C1.

| Pemicu | Prioritas | English | Indonesia |
|---|---|---|---|
| `object_missing` | high | Target object is not visible. | Objek target tidak terlihat. |
| `hands_not_visible` | medium | Show both hands. | Tunjukkan kedua tangan. |
| `framing_off` | medium | Aim at your work area. | Arahkan kamera ke area kerja. |
| `too_dark` | medium | Too dark. Add more light. | Kamera terlalu gelap. Tambah cahaya. |
| `too_bright` | medium | Too bright. Avoid direct light. | Terlalu terang. Hindari cahaya langsung. |
| `camera_unstable` | medium | Camera is shaking. Slow down. | Kamera goyang. Bergerak lebih pelan. |
| `storage_low` | high | Storage is almost full. | Penyimpanan hampir penuh. |
| `thermal_warning` | high | Phone is getting hot. | Ponsel mulai panas. |
| `recording_stopped` | critical | Recording stopped. Check your phone. | Rekaman berhenti. Periksa ponsel Anda. |

- Nama objek tidak disebut dalam teks. Chip objek menampilkannya di layar.
- Hanya ada satu spanduk. Bila peringatan suhu, penyimpanan, atau baterai sedang tampil, judulnya tetap di baris pertama dan teks
  panduan menggantikan isi (`*_body`) di baris kedua, sampai panduannya selesai. Tidak ada dua spanduk bertumpuk.
- `record_voice_on` / `record_voice_off` hanya tampil bila profil task mengizinkan suara.
- Pembaca layar mengumumkan judul peringatan dan teks panduan secara terpisah. Teks yang baru diucapkan aplikasi tidak dibacakan lagi.
- Pada teks besar, bila chip panduan tampil, bacaan baterai, suhu, dan penyimpanan disembunyikan karena masalahnya sudah punya
  spanduk, dan status suara cukup ikon dengan nama untuk pembaca layar. Gambar kamera harus tetap terlihat.
- Di Tinjau, semua momen saran (objek, gelap, terang, goyang, prompt) berada dalam satu daftar menurut waktu.
- Pengaturan suara selalu ada di Profil, dengan `settings_voice_note` di bawah judulnya.
- `storage_low`, `thermal_warning`, dan `recording_stopped` sudah punya pesan layar sejak C4 (`record_alert_*`,
  `record_interrupted_*`). Pesan itu tetap dipakai di layar; teks katalog hanya untuk suara, supaya tidak tampil dua kali.

## 8. Aksesibilitas yang harus dibuktikan per platform

1. Setiap kontrol punya nama; ikon dekoratif disembunyikan dari pembaca layar.
2. `record_started_a11y`, `record_stopped_a11y`, dan peringatan diumumkan; timer tidak diumumkan setiap detik.
3. Fokus pindah ke judul layar baru, dan kembali ke pemicu setelah sheet ditutup.
4. Target sentuh minimal 48 dp / 44 pt.
5. Skala teks 200% tanpa teks terpotong di semua layar C2.
6. Status selalu berupa ikon dan teks, bukan warna saja. Tab aktif diberi latar `surfaceMuted` di belakang ikonnya.

### 8.1 Aturan teks besar (hasil uji rancangan C2 pada 200%)

Tujuh layar C2 dirender pada lebar 390 dengan semua teks dua kali lipat. Profil dan bilah tab meluber ke
samping; Masuk dan Verifikasi lebih tinggi dari layar. Ini uji rancangan, bukan bukti dari perangkat. Aturan untuk aplikasi:

| Temuan | Aturan |
|---|---|
| "Pendapatan" butuh 139 dp pada 200%, sedangkan satu tab hanya 72 dp di layar 360 | Label tab tidak dipotong dengan elipsis. Bila satu label tidak muat, semua tab menjadi ikon saja, dengan nama untuk pembaca layar. iOS memakai perilaku bawaan `TabView` |
| Nama, email, dan badge pada Profil bertabrakan | Mulai 150%, baris "label dan nilai" serta "teks dan badge" disusun ke bawah |
| Isi Masuk, Verifikasi, dan Profil lebih tinggi dari layar | Semua layar C2 dapat digulir, termasuk tombol di bawah. Tidak ada tinggi tetap; ukuran tombol dan kolom adalah tinggi minimum |
| Kata seperti "menyelesaikan" butuh 353 dp dalam huruf `headline` 200% | Judul keadaan galat memakai `title`, bukan `headline`, dan pemenggalan kata diaktifkan |

Hasil uji delapan layar C3 dengan cara yang sama:

| Temuan | Aturan |
|---|---|
| Tiga tombol filter meluber 186 dp ke samping | Baris filter membungkus ke baris berikutnya, bukan menggulir ke samping |
| Baris pemeriksaan ponsel dan persiapan bertabrakan | Mulai 150%, nilai atau badge pindah ke bawah label |
| Judul "Aturan task ini" dan badge versi bertabrakan | Badge pindah ke bawah judul |
| Detail dan consent lebih dari satu setengah layar | Isi digulir. Mulai 150%, tombol bawah ikut tergulir di akhir isi supaya tidak menutup teks |

### 8.2 Ikon dan layar peluncuran

Aset siap salin: `packages/design-system/capture/assets/`. Capture memakai logo EgvoX yang sama
dengan tambahan tulisan "Capture" (Inter Bold, `teal700`) di bawahnya (keputusan owner 2026-12-28). Logonya
berasal dari ikon yang dikirim owner (`assets/source/`) dan hanya diskalakan. Layar Masuk memakai logo dengan "Capture" di sampingnya.

| Platform | Pemakaian |
|---|---|
| Android | Ikon adaptif di atas putih. Splash sistem: latar `capture_splash_background`, ikon `ic_launcher_foreground` di atas `ic_launcher_background`. Jangan mendeklarasikan `<monochrome>` sampai owner menyediakan artwork monokrom |
| iOS | `AppIcon` 1024 tanpa alpha. `UILaunchScreen`: `UIColorName` = `LaunchBackground`, `UIImageName` = `LaunchMark` |

Latar peluncuran adalah `teal700` solid karena splash sistem tidak menerima gradasi. Gradasi merek mulai dari warna yang sama
di splash dalam aplikasi, sehingga peralihannya tidak berkedip.

## 9. Belum terselesaikan

| Hal | Menunggu |
|---|---|
| Foto asli tutorial headstrap | Aset dari owner |
| Logo monokrom putih, juga untuk ikon bertema Android | Master artwork dari owner (U5) |
| Deteksi, kotak objek, dan suara | OD-C1 |
| Basis unit yang ditampilkan di Pendapatan | Diputuskan (OD-C3): `price_basis` tiap Work Order |
| Adegan terlarang dan dokumen per negara | OD-C5 |
| Kebijakan audio per jenis task | OD-C6 |
| Clarification untuk task | `structured_clarifications` yang ada hanya berlaku pada penawaran yang sedang dinegosiasikan. Perlu rancangan backend sebelum tombolnya ditampilkan |
| Rekaman tertunda saat keluar | Perilaku mengikuti SEC-APP-9 (85c79e0), yaitu tafsir jalur keamanan atas PRD §8. Owner belum memutuskannya secara terpisah |
