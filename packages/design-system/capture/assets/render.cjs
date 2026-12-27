// Renders the native app icon and launch assets from the approved mark, public/icon.svg.
// The artwork is only scaled and placed: no redraw, recolour, crop or rotation (docs/design-system/brand-and-logo.md).
// Needs Playwright with Chromium. Run by hand when the mark changes: node packages/design-system/capture/assets/render.cjs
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
// The mark reaches 227 of 256 units from centre, so 74dp is the largest artwork inside the 66dp safe circle.
const ANDROID_ART_DP = 72;
const info = { author: 'xcode', version: 1 };

(async () => {
  const browser = await chromium.launch();
  const page = await browser.newPage();
  const render = async (file, size, art, artSize, background) => {
    const offset = (size - artSize) / 2;
    await page.setViewportSize({ width: size, height: size });
    await page.setContent(
      `<style>html,body{margin:0;background:${background || 'transparent'}}svg{position:absolute;left:${offset}px;top:${offset}px;width:${artSize}px;height:${artSize}px}</style>${art}`,
    );
    write(file, await page.screenshot({ omitBackground: !background }));
  };

  // Android: 108dp adaptive foreground, also usable as windowSplashScreenAnimatedIcon on a white icon background.
  for (const [density, scale] of [['mdpi', 1], ['hdpi', 1.5], ['xhdpi', 2], ['xxhdpi', 3], ['xxxhdpi', 4]]) {
    await render(`android/res/mipmap-${density}/ic_launcher_foreground.png`, 108 * scale, mark, ANDROID_ART_DP * scale);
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
  await render(`${catalog}/AppIcon.appiconset/AppIcon.png`, 1024, mark, 1024, '#FFFFFF');
  json(`${catalog}/AppIcon.appiconset/Contents.json`, {
    images: [{ filename: 'AppIcon.png', idiom: 'universal', platform: 'ios', size: '1024x1024' }], info,
  });
  for (const scale of [1, 2, 3]) {
    await render(`${catalog}/LaunchMark.imageset/LaunchMark@${scale}x.png`, 112 * scale, svg, 112 * scale);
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
