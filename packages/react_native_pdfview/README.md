# @endigo/react-native-pdfview

A fast PDF viewer for React Native on **iOS and Android**. Open a file, a URL or bytes, then read,
search, select and copy text, follow links and jump through the table of contents.

It draws pages with its own engine, written in Rust, so a document looks and works the same on both
platforms. It is the engine of [flutter_pdfview](https://pub.dev/packages/flutter_pdfview).

<p>
  <img src="https://raw.githubusercontent.com/endigo/flutter_pdfview/main/packages/react_native_pdfview/doc/reader.png" width="160" alt="A page of an illustrated Arabic story, read from right to left">
  <img src="https://raw.githubusercontent.com/endigo/flutter_pdfview/main/packages/react_native_pdfview/doc/search.png" width="160" alt="A found word highlighted on a page">
  <img src="https://raw.githubusercontent.com/endigo/flutter_pdfview/main/packages/react_native_pdfview/doc/contents.png" width="160" alt="The table of contents of a document">
  <img src="https://raw.githubusercontent.com/endigo/flutter_pdfview/main/packages/react_native_pdfview/doc/thumbnails.png" width="160" alt="Six pages as thumbnails">
  <img src="https://raw.githubusercontent.com/endigo/flutter_pdfview/main/packages/react_native_pdfview/doc/dark.png" width="160" alt="A page in dark mode">
</p>

- Vertical and horizontal scrolling, one page at a time, right to left
- Pinch and double tap to zoom, with your own limits
- Search with highlights, text selection and copying
- Table of contents, links inside the document and to the web
- Password-protected documents, dark mode, page thumbnails
- Downloads with progress, request headers and an offline cache
- The text of a page, with the place of every character

**This is an early version.** The API can still change before 1.0. Please
[report what does not work](https://github.com/endigo/flutter_pdfview/issues).

## Requirements

| | |
| --- | --- |
| React Native | 0.89 or later, with the New Architecture |
| React | 19.3 or later |
| iOS | 15.1 or later, with Swift Package Manager (CocoaPods is not supported) |
| Android | 7.0 (API 24) or later, on ARM and 64-bit x86. 32-bit x86 emulators do not work |
| Expo | A development build with SDK 59, which is in beta. SDK 58 and Expo Go do not work |

## Install

```sh
npm install @endigo/react-native-pdfview
```

**Android** needs no setup.

**iOS**: apps created with React Native 0.89 use Swift Package Manager, and `npx react-native run-ios`
finds the package. Before you build in Xcode itself, run `npx react-native spm update`. An older app
that still uses CocoaPods moves over with `npx react-native spm add --deintegrate`.

**Expo SDK 59 beta**: set `expo.ios.useCocoaPods` to `false` in `app.json`, then run
`npx expo prebuild` and make a native build. No config plugin is needed. We have tried this in the iOS
simulator only.

The engine adds about 5 MB to an app for each processor architecture.

## Use

```tsx
import {PdfView} from '@endigo/react-native-pdfview';

export function Reader() {
  return (
    <PdfView
      style={{flex: 1}}
      source={{uri: 'https://example.com/guide.pdf', cache: true}}
      onLoad={({pageCount}) => console.log(pageCount, 'pages')}
      onError={({code, message}) => console.warn(code, message)}
    />
  );
}
```

The view needs a size, such as `flex: 1`. Use a ref to control it:

```tsx
import {useRef} from 'react';
import {Button} from 'react-native';
import {PdfView, type PdfViewRef} from '@endigo/react-native-pdfview';

export function PagedReader({path}: {path: string}) {
  const pdf = useRef<PdfViewRef>(null);
  return (
    <>
      <PdfView ref={pdf} style={{flex: 1}} source={path} horizontal enablePaging fitPolicy="page" />
      <Button title="First page" onPress={() => pdf.current?.setPage(0)} />
    </>
  );
}
```

## Pages, zoom and links

Pages start at **0**. Coordinates are PDF points measured from the top left of the rotated crop box. Rectangles are `[left, top, right, bottom]`. The view needs a nonzero size.

- The default layout scrolls vertically and fits each page to the width. `horizontal` changes the axis. `rtl` reverses horizontal page order. `enablePaging` reserves at least one viewport per page and settles after a swipe. `fitPolicy` accepts `width`, `height` or `page`. Spacing is in layout units at zoom 1 and scales with the document.
- `page` overrides `initialPage`. The reader samples `initialPage` on open. Setting or changing `page` jumps once. Removing it keeps the current position. The reader scrolls independently between changes. `setPage(index)` clamps to the document and `goToPoint({page, x, y})` reveals a destination.
- `setZoom(value)` animates around the center. Zoom 1 is the fitted size. Double tap zooms around the tap unless `enableDoubleTapZoom={false}`. Defaults are 1–4. The zoom limits, layout, spacing and color can change without reopening the file.
- `colorMode` accepts `light`, `dark` or `system` and takes precedence over `nightMode`. Dark mode uses the engine's luminance inversion. `backgroundColor` changes the space around pages.
- `getOutline()` returns a tree of titles with optional `children`, `page`, `target: [x, y]` or `uri`. `getPageLinks(page)` returns destinations with hit rectangles. Pass a destination to `followLink()` to handle it like a tap. Return `false` from `onPressLink` to veto either kind of link. The callback may return a promise. Only HTTP(S) addresses open externally.

## Sources and lifetime

| Input | Example |
| --- | --- |
| App-readable path, file URI or Android content URI | `source={path}` or `source={{uri}}` |
| Native asset | `source={{asset: 'guide.pdf'}}` or `source="asset:///guide.pdf"` |
| Memory | `source={bytes}` for a Uint8Array, `source={{bytes}}`, `source={{base64}}` or a PDF base64 data URI |
| HTTP(S) GET | `source={{uri, headers: {Authorization: token}, cache: true}}` |

Put assets in Android's `src/main/assets` and Xcode's Copy Bundle Resources. The host needs read permission for content URIs. Prefer a file to large byte arrays because bytes cross the React Native boundary as base64. HTTP depends on the host's transport policy. HTTP(S) sources need the internet permission on Android, which new React Native apps already have.

Plain strings are always paths or URIs. Only HTTP(S) requests accept headers and caching. Downloads use separate workers and send no ambient cookies. Once a redirect changes scheme, host or effective port, the remaining requests omit custom headers and validators, including on a return to the original origin. A 304 on that part of the chain is an error.

The disk cache is opt-in. A digest of the URL and canonical request headers partitions entries. The reader sends ETag and Last-Modified validators only to the URL that served the PDF. A 304 reuses that exact copy. If another reader replaced it, the request retries without validators. A 200 replaces the file, and a transport failure can use the latest saved copy. HTTP failures such as 401 and 403 surface as errors. Responses marked `no-store` are excluded. A 304 with `no-store` lets the current open finish and removes the saved copy. Up to 16 downloads and 128 MiB are kept in the app cache, which the OS may purge. Cached PDFs are ordinary files. Leave caching off for documents that must not persist or be available offline. Downloads still pass through a temporary file in the app's private storage. If the app is killed at that moment, the first download after a later launch removes the leftover once it is an hour old.

`onLoadProgress` receives `{loaded, total, status}` in bytes. The total can be null. Status is `downloading`, `downloaded`, `validated` or `offline`. Open waits for the complete file. Changing the source or unmounting cancels the transfer and invalidates pending view requests. Work already executing inside the engine may finish before its resources are released. Remount to reload an unchanged source.

Pass `password`, or handle `onPasswordRequired({incorrect})` and call `ref.current?.unlock(password)`. The view retains its snapshot for retries, including an empty password. Without this callback password failures reach `onError`. Errors and rejected queries carry `code` and `message`. Codes include `invalid`, `passwordMissing`, `passwordIncorrect`, `unsupportedEncryption`, `argument`, `tooLarge`, `file`, `network`, `memory`, `link`, `notReady`, `cancelled` and `internal`.

## Text and images

Use the ref after `onLoad` to reuse the open document.

```ts
const outline = await reader.getOutline();
const {text, boxes} = await reader.getPageText(0);
const {matches} = await reader.searchText('chapter', {caseSensitive: false});
console.log(matches.length, 'matches, the first on page', matches[0]?.page);
reader.nextMatch();
reader.previousMatch();
reader.clearSearch();
const preview = await reader.renderPage(0, {width: 240});
```

- The flat `boxes` array has four coordinates per UTF-16 code unit. A page with no embedded text has no searchable words. There is no OCR.
- Search matches literal text across whitespace runs, including common ligatures. `searchText()` returns `{matches, current, truncated}`, and `onSearchResultChanged` receives the same. `matches` is a list of `{page, start, end, text, rects}`, and `current` is the index of the highlighted match, or −1 without matches. Navigation wraps. A new search or `clearSearch()` cancels the previous search. Results stop after 8 Mi UTF-16 units or 250,000 rectangles and indicate truncation.
- Long press a word, drag either handle within the page and tap Copy. `onTextSelectionChanged` receives `{page, start, end, text, rects}` or null. The end is exclusive. `clearSelection()` dismisses it. `enableCopy={false}` hides Copy and makes `copySelection()` return false. `enableSelection={false}` disables selection. These are UI controls. Apps can still read the text through the API.
- Images are PNG data URIs with pixel dimensions. Use `<Image source={{uri: preview.uri}} style={{width: preview.width, height: preview.height}} />`. Width defaults to 240 and can be 1–2048 pixels. Height is limited to 4096 pixels and the image to 4,194,304 pixels. Set `dark` to override the viewer color for a thumbnail.
- The standalone exports `getPageText(source, page, password?)`, `getPageTextWithPositions(source, page, password?)` and `renderPage(source, page, {width, dark, password}?)` each open a separate snapshot. They return a string, a positioned page and a PNG descriptor respectively.

## Migrating from react-native-pdf

Use a named `PdfView` import. The following mapping covers the [published reader API](https://github.com/wonday/react-native-pdf/blob/master/README.md#configuration).

| Existing usage | @endigo/react-native-pdfview |
| --- | --- |
| `source={{uri, headers, cache}}` | Same keys. Cache revalidates on each open. Only GET is supported. |
| `bundle-assets://...` or PDF asset ID | Add a native asset and pass `{asset: 'name.pdf'}`. |
| `page={1}`, `setPage(1)` | `page={0}`, `setPage(0)` for the first page. Subtract one from old page numbers. |
| `horizontal`, `enablePaging`, `spacing`, `password` | Same prop names. |
| `enableRTL` | `rtl` with `horizontal`. |
| `fitPolicy={0 / 1 / 2}` | `'width'`, `'height'`, `'page'`, respectively. |
| `scale`, `minScale`, `maxScale` | `setZoom(value)`, `minZoom`, `maxZoom`. |
| `enableDoubleTapZoom` | Same name. |
| `onLoadComplete(count, path, size, table)` | `onLoad({pageCount})`, then `getOutline()`. Private cache paths stay native. |
| `onPageChanged(page, count)` | `onPageChanged({page})`. Keep the count from `onLoad`. |
| `onPageSingleTap(page, x, y)` | `onTap({page, x, y})` in PDF points. |
| `onPressLink(uri)` | `onPressLink({uri, page, target})`. Return false to stop navigation. |
| `onLoadProgress(fraction)` | Compute `loaded / total` when total is positive. |
| `onError(error)` | `onError({code, message})`. |

## License

MIT. The engine contains other open source software: see
[THIRD_PARTY_LICENSES.txt](https://github.com/endigo/flutter_pdfview/blob/main/packages/react_native_pdfview/THIRD_PARTY_LICENSES.txt).
To work on this package, see
[CONTRIBUTING.md](https://github.com/endigo/flutter_pdfview/blob/main/packages/react_native_pdfview/CONTRIBUTING.md).
