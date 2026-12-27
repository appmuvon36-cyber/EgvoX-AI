# EgvoX Capture tokens and strings

One source for the native Capture apps. Screens and states: `docs/capture/CAPTURE_SCREEN_STATES.md`.

- `tokens.json`: semantic roles that reference `../tokens.ts`. No hex values here.
- `strings.json`: EN/ID app copy, tagged with the Capture phase that first shows it.
- `assets/`: app icon and launch assets for both platforms, copied into the apps as is. `assets/render.cjs` rebuilds them from `assets/source/egvox-mark.png`, which `assets/extract-mark.py` cuts from the owner's icon master.
- `generate.mjs`: writes the Android and iOS files and rejects failed contrast, missing translations, mismatched placeholders and forbidden wording.

```bash
node packages/design-system/capture/generate.mjs --phase C2 --platform android
node packages/design-system/capture/generate.mjs --phase C2 --platform ios
node packages/design-system/capture/generate.mjs --phase C2 --platform android --check   # CI: exit 1 if stale
node --test packages/design-system/capture/generate.test.mjs
```

Raise `--phase` only when that phase is authorized. Task text, legal text, QA reason labels (`qa_reason_codes.label_en/label_id`)
and voice prompts come from the server and never belong in `strings.json`.
