# IngUn Explorer website

Static site, no build step. Vercel serves this folder.

- `release.js`: version, download URLs, sizes and the per-platform feature table. While `published` is `false`, the site shows "being prepared" and no links.
- `index.html`: Thai text. English text is in `EN` in `app.js`, matched by `data-i`.
- `manual.html`, `manual.css`, `manual.js`: the user guide at `/manual`. Its words, Thai and English, are in `manual-text.js`; describe only what the published version does. It shares the `theme` and `lang` settings, the fonts and the `img/tour/` pictures with the main page.
- `board.html`, `board.css`, `board.js`: the community board at `/board`. Posts live in Supabase; the tables, limits and moderation are in `../supabase/migrations/`, with tests in `../supabase/tests/`. If the inline theme script changes, update its hash in the page's Content-Security-Policy. `.github/workflows/board-keepalive.yml` reads the board daily, because free Supabase projects pause after a quiet week.
- `privacy.html`: the privacy policy at `/privacy`, Thai and English. Google requires it for signing in to Google Drive; keep it true when the app starts to use other data.
- `style.css`: the colour tokens match the app's `lib/ui/theme.dart`. Both follow the logo: its blue `#0052f5` and its navy `#071045`.

Font: Anuphan, SIL Open Font License (`fonts/OFL.txt`).

`img/tour/`: app screenshots with sample files, for Mac at the top level, then `windows/` and `android/` with the same names. The pictures in `img/` were taken with the green theme of 1.5.0 and older, then recoloured to the blue one; replace them with new screenshots when there are some. The photos in them come from flutter_gallery_assets (`licenses/flutter-gallery-assets.txt`). The MacBook Air and iMac frames are adapted from modern-devices.css (`licenses/modern-devices.txt`).

`vercel.json` sets a Content-Security-Policy. The theme script in each page's `<head>` is allowed by its hash, so a changed script needs a new hash. A new outside address must be added to `connect-src`.
