-- Onboarding fix and industry-grade onboarding data (Master PRD v1.3 §5.1 activity taxonomy, §6 freelancer network,
-- §8 enterprise intake; Phase 21 release-gate finding).
--   1. Fix: freelancer onboarding wrote profiles.onboarding_completed_at, which the API role could not update
--      ("permission denied for table profiles" → HTTP 500 in production).
--   2. Activity taxonomy expanded from 9 to industry domains and sub-activities used by egocentric-video, Physical AI and
--      robotics datasets (homes, kitchens, workshops, factories, warehouses, retail, labs, outdoor; manipulation tasks).
--      Sensitive environments (healthcare, caregiving, personal care) are seeded inactive and need policy/legal review
--      before activation, as the existing taxonomy rule requires.
--   3. freelancer_onboarding_profiles: persona capability data captured at onboarding (capture devices and mounts,
--      annotation types and tools, QA experience, languages, availability), validated against the taxonomy.
--   4. enterprise_inquiries.specification: structured data-need profile for enterprise intake.
begin;

-- 1. Grant ------------------------------------------------------------------------------------------------------------
grant update(onboarding_completed_at) on public.profiles to egvox_api;

-- 2. Activity taxonomy ------------------------------------------------------------------------------------------------
insert into public.capture_taxonomy_nodes(slug,level,label_en,label_id,sort_order,sensitive,status) values
 ('hospitality-food-service',1,'Hospitality & Food Service','Perhotelan & Layanan Makanan',100,false,'active'),
 ('electronics-device-repair',1,'Electronics & Device Repair','Perbaikan Elektronik & Perangkat',110,false,'active'),
 ('crafts-diy-woodworking',1,'Crafts, DIY & Woodworking','Kerajinan, DIY & Pertukangan Kayu',120,false,'active'),
 ('laboratory-scientific-work',1,'Laboratory & Scientific Work','Laboratorium & Pekerjaan Ilmiah',130,false,'active'),
 ('outdoor-mobility-navigation',1,'Outdoor, Mobility & Navigation','Luar Ruang, Mobilitas & Navigasi',140,false,'active'),
 ('sports-fitness',1,'Sports & Fitness','Olahraga & Kebugaran',150,false,'active'),
 ('arts-music-performance',1,'Arts, Music & Performance','Seni, Musik & Pertunjukan',160,false,'active'),
 ('robot-manipulation-tasks',1,'Object Manipulation for Robot Learning','Manipulasi Objek untuk Pembelajaran Robot',170,false,'active'),
 ('digital-device-computer-use',1,'Digital Device & Computer Use','Penggunaan Perangkat Digital & Komputer',180,false,'active'),
 ('social-interaction-communication',1,'Social Interaction & Communication','Interaksi Sosial & Komunikasi',190,false,'active'),
 ('energy-utilities-field-service',1,'Energy, Utilities & Field Service','Energi, Utilitas & Layanan Lapangan',200,false,'active'),
 ('textile-garment',1,'Textile & Garment','Tekstil & Garmen',210,false,'active'),
 ('education-training-demonstration',1,'Education & Training Demonstrations','Demonstrasi Edukasi & Pelatihan',220,false,'active'),
 ('pets-animal-care',1,'Pets & Animal Care','Perawatan Hewan Peliharaan',230,false,'active'),
 ('personal-care-grooming',1,'Personal Care & Grooming','Perawatan Diri',240,true,'inactive'),
 ('healthcare-clinical',1,'Healthcare & Clinical','Kesehatan & Klinis',250,true,'inactive'),
 ('caregiving-children-elderly',1,'Caregiving (Children & Elderly)','Pengasuhan (Anak & Lansia)',260,true,'inactive')
on conflict(slug) do nothing;

