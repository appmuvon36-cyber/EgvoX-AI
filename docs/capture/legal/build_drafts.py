"""Build the DRAFT Capture country texts from shared clauses and per-country clauses.

Run: python3 docs/capture/legal/build_drafts.py
Output: drafts/<CC>/<document_kind>.<locale>.txt, the exact plain-text body for country_legal_documents.
The drafts are not legal advice and are not published. [[...]] marks a fact or decision that the owner must supply.
"""
from pathlib import Path

OUT = Path(__file__).parent / "drafts"

CONSENT_EN = """EGVOX CAPTURE: CONTRIBUTOR CONSENT
Country: {country}

Please read this before you record. It explains what you record, what happens to the recording, who receives it and how you can change your mind. Taking part is your choice. If you do not agree, do not start the task. Refusing does not affect the rest of your EgvoX account.

1. WHO IS RESPONSIBLE
[[LEGAL_ENTITY_NAME]], [[REGISTERED_ADDRESS]] ("EgvoX") is responsible for your personal data in EgvoX Capture.
Privacy contact: [[PRIVACY_CONTACT]].

2. WHAT YOU WILL DO
You wear your phone in a mount, such as a head strap, and record yourself carrying out the task shown in the app. The video shows what is in front of you, including your hands and the place where you are. Each task screen states its purpose, steps, required objects, length, deadline and sound rule. Those details are part of what you agree to for that task.

3. WHO MAY TAKE PART
You must have reached the minimum age shown in the app for your country. You confirm this yourself before recording. Do not let anyone else record with your account.

4. WHAT WE COLLECT
- The video you record, and sound only if the task screen says that sound is on.
- Your hands, voice, reflection, tattoos or other features if they appear in the recording.
- Recording details: date and time, task and instruction version, phone orientation, and motion sensor data if the task needs it.
- A log of the recording: start, pause, stop, spoken prompts, and quality hints given by the app.
- Phone details: model, system version, app version, camera abilities, and security check results from Google or Apple.
- Your account, the texts you accepted and when, quality results and payment records.
We do not collect GPS coordinates in EgvoX Capture. What the video shows can still reveal where you are.

5. WHY WE USE IT
- To deliver the task to the client that ordered it, for the purpose stated on the task screen.
- To check quality, prevent fraud, pay you and handle disputes.
- To protect your account, our systems and other people.
- To meet legal duties.
The recording is used to train artificial intelligence only if the terms of your Work Order or project say so. Read those terms before you agree. If they do not allow it, the recording is not used for training.
We do not use your recording to identify you or anyone else by face or voice.

6. HOW IT IS CHECKED
Computer checks can point out possible problems, such as blur or a missing object. Hints on your phone are only advice. People who work on quality review can watch your recording. A person, not only a computer, takes the decision to refuse your work, and you can dispute it in EgvoX.

7. WHO RECEIVES IT
- EgvoX staff and reviewers who need it for their work.
- The client or project named in your Work Order or project terms, within the delivery scope stated there.
- Service providers that host our systems or process payments for us.
- Authorities, when the law requires it.
We do not sell your contact details.

8. WHERE IT IS KEPT
EgvoX database and server systems are hosted in Singapore. The recording storage location is [[MEDIA_STORAGE_LOCATION]]. A client may be in another country; see your Work Order or project terms.
{transfer_en}

9. HOW LONG IT IS KEPT
- On your phone: encrypted until the server confirms that the upload is complete, then deleted.
- Recordings that were refused or replaced: 30 days, then deleted. This period allows for disputes.
- {accepted_en}
- Proof of your consent and rights: 5 years after the consent or right ends.
- Payment records: 10 years. Security and audit records: 7 years.
A legal claim or a legal duty can require a longer period for the data concerned.

10. OTHER PEOPLE
You are the person holding the camera, so other people depend on your care. Before you record, tell the people present that you are recording, why, and that the recording goes to EgvoX and its client. Record someone who can be recognised only if that person has agreed. Stop if anyone objects. Follow the list "What you must not record".

11. SAFETY
Your safety comes before the task. Stop if the mount blocks your view, if you feel unwell or if the place becomes unsafe.

12. IF YOU CHANGE YOUR MIND
You can withdraw this consent at any time and free of charge. Open "Privacy & my data" in your EgvoX account or write to the privacy contact above.
{withdraw_en}
After withdrawal you cannot record new tasks that need this consent. Use that took place before withdrawal stays lawful. We will tell the client to stop using recordings covered by your withdrawal. A copy that was already used to train a model may not be removable from that model. We may keep data that the law requires, or that we need for a legal claim.
Withdrawal does not cancel payment you have already earned for accepted work.

13. YOUR RIGHTS
{rights_en}

14. IF SOMETHING GOES WRONG WITH YOUR DATA
{breach_en}

15. CHANGES
If this text changes, the app shows the new version and asks you again before you record. The version you accepted is stored with your acceptance.

16. YOUR AGREEMENT
{language_en}
By choosing "Agree and continue", you confirm that:
- you have read and understood this text and the details of the task;
- you have reached the minimum age shown in the app;
- you freely agree to be recorded and to the use of your personal data described above;
- {explicit_en}
- you will follow the list "What you must not record".
"""

