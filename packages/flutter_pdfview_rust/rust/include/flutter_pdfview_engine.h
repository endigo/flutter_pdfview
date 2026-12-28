/* C ABI of flutter_pdfview_engine, version 4.
 *
 * The same functions are exported by the native libraries and, unmangled and
 * without any imports, by the WebAssembly module (size_t is 32 bits there).
 *
 * Functions returning int32_t return >= 0 on success and an FPV_ERR_* code on
 * failure. Functions never unwind into the caller. A document may be used from
 * several threads at once. Geometry is in points after page rotation, origin
 * at the top left of the crop box, y down.
 */
#ifndef FLUTTER_PDFVIEW_ENGINE_H
#define FLUTTER_PDFVIEW_ENGINE_H
#include <stddef.h>
#include <stdint.h>

#define FPV_ERR_INVALID (-1)
#define FPV_ERR_PASSWORD_MISSING (-2)
#define FPV_ERR_PASSWORD_INCORRECT (-3)
#define FPV_ERR_UNSUPPORTED_ENCRYPTION (-4)
#define FPV_ERR_ARGUMENT (-5)
#define FPV_ERR_TOO_LARGE (-6)
#define FPV_ERR_FILE (-7)
#define FPV_ERR_INTERNAL (-100)

#define FPV_RENDER_DARK 1u

uint32_t fpv_abi_version(void);

/* Memory shared with the caller. len must match on free. Null when len is 0. */
uint8_t *fpv_alloc(size_t len);
void fpv_free(uint8_t *ptr, size_t len);

/* All opens accept up to 1024 MiB on 64-bit, 512 MiB on 32-bit including wasm.
 * Copies data. password may be null (none given), UTF-8. Returns a handle > 0. */
int32_t fpv_open(const uint8_t *data, size_t len, const uint8_t *password, size_t password_len);
/* Shares an exact fpv_alloc buffer. Stop writing before this call and call
 * fpv_free afterwards on success or failure. The document holds its own reference. */
int32_t fpv_open_buffer(const uint8_t *data, size_t len, const uint8_t *password, size_t password_len);
/* Reads a snapshot of a regular file. UTF-8 paths, no terminator. Null cache
 * selects the system default. Linux and Android read a large file in place.
 * If it changes and cannot be kept, every call on the document returns
 * FPV_ERR_FILE. FPV_ERR_FILE on wasm. Normally flags must be 0.
 * FPV_TEMPORARY grants permission to unlink an exclusively owned private copy
 * with no other writers. Caller removes it if it still exists upon return. */
#define FPV_TEMPORARY 1u
int32_t fpv_open_path(const uint8_t *path, size_t len, const uint8_t *password, size_t password_len,
                      const uint8_t *cache, size_t cache_len, uint32_t flags);
/* Same paths and flags as fpv_open_path. Returns a private snapshot handle
 * for password retries. Close it with fpv_close even if no attempt succeeds.
 * fpv_open_snapshot returns a separate document handle on success. */
int32_t fpv_snapshot_path(const uint8_t *path, size_t len, const uint8_t *cache, size_t cache_len,
                          uint32_t flags);
int32_t fpv_open_snapshot(int32_t snapshot, const uint8_t *password, size_t password_len);
void fpv_close(int32_t doc);

/* Fonts that the app supplies for text that neither the document nor the device
 * has a font for. Scripts are bits: 1 << the index of a PdfScript in Dart.
 *
 * Offer the scripts that there are fonts for before opening documents. A
 * document then reports those that it needs. Add their fonts, then refresh the
 * document and draw it again. */
void fpv_offer_fonts(uint32_t scripts);
int32_t fpv_missing_fonts(int32_t doc);
/* Shares an exact fpv_alloc buffer, like fpv_open_buffer. Takes TrueType and
 * OpenType fonts of up to 64 MiB. Returns the scripts that it can draw, or
 * FPV_ERR_INVALID if it can draw none of the given ones. */
int32_t fpv_add_font(const uint8_t *data, size_t len, uint32_t scripts);
/* Returns the scripts that are still missing. After an error the document is as
 * before. */
int32_t fpv_refresh_fonts(int32_t doc);

int32_t fpv_page_count(int32_t doc);
/* Writes width, height pairs; capacity counts floats. Returns floats written. */
int32_t fpv_page_sizes(int32_t doc, float *out, size_t capacity);

/* Draws a width x height pixel region at (x, y) of the page scaled by scale
 * pixels per point, as premultiplied RGBA over opaque white.
 * out_len must be width * height * 4. width and height are 1..=8192.
 * order counts the caller's requests: when decoded scans do not all fit in
 * memory, the one of the highest order is kept. */
int32_t fpv_render(int32_t doc, int32_t page, float scale, int32_t x, int32_t y,
                   int32_t width, int32_t height, uint32_t flags, uint32_t order,
                   uint8_t *out, size_t out_len);

/* These write a UTF-8 JSON buffer to free with fpv_free(*out, *out_len).
 *
 * text:  {"text": "...", "boxes": [l, t, r, b, ...]}
 *        four numbers per UTF-16 code unit of text; see PdfTextPage in Dart.
 * links: [{"rect": [l, t, r, b], "uri": "..."},
 *         {"rect": [l, t, r, b], "page": 3, "target": [x, y]}]  target optional
 * outline: [{"title": "...", "page": 3, "target": [x, y], "uri": "...",
 *            "children": [...]}]  all but title optional */
int32_t fpv_page_text(int32_t doc, int32_t page, uint8_t **out, size_t *out_len);
int32_t fpv_page_links(int32_t doc, int32_t page, uint8_t **out, size_t *out_len);
int32_t fpv_outline(int32_t doc, uint8_t **out, size_t *out_len);

#endif