with sub(parent_slug,slug,label_en,label_id,sort_order) as (values
 ('automotive-mechanical','car-engine-maintenance','Car engine maintenance','Perawatan mesin mobil',1),
 ('automotive-mechanical','tire-wheel-change','Tire and wheel change','Penggantian ban dan roda',2),
 ('automotive-mechanical','motorcycle-repair','Motorcycle repair','Perbaikan sepeda motor',3),
 ('automotive-mechanical','bicycle-repair','Bicycle repair','Perbaikan sepeda',4),
 ('automotive-mechanical','car-washing-detailing','Car washing and detailing','Pencucian dan detailing mobil',5),
 ('automotive-mechanical','vehicle-inspection','Vehicle inspection','Inspeksi kendaraan',6),
 ('warehouse-logistics','picking-packing','Order picking and packing','Picking dan packing pesanan',1),
 ('warehouse-logistics','palletizing-loading','Palletizing and truck loading','Palletizing dan muat truk',2),
 ('warehouse-logistics','shelf-stocking-inventory','Shelf stocking and inventory counting','Penataan rak dan hitung stok',3),
 ('warehouse-logistics','parcel-sorting','Parcel sorting','Penyortiran paket',4),
 ('warehouse-logistics','last-mile-delivery','Last-mile delivery','Pengantaran last-mile',5),
 ('warehouse-logistics','forklift-material-handling','Forklift and material handling','Forklift dan penanganan material',6),
 ('manufacturing-assembly','electronics-assembly','Electronics assembly','Perakitan elektronik',1),
 ('manufacturing-assembly','mechanical-assembly','Mechanical assembly and fastening','Perakitan mekanik dan pengencangan',2),
 ('manufacturing-assembly','quality-inspection','Visual quality inspection','Inspeksi kualitas visual',3),
 ('manufacturing-assembly','machine-operation','Machine and tool operation','Pengoperasian mesin dan alat',4),
 ('manufacturing-assembly','kitting-packaging','Kitting and packaging lines','Kitting dan lini pengemasan',5),
 ('manufacturing-assembly','welding-soldering','Welding and soldering','Pengelasan dan penyolderan',6),
 ('household-activities','house-cleaning','House cleaning and wiping','Membersihkan rumah dan mengelap',1),
 ('household-activities','laundry-folding','Laundry washing and folding','Mencuci dan melipat pakaian',2),
 ('household-activities','dishwashing','Dishwashing and drying','Mencuci dan mengeringkan piring',3),
 ('household-activities','tidying-organizing','Tidying and organizing','Merapikan dan menata barang',4),
 ('household-activities','bed-making','Bed making','Merapikan tempat tidur',5),
 ('household-activities','home-gardening','Home gardening and plant care','Berkebun dan merawat tanaman',6),
 ('household-activities','grocery-unpacking','Grocery unpacking and storage','Membongkar dan menyimpan belanjaan',7),
 ('food-preparation-kitchen','cooking-meals','Cooking meals','Memasak hidangan',1),
 ('food-preparation-kitchen','cutting-chopping','Cutting, chopping and peeling','Memotong, mencincang dan mengupas',2),
 ('food-preparation-kitchen','baking-pastry','Baking and pastry','Membuat kue dan pastry',3),
 ('food-preparation-kitchen','beverage-preparation','Coffee and beverage preparation','Menyiapkan kopi dan minuman',4),
 ('food-preparation-kitchen','food-plating','Food plating and serving','Penataan dan penyajian makanan',5),
 ('food-preparation-kitchen','kitchen-cleanup','Kitchen cleanup','Membersihkan dapur',6),
 ('retail-store-operations','cashier-checkout','Cashier and checkout','Kasir dan checkout',1),
 ('retail-store-operations','shelf-restocking','Shelf restocking and facing','Isi ulang dan penataan rak',2),
 ('retail-store-operations','customer-assistance','Customer assistance','Membantu pelanggan',3),
 ('retail-store-operations','shopping-trips','Shopping trips','Aktivitas berbelanja',4),
 ('retail-store-operations','price-labeling','Price labeling and tagging','Pelabelan harga',5),
 ('agriculture','harvesting','Harvesting and picking produce','Panen dan memetik hasil tani',1),
 ('agriculture','planting-seeding','Planting and seeding','Menanam dan menyemai',2),
 ('agriculture','livestock-care','Livestock care','Perawatan ternak',3),
 ('agriculture','greenhouse-work','Greenhouse work','Pekerjaan rumah kaca',4),
 ('agriculture','produce-sorting','Produce sorting and grading','Penyortiran dan grading hasil tani',5),
 ('agriculture','irrigation-maintenance','Irrigation and field maintenance','Irigasi dan perawatan lahan',6),
 ('construction-maintenance','carpentry-framing','Carpentry and framing','Pertukangan dan rangka',1),
 ('construction-maintenance','painting-finishing','Painting and finishing','Pengecatan dan finishing',2),
 ('construction-maintenance','plumbing','Plumbing','Pekerjaan pipa',3),
 ('construction-maintenance','electrical-installation','Electrical installation','Instalasi listrik',4),
 ('construction-maintenance','tiling-masonry','Tiling and masonry','Pemasangan ubin dan pasangan bata',5),
 ('construction-maintenance','facility-maintenance','Facility maintenance','Pemeliharaan fasilitas',6),
 ('office-professional-tasks','desk-paperwork','Desk work and paperwork','Pekerjaan meja dan administrasi',1),
 ('office-professional-tasks','document-filing','Document handling and filing','Penanganan dan pengarsipan dokumen',2),
 ('office-professional-tasks','meetings-presentations','Meetings and presentations','Rapat dan presentasi',3),
 ('office-professional-tasks','printing-scanning','Printing, scanning and copying','Cetak, pindai dan fotokopi',4),
 ('office-professional-tasks','mail-room','Mail room and reception','Ruang surat dan resepsionis',5),
 ('hospitality-food-service','restaurant-service','Restaurant table service','Pelayanan meja restoran',1),
 ('hospitality-food-service','commercial-kitchen','Commercial kitchen line work','Pekerjaan lini dapur komersial',2),
 ('hospitality-food-service','barista','Barista work','Pekerjaan barista',3),
 ('hospitality-food-service','hotel-housekeeping','Hotel housekeeping','Housekeeping hotel',4),
 ('hospitality-food-service','food-delivery-packing','Food delivery packing','Pengemasan pesan-antar makanan',5),
 ('electronics-device-repair','smartphone-repair','Smartphone and tablet repair','Perbaikan ponsel dan tablet',1),
 ('electronics-device-repair','computer-assembly','Computer assembly and repair','Perakitan dan perbaikan komputer',2),
 ('electronics-device-repair','appliance-repair','Home appliance repair','Perbaikan peralatan rumah tangga',3),
 ('electronics-device-repair','cable-wiring','Cable management and wiring','Penataan kabel dan pengkabelan',4),
 ('electronics-device-repair','pcb-soldering','PCB soldering and rework','Penyolderan dan rework PCB',5),
 ('crafts-diy-woodworking','woodworking','Woodworking','Pertukangan kayu',1),
 ('crafts-diy-woodworking','furniture-assembly','Flat-pack furniture assembly','Perakitan furnitur knock-down',2),
 ('crafts-diy-woodworking','knitting-sewing-crafts','Knitting, sewing and handcrafts','Merajut, menjahit dan kerajinan tangan',3),
 ('crafts-diy-woodworking','model-toy-assembly','Model and toy assembly','Perakitan model dan mainan',4),
 ('crafts-diy-woodworking','painting-drawing','Painting and drawing','Melukis dan menggambar',5),
 ('crafts-diy-woodworking','pottery-ceramics','Pottery and ceramics','Gerabah dan keramik',6),
 ('laboratory-scientific-work','pipetting-sample-prep','Pipetting and sample preparation','Pipet dan persiapan sampel',1),
 ('laboratory-scientific-work','lab-equipment-operation','Lab equipment operation','Pengoperasian alat laboratorium',2),
 ('laboratory-scientific-work','chemistry-experiments','Chemistry experiments','Eksperimen kimia',3),
 ('laboratory-scientific-work','electronics-lab-testing','Electronics lab testing','Pengujian di lab elektronika',4),
 ('outdoor-mobility-navigation','walking-urban-navigation','Walking and urban navigation','Berjalan dan navigasi perkotaan',1),
 ('outdoor-mobility-navigation','public-transport','Public transport use','Menggunakan transportasi umum',2),
 ('outdoor-mobility-navigation','cycling','Cycling','Bersepeda',3),
 ('outdoor-mobility-navigation','driving-vehicle-interior','Driving (vehicle interior view)','Mengemudi (tampilan kabin)',4),
 ('outdoor-mobility-navigation','hiking-outdoor','Hiking and outdoor activities','Mendaki dan aktivitas luar ruang',5),
 ('outdoor-mobility-navigation','stairs-elevators','Stairs, doors and elevators','Tangga, pintu dan lift',6),
 ('sports-fitness','gym-workout','Gym workout','Latihan di gym',1),
 ('sports-fitness','ball-sports','Ball sports (basketball, soccer, badminton)','Olahraga bola (basket, sepak bola, bulu tangkis)',2),
 ('sports-fitness','racket-sports','Racket sports','Olahraga raket',3),
 ('sports-fitness','yoga-stretching','Yoga and stretching','Yoga dan peregangan',4),
 ('sports-fitness','climbing','Climbing','Panjat tebing',5),
 ('sports-fitness','swimming-water-sports','Swimming and water sports','Renang dan olahraga air',6),
 ('arts-music-performance','playing-instruments','Playing musical instruments','Memainkan alat musik',1),
 ('arts-music-performance','dance','Dance','Menari',2),
 ('arts-music-performance','photography-filming','Photography and filming','Fotografi dan pembuatan video',3),
 ('arts-music-performance','board-card-games','Board and card games','Permainan papan dan kartu',4),
 ('robot-manipulation-tasks','pick-and-place','Pick and place','Ambil dan letakkan',1),
 ('robot-manipulation-tasks','open-close-drawers-doors','Opening and closing drawers and doors','Membuka dan menutup laci dan pintu',2),
 ('robot-manipulation-tasks','pouring-transferring','Pouring and transferring liquids','Menuang dan memindahkan cairan',3),
 ('robot-manipulation-tasks','cloth-folding-deformables','Cloth folding and deformable objects','Melipat kain dan objek deformable',4),
 ('robot-manipulation-tasks','tool-use','Tool use (screwdriver, hammer, scissors)','Penggunaan alat (obeng, palu, gunting)',5),
 ('robot-manipulation-tasks','wiping-surfaces','Wiping and cleaning surfaces','Mengelap dan membersihkan permukaan',6),
 ('robot-manipulation-tasks','stacking-sorting','Stacking and sorting objects','Menumpuk dan menyortir objek',7),
 ('robot-manipulation-tasks','bimanual-assembly','Bimanual assembly','Perakitan dua tangan',8),
 ('robot-manipulation-tasks','in-hand-manipulation','In-hand manipulation','Manipulasi dalam genggaman',9),
 ('robot-manipulation-tasks','packing-unpacking','Packing and unpacking containers','Mengemas dan membongkar wadah',10),
 ('digital-device-computer-use','smartphone-app-use','Smartphone app use','Penggunaan aplikasi ponsel',1),
 ('digital-device-computer-use','computer-typing','Computer and keyboard use','Penggunaan komputer dan keyboard',2),
 ('digital-device-computer-use','gaming-controllers','Gaming with controllers','Bermain game dengan kontroler',3),
 ('digital-device-computer-use','ar-vr-headset-use','AR/VR headset use','Penggunaan headset AR/VR',4),
 ('social-interaction-communication','conversation','Face-to-face conversation (consented)','Percakapan tatap muka (dengan persetujuan)',1),
 ('social-interaction-communication','sign-language','Sign language','Bahasa isyarat',2),
 ('social-interaction-communication','group-collaboration','Group collaboration tasks','Tugas kolaborasi kelompok',3),
 ('energy-utilities-field-service','solar-panel-maintenance','Solar panel installation and maintenance','Instalasi dan perawatan panel surya',1),
 ('energy-utilities-field-service','meter-reading-inspection','Meter reading and site inspection','Pembacaan meteran dan inspeksi lokasi',2),
 ('energy-utilities-field-service','hvac-service','HVAC service','Servis HVAC/AC',3),
 ('energy-utilities-field-service','telecom-tower-work','Telecom and network field work','Pekerjaan lapangan telekomunikasi',4),
 ('textile-garment','sewing-machine','Sewing machine operation','Pengoperasian mesin jahit',1),
 ('textile-garment','garment-cutting','Fabric cutting and pattern work','Pemotongan kain dan pola',2),
 ('textile-garment','ironing-pressing','Ironing and pressing','Menyetrika dan press',3),
 ('textile-garment','garment-inspection','Garment inspection and packing','Inspeksi dan pengemasan garmen',4),
 ('education-training-demonstration','procedure-demonstration','Step-by-step procedure demonstration','Demonstrasi prosedur langkah demi langkah',1),
 ('education-training-demonstration','safety-training','Workplace safety training','Pelatihan keselamatan kerja',2),
 ('education-training-demonstration','classroom-experiments','Classroom experiments (adults)','Eksperimen kelas (dewasa)',3),
 ('pets-animal-care','pet-feeding-grooming','Pet feeding and grooming','Memberi makan dan merawat hewan peliharaan',1),
 ('pets-animal-care','dog-walking','Dog walking','Mengajak anjing berjalan',2),
 ('personal-care-grooming','hair-styling','Hair styling','Penataan rambut',1),
 ('personal-care-grooming','makeup-application','Makeup application','Merias wajah',2),
 ('healthcare-clinical','first-aid-cpr','First aid and CPR training','Pelatihan P3K dan CPR',1),
 ('healthcare-clinical','pharmacy-dispensing','Pharmacy dispensing','Penyiapan obat di apotek',2),
 ('caregiving-children-elderly','elderly-assistance','Elderly assistance','Pendampingan lansia',1),
 ('caregiving-children-elderly','childcare','Childcare','Pengasuhan anak',2)
)
insert into public.capture_taxonomy_nodes(parent_id,slug,level,label_en,label_id,sort_order,sensitive,status)
select p.id, s.slug, 2, s.label_en, s.label_id, s.sort_order, p.sensitive, case when p.sensitive then 'inactive' else 'active' end
from sub s join public.capture_taxonomy_nodes p on p.slug=s.parent_slug and p.level=1
on conflict(slug) do nothing;