CONSENT_ID = """EGVOX CAPTURE: PERSETUJUAN KONTRIBUTOR
Negara: {country}

Baca teks ini sebelum merekam. Teks ini menjelaskan apa yang Anda rekam, apa yang terjadi pada rekaman, siapa yang menerimanya, dan cara berubah pikiran. Keikutsertaan adalah pilihan Anda. Jika tidak setuju, jangan memulai task. Penolakan tidak memengaruhi bagian lain dari akun EgvoX Anda.

1. SIAPA YANG BERTANGGUNG JAWAB
[[LEGAL_ENTITY_NAME]], [[REGISTERED_ADDRESS]] ("EgvoX") bertanggung jawab atas data pribadi Anda di EgvoX Capture.
Kontak privasi: [[PRIVACY_CONTACT]].

2. APA YANG ANDA LAKUKAN
Anda memakai ponsel di dudukan, misalnya headstrap di kepala, lalu merekam diri sendiri saat mengerjakan task yang tampil di aplikasi. Video menampilkan apa yang ada di depan Anda, termasuk tangan dan tempat Anda berada. Layar task memuat tujuan, langkah, objek wajib, durasi, tenggat, dan aturan suara. Rincian itu menjadi bagian dari hal yang Anda setujui untuk task tersebut.

3. SIAPA YANG BOLEH IKUT
Anda harus sudah mencapai usia minimum yang tampil di aplikasi untuk negara Anda. Anda sendiri yang menyatakannya sebelum merekam. Jangan biarkan orang lain merekam dengan akun Anda.

4. DATA YANG KAMI KUMPULKAN
- Video yang Anda rekam, dan suara hanya jika layar task menyatakan bahwa suara aktif.
- Tangan, suara, pantulan, tato, atau ciri lain Anda bila muncul dalam rekaman.
- Rincian rekaman: tanggal dan waktu, versi task dan instruksi, orientasi ponsel, serta data sensor gerak jika task memerlukannya.
- Catatan rekaman: mulai, jeda, berhenti, panduan suara, dan saran kualitas dari aplikasi.
- Rincian ponsel: model, versi sistem, versi aplikasi, kemampuan kamera, dan hasil pemeriksaan keamanan dari Google atau Apple.
- Akun Anda, teks yang Anda setujui beserta waktunya, hasil pemeriksaan kualitas, dan catatan pembayaran.
Kami tidak mengumpulkan koordinat GPS di EgvoX Capture. Isi video tetap dapat menunjukkan tempat Anda berada.

5. UNTUK APA DATA DIGUNAKAN
- Menyerahkan hasil task kepada klien yang memesannya, untuk tujuan yang tertulis di layar task.
- Memeriksa kualitas, mencegah kecurangan, membayar Anda, dan menangani sengketa.
- Melindungi akun Anda, sistem kami, dan orang lain.
- Memenuhi kewajiban hukum.
Rekaman dipakai untuk melatih kecerdasan artifisial hanya jika ketentuan Work Order atau proyek Anda menyatakannya. Baca ketentuan itu sebelum setuju. Jika tidak diizinkan di sana, rekaman tidak dipakai untuk pelatihan.
Kami tidak memakai rekaman untuk mengenali Anda atau orang lain dari wajah atau suara.

6. BAGAIMANA REKAMAN DIPERIKSA
Pemeriksaan komputer dapat menunjukkan kemungkinan masalah, seperti gambar buram atau objek yang tidak terlihat. Saran di ponsel hanya bersifat anjuran. Petugas pemeriksa kualitas dapat menonton rekaman Anda. Keputusan menolak pekerjaan Anda diambil oleh manusia, bukan hanya oleh komputer, dan Anda dapat mengajukan sengketa di EgvoX.

7. SIAPA YANG MENERIMA DATA
- Staf dan pemeriksa EgvoX yang memerlukannya untuk bekerja.
- Klien atau proyek yang disebut dalam ketentuan Work Order atau proyek Anda, sebatas lingkup penyerahan yang tertulis di sana.
- Penyedia layanan yang menjalankan sistem atau memproses pembayaran untuk kami.
- Pihak berwenang, jika diwajibkan oleh hukum.
Kami tidak menjual data kontak Anda.

8. DI MANA DATA DISIMPAN
Database dan server EgvoX berada di Singapura. Lokasi penyimpanan rekaman adalah [[MEDIA_STORAGE_LOCATION]]. Klien dapat berada di negara lain; lihat ketentuan Work Order atau proyek Anda.
{transfer_id}

9. BERAPA LAMA DATA DISIMPAN
- Di ponsel Anda: terenkripsi sampai server memastikan unggahan lengkap, lalu dihapus.
- Rekaman yang ditolak atau diganti: 30 hari, lalu dihapus. Jangka waktu ini memberi ruang untuk sengketa.
- {accepted_id}
- Bukti persetujuan dan hak: 5 tahun setelah persetujuan atau hak berakhir.
- Catatan pembayaran: 10 tahun. Catatan keamanan dan audit: 7 tahun.
Tuntutan atau kewajiban hukum dapat mengharuskan data terkait disimpan lebih lama.

10. ORANG LAIN
Anda yang membawa kamera, jadi orang lain bergantung pada kehati-hatian Anda. Sebelum merekam, beri tahu orang yang hadir bahwa Anda merekam, untuk apa, dan bahwa rekaman dikirim ke EgvoX dan kliennya. Rekam orang yang dapat dikenali hanya jika orang itu sudah setuju. Berhentilah jika ada yang keberatan. Ikuti daftar "Yang dilarang direkam".

11. KESELAMATAN
Keselamatan Anda lebih penting daripada task. Berhentilah jika dudukan ponsel menghalangi pandangan, jika Anda merasa tidak sehat, atau jika tempatnya menjadi tidak aman.

12. JIKA ANDA BERUBAH PIKIRAN
Anda dapat menarik persetujuan ini kapan saja tanpa biaya. Buka "Privasi & data saya" di akun EgvoX Anda atau hubungi kontak privasi di atas.
{withdraw_id}
Setelah penarikan, Anda tidak dapat merekam task baru yang memerlukan persetujuan ini. Penggunaan sebelum penarikan tetap sah. Kami akan memberi tahu klien agar berhenti memakai rekaman yang tercakup dalam penarikan Anda. Salinan yang sudah dipakai untuk melatih model mungkin tidak dapat dikeluarkan dari model itu. Kami dapat menyimpan data yang diwajibkan hukum atau yang diperlukan untuk tuntutan hukum.
Penarikan tidak membatalkan pembayaran yang sudah menjadi hak Anda atas pekerjaan yang diterima.

13. HAK ANDA
{rights_id}

14. JIKA TERJADI MASALAH PADA DATA ANDA
{breach_id}

15. PERUBAHAN
Jika teks ini berubah, aplikasi menampilkan versi baru dan meminta persetujuan Anda lagi sebelum merekam. Versi yang Anda setujui disimpan bersama persetujuan Anda.

16. PERNYATAAN PERSETUJUAN
{language_id}
Dengan memilih "Setujui dan lanjutkan", Anda menyatakan bahwa:
- Anda sudah membaca dan memahami teks ini serta rincian task;
- Anda sudah mencapai usia minimum yang tampil di aplikasi;
- Anda dengan sukarela setuju untuk direkam dan setuju atas penggunaan data pribadi yang dijelaskan di atas;
- {explicit_id}
- Anda akan mengikuti daftar "Yang dilarang direkam".
"""

