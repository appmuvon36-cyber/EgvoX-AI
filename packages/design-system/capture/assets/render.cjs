// Renders the native app icon and launch assets from the approved mark, public/icon.svg.
// Owner decision 2026-12-28: Capture keeps the EgvoX logo and adds the word "Capture" in Inter Bold below it.
// The artwork is only scaled and placed: no redraw, recolour, crop or rotation (docs/design-system/brand-and-logo.md).
// Needs Playwright with Chromium and an installed Inter Bold. Run by hand when the mark changes: node packages/design-system/capture/assets/render.cjs
const { chromium } = require('playwright');
const fs = require('fs');
const path = require('path');

const root = path.resolve(__dirname, '../../../..');
const svg = fs.readFileSync(path.join(root, 'public/icon.svg'), 'utf8');
const tileRect = /<rect width="512" height="512" rx="112" fill="#FFFFFF"\/>/;
if (!tileRect.test(svg)) throw new Error('public/icon.svg changed: review the tile handling before rendering');
const mark = svg.replace(tileRect, '');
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
    const art = unit * 0.8;
    await page.setViewportSize({ width: size, height: size });
    await page.setContent(`<style>
      @font-face{font-family:Lockup;src:local("Inter Bold"),local("Inter-Bold")}
      html,body{margin:0;background:${background || 'transparent'}}
      i{position:absolute;inset:0;background:#FFFFFF;border-radius:${size * (112 / 512)}px}
      svg{position:absolute;width:${art}px;height:${art}px;left:${(size - art) / 2}px;top:${size / 2 - unit * 0.53}px}
      b{position:absolute;left:0;right:0;top:${size / 2 + unit * 0.2}px;text-align:center;font:700 ${unit * 0.175}px/1.2 Lockup;letter-spacing:-0.01em;color:#${teal700}}
    </style>${tile ? '<i></i>' : ''}${mark}<b>Capture</b>`);
    await page.evaluate(async () => {
      if (!(await document.fonts.load('700 20px Lockup')).length) throw new Error('Inter Bold is not installed');
    });
    write(file, await page.screenshot({ omitBackground: !background }));
  };

  // Android: 108dp adaptive foreground, also usable as windowSplashScreenAnimatedIcon on a white icon background.
  for (const [density, scale] of [['mdpi', 1], ['hdpi', 1.5], ['xhdpi', 2], ['xxhdpi', 3], ['xxxhdpi', 4]]) {
    await lockup(`android/res/mipmap-${density}/ic_launcher_foreground.png`, 108 * scale, 66 * scale);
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
  }
  json(`${catalog}/LaunchMark.imageset/Contents.json`, {
    images: [1, 2, 3].map((s) => ({ filename: `LaunchMark@${s}x.png`, idiom: 'universal', scale: `${s}x` })), info,
  });
  const channel = (i) => `0x${teal700.slice(i, i + 2)}`;
  json(`${catalog}/LaunchBackground.colorset/Contents.json`, {
    colors: [{ color: { 'color-space': 'srgb', components: { alpha: '1.000', blue: channel(4), green: channel(2), red: channel(0) } }, idiom: 'universal' }], info,
  });
  await browser.close();
})();