-- 3. Freelancer onboarding capability profile ------------------------------------------------------------------------
create table if not exists public.freelancer_onboarding_profiles (
 user_id uuid primary key references public.profiles(id) on delete cascade,
 activity_slugs text[] not null default '{}' check(cardinality(activity_slugs)<=80),
 capture jsonb not null default '{}'::jsonb check(jsonb_typeof(capture)='object' and pg_column_size(capture)<=8192),
 annotation jsonb not null default '{}'::jsonb check(jsonb_typeof(annotation)='object' and pg_column_size(annotation)<=8192),
 qa jsonb not null default '{}'::jsonb check(jsonb_typeof(qa)='object' and pg_column_size(qa)<=8192),
 languages text[] not null default '{}' check(cardinality(languages)<=20),
 weekly_hours smallint check(weekly_hours is null or weekly_hours between 1 and 80),
 created_at timestamptz not null default now(),
 updated_at timestamptz not null default now()
);
create or replace function public.freelancer_onboarding_profile_guard() returns trigger
language plpgsql security definer set search_path=pg_catalog,public as $$
begin
 if exists(select 1 from unnest(new.activity_slugs) s
           where not exists(select 1 from public.capture_taxonomy_nodes n where n.slug=s and n.status='active')) then
   raise exception 'activity categories must be active taxonomy entries' using errcode='23514';
 end if;
 if exists(select 1 from unnest(new.languages) l where l !~ '^[a-z]{2,3}$') then
   raise exception 'languages must be ISO 639 codes' using errcode='23514';
 end if;
 new.updated_at := now();
 return new;