SCENES_EN = """EGVOX CAPTURE: WHAT YOU MUST NOT RECORD
Country: {country}

These rules apply to every task. A task can add stricter rules, but it cannot remove any of these. If you are not sure, do not record.

1. NEVER RECORD
- Children: anyone who is or looks under 18, even with a parent's permission.
- Nudity, underwear, sexual activity, or anyone washing, changing or using a toilet.
- Toilets, bathrooms in use, changing rooms, and other places where people expect not to be seen.
- Patients, medical treatment, medicines with a name on them, or health records.
- Violence, abuse, accidents, injured or dead people, or people in distress.
- Illegal acts, illegal drugs, or weapons.
- Military, police, prison, border, court and other security sites, their equipment and their checkpoints.
- Any place where a sign, a guard or staff says that cameras are not allowed.

2. KEEP OUT OF VIEW
- Identity cards, passports, driving licences, bank cards, tickets and vehicle number plates.
- Phone, computer, cash machine and payment terminal screens.
- Passwords, PINs, keys, access cards, QR codes and barcodes that open an account or a door.
- Letters, bills, contracts, medical labels, name badges and address labels.
- Family photos and mirrors or shiny surfaces that show a person's face.

3. RECORD ONLY WITH PERMISSION
- People: only adults who agreed before you started, after you told them what you record and who receives it.
- Homes: only your own, or with the agreement of the occupier and every adult present.
- Workplaces, shops, schools and other private premises: only with the agreement of the person in charge. Never film business secrets.
- Places of worship and ceremonies: only with the agreement of the person in charge, and never people at prayer.
- Performances, films, television, music and artworks: keep them out of the recording unless the task clearly allows them.

4. SOUND
- If the task says that sound is off, do not try to record sound in another way.
- If sound is on, do not record private conversations, phone calls or anyone who has not agreed. Turn off music, radio and television.

5. STAY SAFE
Do not record while you:
- drive, ride or cross a road;
- climb, work at height, or use dangerous machines or chemicals, unless this is your trained work and the task clearly allows it;
- do anything only to make the video more interesting.
Never block your view or your hearing where you need them to stay safe.

6. RULES FOR {country_upper}
{rules_en}

7. IF SOMETHING FORBIDDEN APPEARS
1. Stop recording and move away.
2. Do not submit the recording. Record again when the scene is clear.
3. If you have already uploaded it, report it at once through "Privacy & my data" in your EgvoX account or to [[PRIVACY_CONTACT]].
4. Do not copy, share or post the recording.
If someone asks you to stop, stop. If they ask about their data, give them the privacy contact above.

8. WHAT HAPPENS TO SUCH RECORDINGS
A recording that breaks these rules can be refused in quality review. A refused recording is not accepted work under your task terms. Serious or repeated breaches can lead to a review of your access to EgvoX Capture. Recording some of these scenes can also be an offence for which you are personally responsible.
"""

