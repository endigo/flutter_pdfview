# flutter_pdfview documentation site

The source of <https://endigo.github.io/flutter_pdfview/>, built with
[Starlight](https://starlight.astro.build). Pages are Markdown files under
`src/content/docs/`; the sidebar is in `astro.config.mjs`.

```bash
cd website
npm ci
npm run dev        # http://localhost:4321/flutter_pdfview/
npm run build      # into dist/
```

Screenshots come from the repository's `doc/` folder (`scripts/copy-media.mjs`
copies them before each run). Link to other pages from the site root, as in
`[Text layer](/guides/text-layer/)`: the base path is added for you.

`.github/workflows/docs.yml` builds the site and the example app for the web, puts
the app under `/demo/`, and deploys both to GitHub Pages on every push to `main`.
To try the demo locally, build it into `public/demo/`:

```bash
packages/flutter_pdfview_rust/tool/build_wasm.sh   # needs the wasm32-unknown-unknown Rust target
cd packages/flutter_pdfview/example
flutter build web --wasm --base-href /flutter_pdfview/demo/ --output ../../../website/public/demo
```
