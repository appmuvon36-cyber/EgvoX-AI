// Onboarding option labels (English / Bahasa Indonesia). Values are identical to backend/shared/onboarding_options.py,
// which validates them; a backend test keeps both lists in sync.
export type Opt = readonly [value: string, en: string, id: string];
export const label = (o: Opt, locale: string) => (locale === 'id' ? o[2] : o[1]);

export const DEVICE_TYPES: Opt[] = [
  ['smartphone', 'Smartphone', 'Smartphone'],
  ['action_camera', 'Action camera (GoPro, DJI, Insta360)', 'Kamera aksi (GoPro, DJI, Insta360)'],
  ['smart_glasses', 'Smart / camera glasses (Ray-Ban Meta, Aria)', 'Kacamata pintar / berkamera (Ray-Ban Meta, Aria)'],
  ['camera_360', '360° camera', 'Kamera 360°'],
  ['body_camera', 'Body-worn camera', 'Kamera tubuh (body cam)'],
  ['head_mounted_rig', 'Head-mounted multi-camera rig', 'Rig multi-kamera di kepala'],
  ['mirrorless_dslr', 'Mirrorless / DSLR camera', 'Kamera mirrorless / DSLR'],
  ['depth_camera', 'Depth camera (RealSense, ZED, LiDAR)', 'Kamera kedalaman (RealSense, ZED, LiDAR)'],
  ['stereo_camera', 'Stereo camera', 'Kamera stereo'],
  ['vr_ar_headset', 'VR/AR headset with passthrough', 'Headset VR/AR dengan passthrough'],
  ['data_glove', 'Data glove / hand-tracking wearable', 'Sarung tangan data / pelacak tangan'],
  ['other', 'Other device', 'Perangkat lain'],
];
export const PHONE_PLATFORMS: Opt[] = [['ios', 'iPhone (iOS)', 'iPhone (iOS)'], ['android', 'Android', 'Android']];
export const MOUNTS: Opt[] = [
  ['head_strap', 'Head strap', 'Tali kepala (head strap)'], ['helmet', 'Helmet mount', 'Dudukan helm'], ['glasses', 'Glasses-mounted', 'Terpasang di kacamata'],
  ['chest_harness', 'Chest harness', 'Harness dada'], ['shoulder', 'Shoulder mount', 'Dudukan bahu'], ['wrist', 'Wrist mount', 'Dudukan pergelangan'],
  ['handheld', 'Handheld', 'Dipegang tangan'], ['gimbal', 'Gimbal', 'Gimbal'], ['tripod', 'Tripod (exocentric)', 'Tripod (eksosentris)'], ['vehicle_mount', 'Vehicle mount', 'Dudukan kendaraan'],
];
export const RESOLUTIONS: Opt[] = [['720p', '720p HD', '720p HD'], ['1080p', '1080p Full HD', '1080p Full HD'], ['1440p', '1440p (2K)', '1440p (2K)'], ['4k', '4K UHD', '4K UHD'], ['5k_plus', '5K or higher', '5K atau lebih']];
export const FRAME_RATES: Opt[] = [['24', '24 fps', '24 fps'], ['30', '30 fps', '30 fps'], ['60', '60 fps', '60 fps'], ['120', '120 fps', '120 fps'], ['240', '240 fps', '240 fps']];
export const CAPTURE_FEATURES: Opt[] = [
  ['stabilization', 'Electronic/optical stabilization', 'Stabilisasi elektronik/optik'], ['wide_fov', 'Wide / ultra-wide field of view', 'Sudut pandang lebar / ultra-wide'],
  ['audio', 'Audio recording', 'Perekaman audio'], ['imu', 'IMU / motion sensor logs', 'Log IMU / sensor gerak'], ['gps', 'GPS metadata', 'Metadata GPS'],
  ['depth', 'Depth data', 'Data kedalaman'], ['eye_gaze', 'Eye gaze tracking', 'Pelacakan arah pandang mata'], ['hand_tracking', 'Hand tracking', 'Pelacakan tangan'],
  ['low_light', 'Good low-light performance', 'Kinerja baik di cahaya rendah'], ['hdr', 'HDR video', 'Video HDR'], ['time_sync', 'Multi-device time sync', 'Sinkronisasi waktu multi-perangkat'], ['raw_log', 'RAW / log profile', 'Profil RAW / log'],
];
export const ENVIRONMENTS: Opt[] = [
  ['home', 'Home', 'Rumah'], ['kitchen', 'Kitchen', 'Dapur'], ['office', 'Office', 'Kantor'], ['workshop', 'Workshop / garage', 'Bengkel / garasi'],
  ['factory', 'Factory floor', 'Lantai pabrik'], ['warehouse', 'Warehouse', 'Gudang'], ['retail_store', 'Retail store', 'Toko ritel'], ['restaurant', 'Restaurant / café', 'Restoran / kafe'],
  ['farm', 'Farm / plantation', 'Pertanian / perkebunan'], ['construction_site', 'Construction site', 'Lokasi konstruksi'], ['laboratory', 'Laboratory', 'Laboratorium'],
  ['outdoor_urban', 'Outdoor – urban', 'Luar ruang – perkotaan'], ['outdoor_nature', 'Outdoor – nature', 'Luar ruang – alam'], ['vehicle', 'Vehicle interior', 'Interior kendaraan'], ['gym_sports', 'Gym / sports venue', 'Gym / arena olahraga'],
];
export const ANNOTATION_TYPES: Opt[] = [
  ['bounding_box', 'Bounding boxes', 'Bounding box'], ['polygon', 'Polygons', 'Poligon'], ['semantic_segmentation', 'Semantic segmentation', 'Segmentasi semantik'],
  ['instance_segmentation', 'Instance segmentation', 'Segmentasi instance'], ['keypoints_pose', 'Body keypoints / pose', 'Keypoint tubuh / pose'], ['hand_pose', 'Hand pose (21 keypoints)', 'Pose tangan (21 keypoint)'],
  ['hand_object_interaction', 'Hand–object interaction', 'Interaksi tangan–objek'], ['action_segmentation', 'Temporal action segmentation', 'Segmentasi aksi temporal'],
  ['activity_classification', 'Activity / scene classification', 'Klasifikasi aktivitas / adegan'], ['object_tracking', 'Object tracking', 'Pelacakan objek'],
  ['video_captioning', 'Video captioning', 'Captioning video'], ['narration_dense_description', 'Narration / dense description', 'Narasi / deskripsi padat'],
  ['cuboid_3d', '3D cuboids', 'Kuboid 3D'], ['point_cloud_lidar', 'Point cloud / LiDAR', 'Point cloud / LiDAR'], ['depth_annotation', 'Depth annotation', 'Anotasi kedalaman'],
  ['gaze_annotation', 'Gaze annotation', 'Anotasi arah pandang'], ['audio_transcription', 'Audio transcription', 'Transkripsi audio'],
  ['robot_trajectory_labeling', 'Robot trajectory / action labeling', 'Pelabelan trajektori / aksi robot'], ['task_success_labeling', 'Task success / failure labeling', 'Pelabelan keberhasilan / kegagalan tugas'],
  ['llm_preference_rlhf', 'Preference ranking (RLHF)', 'Peringkat preferensi (RLHF)'], ['text_classification', 'Text classification', 'Klasifikasi teks'],
];
export const ANNOTATION_TOOLS: Opt[] = [
  ['cvat', 'CVAT', 'CVAT'], ['label_studio', 'Label Studio', 'Label Studio'], ['labelbox', 'Labelbox', 'Labelbox'], ['v7_darwin', 'V7 Darwin', 'V7 Darwin'],
  ['supervisely', 'Supervisely', 'Supervisely'], ['superannotate', 'SuperAnnotate', 'SuperAnnotate'], ['encord', 'Encord', 'Encord'], ['roboflow', 'Roboflow', 'Roboflow'],
  ['basic_ai', 'BasicAI', 'BasicAI'], ['segments_ai', 'Segments.ai', 'Segments.ai'], ['kili', 'Kili', 'Kili'], ['scale_studio', 'Scale Studio', 'Scale Studio'],
  ['vgg_via', 'VGG Image Annotator', 'VGG Image Annotator'], ['elan', 'ELAN', 'ELAN'], ['custom_internal', 'Client internal tools', 'Tools internal klien'], ['other', 'Other', 'Lainnya'],
];
export const QA_TYPES: Opt[] = [
  ['annotation_review', 'Annotation review', 'Review anotasi'], ['capture_review', 'Video capture review', 'Review rekaman video'],
  ['consensus_adjudication', 'Consensus / adjudication', 'Konsensus / adjudikasi'], ['gold_set_creation', 'Gold-set creation', 'Pembuatan gold set'],
  ['guideline_writing', 'Guideline writing', 'Penulisan pedoman'], ['rights_consent_review', 'Rights & consent review', 'Review hak & persetujuan'],
  ['technical_validation', 'Technical validation (codec, fps, metadata)', 'Validasi teknis (codec, fps, metadata)'], ['metrics_reporting', 'Quality metrics reporting', 'Pelaporan metrik kualitas'],
];
export const LANGUAGES: Opt[] = [
  ['id', 'Indonesian', 'Bahasa Indonesia'], ['en', 'English', 'Inggris'], ['ms', 'Malay', 'Melayu'], ['jv', 'Javanese', 'Jawa'], ['su', 'Sundanese', 'Sunda'],
  ['zh', 'Chinese', 'Mandarin'], ['ja', 'Japanese', 'Jepang'], ['ko', 'Korean', 'Korea'], ['th', 'Thai', 'Thai'], ['vi', 'Vietnamese', 'Vietnam'], ['tl', 'Filipino', 'Filipino'],
  ['hi', 'Hindi', 'Hindi'], ['ar', 'Arabic', 'Arab'], ['es', 'Spanish', 'Spanyol'], ['pt', 'Portuguese', 'Portugis'], ['fr', 'French', 'Prancis'], ['de', 'German', 'Jerman'],
  ['ru', 'Russian', 'Rusia'], ['tr', 'Turkish', 'Turki'], ['bn', 'Bengali', 'Bengali'],
];
export const USE_CASES: Opt[] = [
  ['robot_learning_manipulation', 'Robot learning – manipulation', 'Pembelajaran robot – manipulasi'], ['humanoid_embodied_ai', 'Humanoid / embodied AI', 'Humanoid / embodied AI'],
  ['autonomous_mobile_robots', 'Autonomous mobile robots', 'Robot bergerak otonom'], ['action_recognition', 'Action & activity recognition', 'Pengenalan aksi & aktivitas'],
  ['ar_vr_assistants', 'AR/VR assistants', 'Asisten AR/VR'], ['smart_glasses_ai', 'Smart-glasses AI', 'AI kacamata pintar'],
  ['industrial_process_analytics', 'Industrial process analytics', 'Analitik proses industri'], ['workplace_safety', 'Workplace safety', 'Keselamatan kerja'],
  ['retail_analytics', 'Retail analytics', 'Analitik ritel'], ['foundation_model_pretraining', 'Foundation-model pretraining', 'Pretraining foundation model'],
  ['evaluation_benchmark', 'Evaluation benchmark', 'Benchmark evaluasi'], ['other', 'Other', 'Lainnya'],
];
export const MODALITIES: Opt[] = [
  ['rgb_egocentric', 'RGB egocentric video', 'Video egocentric RGB'], ['rgb_exocentric', 'RGB exocentric video', 'Video eksosentris RGB'], ['stereo', 'Stereo video', 'Video stereo'],
  ['depth', 'Depth', 'Kedalaman (depth)'], ['imu', 'IMU', 'IMU'], ['audio', 'Audio', 'Audio'], ['eye_gaze', 'Eye gaze', 'Arah pandang mata'], ['hand_pose', 'Hand pose', 'Pose tangan'],
  ['body_pose', 'Body pose', 'Pose tubuh'], ['point_cloud', 'Point cloud', 'Point cloud'], ['robot_proprioception', 'Robot proprioception', 'Propriosepsi robot'],
  ['gripper_state', 'Gripper state', 'Status gripper'], ['narration_text', 'Narration text', 'Teks narasi'],
];
export const DELIVERY_FORMATS: Opt[] = [
  ['mp4_jsonl', 'MP4 + JSONL', 'MP4 + JSONL'], ['mp4_coco', 'MP4 + COCO', 'MP4 + COCO'], ['rosbag', 'ROS bag', 'ROS bag'], ['lerobot_hf', 'LeRobot / Hugging Face', 'LeRobot / Hugging Face'],
  ['rlds_tfds', 'RLDS / TFDS', 'RLDS / TFDS'], ['webdataset', 'WebDataset', 'WebDataset'], ['hdf5', 'HDF5', 'HDF5'], ['custom', 'Custom format', 'Format khusus'],
];