end $$;
revoke all on function public.freelancer_onboarding_profile_guard() from public,anon,authenticated;
drop trigger if exists freelancer_onboarding_profiles_guard on public.freelancer_onboarding_profiles;
create trigger freelancer_onboarding_profiles_guard before insert or update on public.freelancer_onboarding_profiles
 for each row execute function public.freelancer_onboarding_profile_guard();

alter table public.freelancer_onboarding_profiles enable row level security;
drop policy if exists freelancer_onboarding_profiles_own on public.freelancer_onboarding_profiles;
create policy freelancer_onboarding_profiles_own on public.freelancer_onboarding_profiles for all to egvox_api
 using (user_id=auth.uid()) with check (user_id=auth.uid());
drop policy if exists freelancer_onboarding_profiles_review on public.freelancer_onboarding_profiles;
create policy freelancer_onboarding_profiles_review on public.freelancer_onboarding_profiles for select to egvox_api
 using (public.has_permission('verification.review',null));
revoke all on public.freelancer_onboarding_profiles from public,anon,authenticated;
grant select,insert,update on public.freelancer_onboarding_profiles to egvox_api;

-- 4. Enterprise inquiry data-need profile -----------------------------------------------------------------------------
alter table public.enterprise_inquiries add column if not exists specification jsonb not null default '{}'::jsonb;
alter table public.enterprise_inquiries drop constraint if exists enterprise_inquiries_specification_check;
alter table public.enterprise_inquiries add constraint enterprise_inquiries_specification_check
 check(jsonb_typeof(specification)='object' and pg_column_size(specification)<=8192);

commit;
