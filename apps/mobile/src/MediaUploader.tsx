// Phase 18 native secure upload (Master PRD Phase 18 "Secure upload workflow"): pick a video, compute its SHA-256 on device,
// open a private upload session for the authorized Work Order (FastAPI), upload resumably over TUS, then complete. The server
// re-verifies checksum, size and type, scans for malware and quarantines the file before any review.
import { useRef, useState } from 'react';
import { View } from 'react-native';
import * as DocumentPicker from 'expo-document-picker';
import { useApi } from './api';
import { useI18n } from './i18n';
import { Body, Button, Notice } from './ui';
import { sha256Uri, tusUploadUri, type UploadContract } from './upload';

const MIME_BY_EXT: Record<string, string> = { mp4: 'video/mp4', mov: 'video/quicktime', qt: 'video/quicktime', mkv: 'video/x-matroska', webm: 'video/webm' };
const ALLOWED = Object.values(MIME_BY_EXT);

export function MediaUploader({ workOrderId, replaceFor, onDone }: { workOrderId: string; replaceFor?: { id: string; title: string } | null; onDone: () => void }) {
  const api = useApi(); const { t } = useI18n();
  const [phase, setPhase] = useState<'idle' | 'hashing' | 'uploading' | 'completing'>('idle');
  const [progress, setProgress] = useState(0); const [error, setError] = useState(''); const [notice, setNotice] = useState('');
  const cancelled = useRef(false);
  const start = async () => {
    setError(''); setNotice(''); cancelled.current = false;
    const picked = await DocumentPicker.getDocumentAsync({ type: ALLOWED, copyToCacheDirectory: true, multiple: false });
    if (picked.canceled || !picked.assets?.length) return;
    const asset = picked.assets[0];
    const ext = (asset.name.split('.').pop() || '').toLowerCase();
    const mime = asset.mimeType && ALLOWED.includes(asset.mimeType) ? asset.mimeType : MIME_BY_EXT[ext];
    if (!mime) { setError(t('Choose an MP4, MOV, MKV or WebM video.', 'Pilih video MP4, MOV, MKV, atau WebM.')); return; }
    try {
      setPhase('hashing'); setProgress(0);
      const { sha256, size } = await sha256Uri(asset.uri, (d, total) => setProgress(total ? d / total : 0), () => cancelled.current);
      const session = await api<{ id: string; upload: UploadContract }>('/work-orders/' + workOrderId + '/media/upload-sessions',
        { method: 'POST', idempotent: true, body: { filename: asset.name, mime_type: mime, size_bytes: size, sha256, ...(replaceFor ? { media_file_id: replaceFor.id } : {}) } });
      setPhase('uploading'); setProgress(0);
      try {
        await tusUploadUri(asset.uri, size, session.id, session.upload, (sent) => setProgress(size ? sent / size : 0), () => cancelled.current);
      } catch (e) {
        if (cancelled.current) await api('/media/upload-sessions/' + session.id + '/cancel', { method: 'POST', body: {} }).catch(() => undefined);
        throw e;
      }
      setPhase('completing');
      await api('/media/upload-sessions/' + session.id + '/complete', { method: 'POST', body: {} });
      setNotice(t('Uploaded. The file is now in quarantine for verification, scanning and review.', 'Terunggah. File kini di karantina untuk verifikasi, pemindaian, dan review.'));
      onDone();
    } catch (e) {
      const msg = e instanceof Error ? e.message : '';
      setError(msg === 'canceled' ? t('Upload canceled.', 'Unggah dibatalkan.') : msg === 'expired' ? t('The upload session expired. Start again.', 'Sesi unggah kedaluwarsa. Mulai lagi.')
        : msg && !/^[a-z_0-9]+$/.test(msg) ? msg : t('The upload failed. Check your connection and try again; it resumes where it stopped.', 'Unggah gagal. Periksa koneksi lalu coba lagi; unggah dilanjutkan dari posisi terakhir.'));
    } finally { setPhase('idle'); }
  };
  const busy = phase !== 'idle';
  return <View style={{ marginTop: 8 }}>
    <Notice error={error} notice={notice} />
    {busy ? <View><Body muted>{phase === 'hashing' ? t('Computing SHA-256 checksum…', 'Menghitung checksum SHA-256…') : phase === 'uploading' ? t('Uploading privately (resumable)…', 'Mengunggah secara privat (dapat dilanjutkan)…') : t('Registering the file…', 'Mendaftarkan file…')} {Math.round(progress * 100)}%</Body>
      <Button variant="secondary" label={t('Cancel', 'Batalkan')} onPress={() => { cancelled.current = true; }} /></View>
      : <Button label={replaceFor ? t(`Upload replacement for ${replaceFor.title}`, `Unggah pengganti untuk ${replaceFor.title}`) : t('Upload video', 'Unggah video')} onPress={() => void start()} />}
  </View>;
}
