import { ImageResponse } from 'next/og';

// Static brand card used as the default social preview (no business data).
export const alt = 'EgvoX — Egocentric video, data annotation and dataset operations';
export const size = { width: 1200, height: 630 };
export const contentType = 'image/png';

export default function OpenGraphImage() {
  return new ImageResponse(
    (
      <div style={{ width: '100%', height: '100%', display: 'flex', flexDirection: 'column', justifyContent: 'center', padding: 80, background: 'linear-gradient(135deg,#014F54 0%,#027F86 60%,#04A3AB 100%)', color: '#fff', fontFamily: 'sans-serif' }}>
        <div style={{ fontSize: 88, fontWeight: 800, letterSpacing: -2 }}>EgvoX</div>
        <div style={{ fontSize: 44, fontWeight: 600, marginTop: 24, maxWidth: 1000 }}>The Human Experience Data Network</div>
        <div style={{ fontSize: 30, marginTop: 28, opacity: 0.9, maxWidth: 1040 }}>Egocentric video collection · Data annotation · QA · Managed dataset operations</div>
      </div>
    ),
    size,
  );
}
