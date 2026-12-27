import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { test } from 'node:test';
import { contrast, loadPalette, loadSources, render, validate } from './generate.mjs';

const sources = loadSources();
const withString = (entry) => ({ ...sources, strings: { sample_key: entry } });

test('committed tokens and strings pass every rule', () => assert.deepEqual(validate(sources), []));

test('palette is read from the shared EgvoX tokens', () => {
  const palette = loadPalette();
  assert.equal(palette['brand.teal700'], '#027F86');
  assert.equal(palette['neutral.0'], '#FFFFFF');
  assert.equal(palette['semantic.dark.info.fg'], '#9BC5EF');
});

test('contrast matches the WCAG reference value', () => assert.equal(contrast('#FFFFFF', '#000000').toFixed(1), '21.0'));

test('white text on the bright gradient end is rejected', () => {
  const tokens = structuredClone(sources.tokens);
  tokens.brandGradient.textMaxPosition = 100;
  assert.match(validate({ ...sources, tokens }).join(), /gradient: text at 100%/);
});

test('missing translation, placeholder mismatch and forbidden wording are rejected', () => {
  assert.match(validate(withString({ phase: 'C2', en: 'Hi', id: '' })).join(), /missing id/);
  assert.match(validate(withString({ phase: 'C2', en: '{a} left', id: '{b} lagi' })).join(), /placeholders differ/);
  assert.match(validate(withString({ phase: 'C2', en: 'Escrow', id: 'Dana' })).join(), /forbidden wording/);
});

test('placeholder numbers follow the EN order in both languages', () => {
  const s = withString({ phase: 'C2', en: "{a}'s {b}", id: '{b} milik {a}' });
  const android = Object.values(render(s, 'android', 'C2'));
  assert.ok(android[1].includes("%1$s\\'s %2$s"));
  assert.ok(android[2].includes('%2$s milik %1$s'));
  assert.ok(Object.values(render(s, 'ios', 'C2'))[3].includes('"%2$@ milik %1$@"'));
});

test('strings from later phases are left out', () => {
  const xml = Object.values(render(sources, 'android', 'C2'))[1];
  assert.ok(xml.includes('signin_action'));
  assert.ok(!xml.includes('earnings_withdraw'));
  assert.throws(() => render(sources, 'android', 'C99'), /Invalid phase/);
});

test('launch assets match store and platform rules', () => {
  const png = (file) => {
    const data = readFileSync(new URL(`./assets/${file}`, import.meta.url));
    return { width: data.readUInt32BE(16), height: data.readUInt32BE(20), colorType: data[25] };
  };
  // App Store icons must be 1024x1024 without an alpha channel (PNG colour type 2).
  assert.deepEqual(png('ios/Assets.xcassets/AppIcon.appiconset/AppIcon.png'), { width: 1024, height: 1024, colorType: 2 });
  for (const [density, size] of [['mdpi', 108], ['hdpi', 162], ['xhdpi', 216], ['xxhdpi', 324], ['xxxhdpi', 432]]) {
    assert.deepEqual(png(`android/res/mipmap-${density}/ic_launcher_foreground.png`), { width: size, height: size, colorType: 6 });
  }
});
