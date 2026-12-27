// Renders the native app icon and launch assets from source/egvox-mark.png, the EgvoX mark that the owner supplied.
// Owner decision 2026-12-28: Capture keeps the EgvoX logo and adds the word "Capture" in Inter Bold below it.
// The artwork is only scaled and placed: no redraw, recolour, crop or rotation (docs/design-system/brand-and-logo.md).
// Needs Playwright with Chromium and an installed Inter Bold. Run by hand when the mark changes: node packages/design-system/capture/assets/render.cjs
const { chromium } = require('playwright');
const fs = require('fs');
const path = require('path');

const root = path.resolve(__dirname, '../../../..');
const mark = `<img src="data:image/png;base64,${fs.readFileSync(path.join(__dirname, 'source/egvox-mark.png')).toString('base64')}">`;
const tokens = fs.readFileSync(path.join(root, 'packages/design-system/tokens.ts'), 'utf8');
const teal700 = /teal700:\s*['"]#([0-9A-Fa-f]{6})['"]/.exec(tokens)[1].toUpperCase();

const write = (file, data) => {
  const target = path.join(__dirname, file);
  fs.mkdirSync(path.dirname(target), { recursive: true });
  fs.writeFileSync(target, data);
};
const json = (file, value) => write(file, JSON.stringify(value, null, 2) + '\n');
const info = { author: 'xcode', version: 1 };

(async () => {
  const browser = await chromium.launch();
  const page = await browser.newPage();
  // `unit` is the diameter of the circle that must contain the whole lockup.
  const lockup = async (file, size, unit, { background, tile } = {}) => {
    const art = unit * 0.72;
    await page.setViewportSize({ width: size, height: size });
    await page.setContent(`<style>
      @font-face{font-family:Lockup;src:local("Inter Bold"),local("Inter-Bold")}
      html,body{margin:0;background:${background || 'transparent'}}
      i{position:absolute;inset:0;background:#FFFFFF;border-radius:${size * (112 / 512)}px}
      img{position:absolute;width:${art}px;left:${(size - art) / 2}px;top:${size / 2 - unit * 0.445}px}
      b{position:absolute;left:0;right:0;top:${size / 2 + unit * 0.21}px;text-align:center;font:700 ${unit * 0.175}px/1.2 Lockup;letter-spacing:-0.01em;color:#${teal700}}
    </style>${tile ? '<i></i>' : ''}${mark}<b>Capture</b>`);
    await page.evaluate(async () => {
      if (!(await document.fonts.load('700 20px Lockup')).length) throw new Error('Inter Bold is not installed');
    });
    write(file, await page.screenshot({ omitBackground: !background }));
  };

  // The mark alone, 56 units wide, for the sign-in header.
  const brandMark = async (file, scale) => {
    await page.setViewportSize({ width: 56 * scale, height: 56 * scale });
    await page.setContent(`<style>body{margin:0;height:100vh;display:flex;align-items:center}img{width:100%}</style>${mark}`);
    write(file, await page.screenshot({ omitBackground: true }));
  };

  // Android: 108dp adaptive foreground, also usable as windowSplashScreenAnimatedIcon on a white icon background.
  for (const [density, scale] of [['mdpi', 1], ['hdpi', 1.5], ['xhdpi', 2], ['xxhdpi', 3], ['xxxhdpi', 4]]) {
    await lockup(`android/res/mipmap-${density}/ic_launcher_foreground.png`, 108 * scale, 66 * scale);
    await brandMark(`android/res/drawable-${density}/capture_brand_mark.png`, scale);
  }
  const adaptive = `<?xml version="1.0" encoding="utf-8"?>
<adaptive-icon xmlns:android="http://schemas.android.com/apk/res/android">
    <background android:drawable="@color/ic_launcher_background" />
    <foreground android:drawable="@mipmap/ic_launcher_foreground" />
</adaptive-icon>
`;
  write('android/res/mipmap-anydpi-v26/ic_launcher.xml', adaptive);
  write('android/res/mipmap-anydpi-v26/ic_launcher_round.xml', adaptive);
  write('android/res/values/capture_launch_colors.xml', `<?xml version="1.0" encoding="utf-8"?>
<resources>
    <color name="ic_launcher_background">#FFFFFF</color>
    <color name="capture_splash_background">#${teal700}</color>
</resources>
`);

  // iOS: one opaque 1024 icon (the system applies the corner mask) and a launch tile with its own white surface.
  const catalog = 'ios/Assets.xcassets';
  json(`${catalog}/Contents.json`, { info });
  await lockup(`${catalog}/AppIcon.appiconset/AppIcon.png`, 1024, 940, { background: '#FFFFFF' });
  json(`${catalog}/AppIcon.appiconset/Contents.json`, {
    images: [{ filename: 'AppIcon.png', idiom: 'universal', platform: 'ios', size: '1024x1024' }], info,
  });
  for (const scale of [1, 2, 3]) {
    await lockup(`${catalog}/LaunchMark.imageset/LaunchMark@${scale}x.png`, 112 * scale, 106 * scale, { tile: true });
    await brandMark(`${catalog}/BrandMark.imageset/BrandMark@${scale}x.png`, scale);
  }
  for (const name of ['LaunchMark', 'BrandMark']) {
    json(`${catalog}/${name}.imageset/Contents.json`, {
      images: [1, 2, 3].map((s) => ({ filename: `${name}@${s}x.png`, idiom: 'universal', scale: `${s}x` })), info,
    });
  }
  const channel = (i) => `0x${teal700.slice(i, i + 2)}`;
  json(`${catalog}/LaunchBackground.colorset/Contents.json`, {
    colors: [{ color: { 'color-space': 'srgb', components: { alpha: '1.000', blue: channel(4), green: channel(2), red: channel(0) } }, idiom: 'universal' }], info,
  });
  await browser.close();
})();
