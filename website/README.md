# IngUn Explorer website

Static site, no build step. Vercel serves this folder.

- `release.js`: version, download URLs, sizes and the per-platform feature table. While `published` is `false`, the site shows "being prepared" and no links.
- `index.html`: Thai text. English text is in `EN` in `app.js`, matched by `data-i`.
- `style.css`: the colour tokens match the app's `lib/ui/theme.dart`.

Font: Anuphan, SIL Open Font License (`fonts/OFL.txt`).

`img/tour/`: app screenshots with sample files, for Mac at the top level, then `windows/` and `android/` with the same names. The photos in them come from flutter_gallery_assets (`licenses/flutter-gallery-assets.txt`). The MacBook Air and iMac frames are adapted from modern-devices.css (`licenses/modern-devices.txt`).