SCENES_ID = """EGVOX CAPTURE: YANG DILARANG DIREKAM
Negara: {country}

Aturan ini berlaku untuk semua task. Sebuah task dapat menambah aturan yang lebih ketat, tetapi tidak dapat menghapus aturan di sini. Jika ragu, jangan merekam.

1. JANGAN PERNAH MEREKAM
- Anak: siapa pun yang berusia atau tampak berusia di bawah 18 tahun, meskipun orang tuanya mengizinkan.
- Ketelanjangan, pakaian dalam, kegiatan seksual, atau orang yang sedang mandi, berganti pakaian, atau memakai toilet.
- Toilet, kamar mandi yang sedang dipakai, ruang ganti, dan tempat lain di mana orang tidak ingin terlihat.
- Pasien, tindakan medis, obat yang memuat nama orang, atau catatan kesehatan.
- Kekerasan, pelecehan, kecelakaan, orang yang terluka atau meninggal, atau orang yang sedang tertekan.
- Perbuatan melanggar hukum, narkotika, atau senjata.
- Lokasi militer, kepolisian, penjara, perbatasan, pengadilan, dan lokasi keamanan lain, termasuk peralatan dan pos pemeriksaannya.
- Tempat yang memiliki tanda larangan kamera, atau yang petugasnya melarang perekaman.

2. JAUHKAN DARI KAMERA
- KTP, paspor, SIM, kartu bank, tiket, dan pelat nomor kendaraan.
- Layar ponsel, komputer, ATM, dan mesin pembayaran.
- Kata sandi, PIN, kunci, kartu akses, serta kode QR dan kode batang yang membuka akun atau pintu.
- Surat, tagihan, kontrak, label obat, tanda nama, dan label alamat.
- Foto keluarga, serta cermin atau permukaan mengilap yang memperlihatkan wajah orang.

3. HANYA DENGAN IZIN
- Orang: hanya orang dewasa yang sudah setuju sebelum Anda mulai, setelah Anda menjelaskan apa yang direkam dan siapa penerimanya.
- Rumah: hanya rumah Anda sendiri, atau dengan persetujuan penghuni dan semua orang dewasa yang hadir.
- Tempat kerja, toko, sekolah, dan tempat pribadi lain: hanya dengan persetujuan penanggung jawabnya. Jangan pernah merekam rahasia usaha.
- Tempat ibadah dan upacara: hanya dengan persetujuan penanggung jawabnya, dan jangan pernah merekam orang yang sedang beribadah.
- Pertunjukan, film, televisi, musik, dan karya seni: jauhkan dari rekaman kecuali task dengan jelas mengizinkannya.

4. SUARA
- Jika task menyatakan suara nonaktif, jangan mencoba merekam suara dengan cara lain.
- Jika suara aktif, jangan merekam percakapan pribadi, panggilan telepon, atau orang yang belum setuju. Matikan musik, radio, dan televisi.

5. TETAP AMAN
Jangan merekam sambil:
- mengemudi, berkendara, atau menyeberang jalan;
- memanjat, bekerja di ketinggian, atau memakai mesin atau bahan kimia berbahaya, kecuali itu memang pekerjaan yang Anda kuasai dan task dengan jelas mengizinkannya;
- melakukan sesuatu hanya agar video lebih menarik.
Jangan pernah menghalangi penglihatan atau pendengaran saat Anda memerlukannya untuk tetap aman.

6. ATURAN UNTUK {country_upper}
{rules_id}

7. JIKA HAL TERLARANG TEREKAM
1. Hentikan rekaman dan menjauhlah.
2. Jangan kirim rekaman itu. Rekam ulang setelah keadaan sesuai.
3. Jika sudah terunggah, segera laporkan melalui "Privasi & data saya" di akun EgvoX Anda atau ke [[PRIVACY_CONTACT]].
4. Jangan menyalin, membagikan, atau mengunggah rekaman itu ke tempat lain.
Jika seseorang meminta Anda berhenti, berhentilah. Jika ia bertanya tentang datanya, berikan kontak privasi di atas.

8. AKIBATNYA
Rekaman yang melanggar aturan ini dapat ditolak dalam pemeriksaan kualitas. Rekaman yang ditolak bukan pekerjaan yang diterima menurut ketentuan task Anda. Pelanggaran berat atau berulang dapat menyebabkan akses Anda ke EgvoX Capture ditinjau. Merekam sebagian adegan ini juga dapat menjadi tindak pidana yang Anda tanggung sendiri.
"""

