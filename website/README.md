# IngUn Explorer website

Static site, no build step. Vercel serves this folder.

- `release.js`: version, download URLs, sizes and the per-platform feature table. While `published` is `false`, the site shows "being prepared" and no links.
- `index.html`: Thai text. English text is in `EN` in `app.js`, matched by `data-i`.
- `style.css`: the colour tokens match the app's `lib/ui/theme.dart`.

Font: Anuphan, SIL Open Font License (`fonts/OFL.txt`).