ACCEPTED_EN = "Accepted recordings: for as long as the client's rights to them last. After that they are reviewed for deletion once 1 year has passed."
ACCEPTED_ID = "Rekaman yang diterima: selama hak klien atas rekaman itu berlaku. Sesudahnya, rekaman ditinjau untuk dihapus setelah lewat 1 tahun."

COUNTRIES = {
    "ID": {
        "name": ("Indonesia", "Indonesia"),
        "transfer": (
            "You agree that your personal data is transferred to and processed in Singapore and in the client's country as described here, including where the level of protection there differs from Indonesian law. We require recipients to protect the data.",
            "Anda setuju data pribadi Anda dikirim ke dan diproses di Singapura serta di negara klien seperti dijelaskan di sini, termasuk jika tingkat pelindungan di sana berbeda dengan hukum Indonesia. Kami mewajibkan penerima untuk melindungi data tersebut."),
        "accepted": (ACCEPTED_EN, ACCEPTED_ID),
        "withdraw": (
            "We stop processing based on this consent no later than 3 x 24 hours after we receive your request, and tell you when this is done.",
            "Kami menghentikan pemrosesan yang didasarkan pada persetujuan ini paling lambat 3 x 24 jam setelah menerima permintaan Anda, dan memberi tahu Anda setelah selesai."),
        "rights": (
            "Under Law No. 27 of 2022 on Personal Data Protection you can ask for information about the use of your data, access and a copy, correction, completion, an end to processing, deletion, restriction, and your data in a common format. You can object to decisions based only on automated processing. We answer access and correction requests no later than 3 x 24 hours after we receive them. You can also complain to the authority responsible for personal data protection and use your rights under the law to claim compensation.",
            "Berdasarkan Undang-Undang Nomor 27 Tahun 2022 tentang Pelindungan Data Pribadi, Anda dapat meminta informasi tentang penggunaan data, akses dan salinan, perbaikan, pelengkapan, pengakhiran pemrosesan, penghapusan, pembatasan, serta data Anda dalam format yang umum. Anda dapat mengajukan keberatan atas keputusan yang hanya didasarkan pada pemrosesan otomatis. Kami menjawab permintaan akses dan perbaikan paling lambat 3 x 24 jam setelah menerimanya. Anda juga dapat mengadu kepada lembaga yang berwenang di bidang pelindungan data pribadi dan memakai hak Anda menurut hukum untuk menuntut ganti rugi."),
        "breach": (
            "If the protection of your personal data fails, we notify you and the competent authority in writing no later than 3 x 24 hours, stating which data is affected, when and how it happened, and what we are doing about it.",
            "Jika terjadi kegagalan pelindungan data pribadi Anda, kami memberi tahu Anda dan lembaga yang berwenang secara tertulis paling lambat 3 x 24 jam, dengan menyebutkan data yang terdampak, kapan dan bagaimana kejadiannya, serta upaya penanganannya."),
        "language": (
            "This text is available in Indonesian and English. If they differ, the Indonesian text applies.",
            "Teks ini tersedia dalam Bahasa Indonesia dan Bahasa Inggris. Jika terdapat perbedaan, teks Bahasa Indonesia yang berlaku."),
        "explicit": (
            "you specifically agree to the processing of images of your face and body, and of your voice when sound is on, which can be specific personal data under Indonesian law;",
            "Anda secara khusus setuju atas pemrosesan gambar wajah dan tubuh Anda, serta suara Anda bila suara aktif, yang dapat termasuk data pribadi yang bersifat spesifik menurut hukum Indonesia;"),
        "rules": (
            """- Never record a person inside a home or a room that is not open to the public without that person's agreement. This can be a crime under Article 259 of the Criminal Code (Law No. 1 of 2023).
- Never record or intercept other people's calls, messages or video calls. See Article 258 of the Criminal Code.
- Never record a court hearing.
- In streets, markets, stations and other public places, record only if the task clearly allows it and no passer-by can be recognised.
- A face is personal data. Do not post or pass on recordings of other people.""",
            """- Jangan pernah merekam orang di dalam rumah atau ruangan yang tidak terbuka untuk umum tanpa persetujuannya. Perbuatan ini dapat menjadi tindak pidana menurut Pasal 259 KUHP (Undang-Undang Nomor 1 Tahun 2023).
- Jangan pernah merekam atau menyadap panggilan, pesan, atau panggilan video orang lain. Lihat Pasal 258 KUHP.
- Jangan pernah merekam sidang pengadilan.
- Di jalan, pasar, stasiun, dan tempat umum lain, rekam hanya jika task dengan jelas mengizinkannya dan tidak ada orang lewat yang dapat dikenali.
- Wajah adalah data pribadi. Jangan mengunggah atau meneruskan rekaman orang lain."""),
    },
    "MY": {
        "name": ("Malaysia", "Malaysia"),
        "transfer": (
            "You agree that your personal data is transferred from Malaysia to Singapore and to the client's country, for the purposes in section 5 and to the recipients in section 7.",
            "Anda setuju data pribadi Anda dikirim dari Malaysia ke Singapura dan ke negara klien, untuk tujuan di bagian 5 dan kepada penerima di bagian 7."),
        "accepted": (ACCEPTED_EN, ACCEPTED_ID),
        "withdraw": (
            "We stop processing based on this consent as soon as we reasonably can after we receive your request, and tell you when this is done.",
            "Kami menghentikan pemrosesan yang didasarkan pada persetujuan ini sesegera mungkin secara wajar setelah menerima permintaan Anda, dan memberi tahu Anda setelah selesai."),
        "rights": (
            "Under the Personal Data Protection Act 2010 you can ask for access to your data and for its correction, withdraw your consent, and ask us to limit processing. You can ask us to send your data to another organisation where this is technically possible and the formats are compatible. You can complain to the Personal Data Protection Commissioner. Giving the data is voluntary, but without it you cannot take part in the task.",
            "Berdasarkan Personal Data Protection Act 2010, Anda dapat meminta akses dan perbaikan data, menarik persetujuan, dan meminta kami membatasi pemrosesan. Anda dapat meminta kami mengirim data Anda ke organisasi lain bila secara teknis memungkinkan dan formatnya sesuai. Anda dapat mengadu kepada Personal Data Protection Commissioner. Pemberian data bersifat sukarela, tetapi tanpa data itu Anda tidak dapat mengikuti task."),
        "breach": (
            "If a personal data breach must be reported, we notify the Personal Data Protection Commissioner no later than 72 hours after it occurs. If it is likely to cause you significant harm, we notify you no later than 7 days after that first notification.",
            "Jika terjadi pelanggaran data pribadi yang wajib dilaporkan, kami memberi tahu Personal Data Protection Commissioner paling lambat 72 jam setelah kejadian. Jika pelanggaran itu mungkin menimbulkan kerugian besar bagi Anda, kami memberi tahu Anda paling lambat 7 hari setelah pemberitahuan pertama tersebut."),
        "language": (
            "[[MY_MALAY_VERSION: this notice must also be available in Bahasa Malaysia]]",
            "[[MY_MALAY_VERSION: pemberitahuan ini juga harus tersedia dalam Bahasa Malaysia]]"),
        "explicit": (
            "you explicitly agree to the processing of images of your face and body, and of your voice when sound is on, which can include sensitive personal data;",
            "Anda secara tegas setuju atas pemrosesan gambar wajah dan tubuh Anda, serta suara Anda bila suara aktif, yang dapat mencakup data pribadi sensitif;"),
        "rules": (
            """- Do not enter or record at a protected area or protected place (kawasan larangan, tempat larangan). Entering a protected place without a pass or permission is an offence under the Protected Areas and Protected Places Act 1959.
- Never film a person in a way that intrudes on their privacy or insults their modesty. This can be an offence under section 509 of the Penal Code.
- A person under 18 cannot give valid consent for their own data. Keep them out of every recording.
- In public places, record only if the task clearly allows it and no passer-by can be recognised.""",
            """- Jangan masuk atau merekam di kawasan larangan atau tempat larangan. Memasuki tempat larangan tanpa pas atau izin adalah pelanggaran menurut Protected Areas and Protected Places Act 1959.
- Jangan pernah merekam seseorang dengan cara yang mengganggu privasi atau menghina kesopanannya. Perbuatan ini dapat menjadi pelanggaran menurut section 509 Penal Code.
- Orang di bawah 18 tahun tidak dapat memberi persetujuan yang sah atas datanya sendiri. Jauhkan mereka dari semua rekaman.
- Di tempat umum, rekam hanya jika task dengan jelas mengizinkannya dan tidak ada orang lewat yang dapat dikenali."""),
    },
    "SG": {
        "name": ("Singapore", "Singapura"),
        "transfer": (
            "If your personal data is sent outside Singapore, we require the recipient to protect it to a standard comparable to Singapore law.",
            "Jika data pribadi Anda dikirim ke luar Singapura, kami mewajibkan penerima melindunginya dengan standar yang sebanding dengan hukum Singapura."),
        "accepted": (ACCEPTED_EN, ACCEPTED_ID),
        "withdraw": (
            "Please give us reasonable notice. We then tell you the likely consequences, stop using and disclosing the data covered by your withdrawal, and tell our service providers to do the same, unless the law allows or requires otherwise.",
            "Mohon beri kami pemberitahuan yang wajar. Kami kemudian menjelaskan akibat yang mungkin timbul, berhenti memakai dan mengungkapkan data yang tercakup dalam penarikan Anda, dan meminta penyedia layanan kami melakukan hal yang sama, kecuali hukum mengizinkan atau mewajibkan hal lain."),
        "rights": (
            "Under the Personal Data Protection Act 2012 you can ask for access to your data, ask how it was used or disclosed, ask for its correction, and withdraw your consent. You can also ask us to delete a recording; we do so when we no longer need it for a legal or business purpose. You can complain to the Personal Data Protection Commission.",
            "Berdasarkan Personal Data Protection Act 2012, Anda dapat meminta akses ke data Anda, menanyakan cara data dipakai atau diungkapkan, meminta perbaikan, dan menarik persetujuan. Anda juga dapat meminta kami menghapus rekaman; kami melakukannya bila rekaman tidak lagi diperlukan untuk keperluan hukum atau usaha. Anda dapat mengadu kepada Personal Data Protection Commission."),
        "breach": (
            "If a data breach must be reported under Singapore law, we notify the Personal Data Protection Commission and, where required, you, within the time the law sets.",
            "Jika terjadi pelanggaran data yang wajib dilaporkan menurut hukum Singapura, kami memberi tahu Personal Data Protection Commission dan, bila diwajibkan, Anda, dalam jangka waktu yang ditetapkan hukum."),
        "language": (
            "This text is available in English and Indonesian. If they differ, the English text applies.",
            "Teks ini tersedia dalam Bahasa Inggris dan Bahasa Indonesia. Jika terdapat perbedaan, teks Bahasa Inggris yang berlaku."),
        "explicit": (
            "you specifically agree to the processing of images of your face and body, and of your voice when sound is on;",
            "Anda secara khusus setuju atas pemrosesan gambar wajah dan tubuh Anda, serta suara Anda bila suara aktif;"),
        "rules": (
            """- Never photograph or film a protected area or protected place without the owner's permission, whether from inside, outside or above. This is an offence. Follow the directions of an authorised officer.
- A place open to the public can contain private spaces, such as a closed event, an office or a room booked by others. Do not record there without consent.
- People in the background count too. If someone can be recognised, you need their consent.
- In public places, record only if the task clearly allows it.""",
            """- Jangan pernah memotret atau merekam protected area atau protected place tanpa izin pemiliknya, baik dari dalam, luar, maupun atas. Perbuatan ini adalah pelanggaran hukum. Ikuti arahan petugas yang berwenang.
- Tempat yang terbuka untuk umum dapat memiliki ruang pribadi, seperti acara tertutup, kantor, atau ruangan yang disewa orang lain. Jangan merekam di sana tanpa persetujuan.
- Orang di latar belakang juga termasuk. Jika seseorang dapat dikenali, Anda memerlukan persetujuannya.
- Di tempat umum, rekam hanya jika task dengan jelas mengizinkannya."""),
    },
    "PH": {
        "name": ("Philippines", "Filipina"),
        "transfer": (
            "EgvoX stays responsible for your personal data when it is transferred to or processed in Singapore, the client's country or by a service provider, and uses contracts to protect it.",
            "EgvoX tetap bertanggung jawab atas data pribadi Anda saat data itu dikirim ke atau diproses di Singapura, di negara klien, atau oleh penyedia layanan, dan memakai kontrak untuk melindunginya."),
        "accepted": (
            "Accepted recordings: [[PH_RETENTION: period for accepted recordings, after review of NPC Circular 2025-01, section 4.F.2]].",
            "Rekaman yang diterima: [[PH_RETENTION: jangka waktu untuk rekaman yang diterima, setelah meninjau NPC Circular 2025-01, section 4.F.2]]."),
        "withdraw": (
            "Withdrawing is as easy as agreeing. We stop processing based on this consent as soon as we reasonably can after we receive your request, and tell you when this is done.",
            "Menarik persetujuan semudah memberikannya. Kami menghentikan pemrosesan yang didasarkan pada persetujuan ini sesegera mungkin secara wajar setelah menerima permintaan Anda, dan memberi tahu Anda setelah selesai."),
        "rights": (
            "Under the Data Privacy Act of 2012 (Republic Act No. 10173) you have the right to be informed, to object, to access and correct your data, to have it erased or blocked, to receive it in a common format and to claim damages. You can complain to the National Privacy Commission.",
            "Berdasarkan Data Privacy Act of 2012 (Republic Act No. 10173), Anda berhak memperoleh informasi, mengajukan keberatan, mengakses dan memperbaiki data, meminta penghapusan atau pemblokiran, menerima data dalam format yang umum, dan menuntut ganti rugi. Anda dapat mengadu kepada National Privacy Commission."),
        "breach": (
            "If a personal data breach must be reported, we notify the National Privacy Commission and the people affected within 72 hours after we know of it or have reason to believe that it happened.",
            "Jika terjadi pelanggaran data pribadi yang wajib dilaporkan, kami memberi tahu National Privacy Commission dan orang yang terdampak dalam 72 jam setelah kami mengetahuinya atau memiliki alasan untuk meyakininya."),
        "language": (
            "This text is available in English and Indonesian. If they differ, the English text applies.",
            "Teks ini tersedia dalam Bahasa Inggris dan Bahasa Indonesia. Jika terdapat perbedaan, teks Bahasa Inggris yang berlaku."),
        "explicit": (
            "you specifically agree to the processing of images of your face and body, and of your voice when sound is on, and of any sensitive personal information that the recording shows about you. This consent lasts for the periods in section 9;",
            "Anda secara khusus setuju atas pemrosesan gambar wajah dan tubuh Anda, serta suara Anda bila suara aktif, dan informasi pribadi sensitif tentang Anda yang terlihat dalam rekaman. Persetujuan ini berlaku selama jangka waktu di bagian 9;"),
        "rules": (
            """- Never secretly record a private conversation. Republic Act No. 4200 requires the permission of everyone taking part. Keeping, playing or sharing such a recording can also be an offence.
- Tell people that you are recording before you start. Your phone on a mount counts as a recording device under National Privacy Commission Circular No. 2025-01.
- Keep bystanders out of view, especially children and other vulnerable people.
- In public places, record only if the task clearly allows it and no passer-by can be recognised.""",
            """- Jangan pernah merekam percakapan pribadi secara diam-diam. Republic Act No. 4200 mewajibkan izin dari semua orang yang terlibat. Menyimpan, memutar, atau membagikan rekaman seperti itu juga dapat menjadi pelanggaran.
- Beri tahu orang bahwa Anda merekam sebelum mulai. Ponsel di dudukan termasuk perangkat perekam menurut National Privacy Commission Circular No. 2025-01.
- Jauhkan orang sekitar dari kamera, terutama anak dan orang rentan lainnya.
- Di tempat umum, rekam hanya jika task dengan jelas mengizinkannya dan tidak ada orang lewat yang dapat dikenali."""),
    },
}

TITLES = {
    ("capture_consent", 0): "Contributor consent",
    ("capture_consent", 1): "Persetujuan kontributor",
    ("capture_prohibited_scenes", 0): "What you must not record",
    ("capture_prohibited_scenes", 1): "Yang dilarang direkam",
}


def bodies():
    """Yield (country, kind, locale, title, body) for all drafts."""
    for code, c in COUNTRIES.items():
        for i, locale in enumerate(("en", "id")):
            values = {f"{key}_{locale}": c[key][i] for key in c if key != "name"}
            values |= {"country": c["name"][i], "country_upper": c["name"][i].upper()}
            for kind, template in (("capture_consent", (CONSENT_EN, CONSENT_ID)[i]),
                                   ("capture_prohibited_scenes", (SCENES_EN, SCENES_ID)[i])):
                yield code, kind, locale, TITLES[kind, i], template.format(**values)


def main():
    for code, kind, locale, _title, body in bodies():
        assert 50 <= len(body) <= 200_000
        path = OUT / code / f"{kind}.{locale}.txt"
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(body, encoding="utf-8")


if __name__ == "__main__":
    main()
