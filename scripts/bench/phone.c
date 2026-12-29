// One document, one engine and one process. No Flutter runtime is involved.
#include "flutter_pdfview_engine.h"

#include <dlfcn.h>
#include <inttypes.h>
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/resource.h>
#include <time.h>
#include <zlib.h>

#define LOAD(name) __typeof__(&fpv_##name) name = symbol(library, "fpv_" #name)

static void *symbol(void *library, const char *name) {
    void *address = dlsym(library, name);
    if (!address) {
        fprintf(stderr, "%s\n", dlerror());
        exit(1);
    }
    return address;
}

static int checked(const char *step, int result) {
    if (result < 0) {
        fprintf(stderr, "%s failed (%d)\n", step, result);
        exit(1);
    }
    return result;
}

static double now(void) {
    struct timespec t;
    if (clock_gettime(CLOCK_MONOTONIC, &t)) exit(1);
    return t.tv_sec * 1000.0 + t.tv_nsec / 1e6;
}

static long peak_kib(void) {
    struct rusage usage;
    if (getrusage(RUSAGE_SELF, &usage)) exit(1);
#ifdef __APPLE__
    return usage.ru_maxrss / 1024;
#else
    return usage.ru_maxrss;
#endif
}

static void *allocate(size_t bytes) {
    void *data = malloc(bytes);
    if (!data) exit(1);
    return data;
}

typedef struct {
    float scale;
    int width, height;
} Page;

static Page fit(const float *size, int width, int height) {
    const double scale = fmin(width / (double)size[0], height / (double)size[1]);
    return (Page){(float)scale, (int)fmax(1, ceil(size[0] * scale - .001)),
                  (int)fmax(1, ceil(size[1] * scale - .001))};
}

typedef struct {
    __typeof__(&fpv_render) render;
    int doc;
    uint32_t order;
    uint8_t *pixels;
} Session;

static double draw(Session *s, int index, Page page, int x, int y, int width, int height) {
    const double start = now();
    checked("render", s->render(s->doc, index, page.scale, x, y, width, height, 0,
                                s->order++, s->pixels, (size_t)width * height * 4));
    return now() - start;
}

int main(int argc, char **argv) {
    if (argc != 3 && (argc != 4 || strcmp(argv[3], "--edge1024"))) {
        fprintf(stderr, "usage: %s ./engine.so document.pdf [--edge1024]\n", argv[0]);
        return 2;
    }
    const int width = argc == 4 ? 1024 : 1080;
    const int height = argc == 4 ? 1024 : 1920;
    const double start = now();
    void *library = dlopen(argv[1], RTLD_NOW | RTLD_LOCAL);
    if (!library) {
        fprintf(stderr, "%s\n", dlerror());
        return 1;
    }
    LOAD(abi_version);
    LOAD(snapshot_path);
    LOAD(open_snapshot);
    LOAD(page_count);
    LOAD(page_sizes);
    LOAD(missing_fonts);
    LOAD(render);
    LOAD(close);
    if (abi_version() != 5) {
        fprintf(stderr, "Expected ABI 5\n");
        return 1;
    }
    const double loaded = now();
    const int snapshot = checked("snapshot", snapshot_path((const uint8_t *)argv[2],
        strlen(argv[2]), (const uint8_t *)".", 1, 0));
    const double read = now();
    const int doc = checked("open", open_snapshot(snapshot, NULL, 0));
    const double opened = now();
    const int pages = checked("count", page_count(doc));
    if (pages == 0) return 1;
    float *sizes = allocate(2 * (size_t)pages * sizeof(float));
    if (checked("sizes", page_sizes(doc, sizes, 2 * (size_t)pages)) != 2 * pages) return 1;
    checked("fonts", missing_fonts(doc));
    close(snapshot);
    Page page = fit(sizes, width, height);
    const double sized = now();
    const size_t bytes = (size_t)page.width * page.height * 4;
    Session session = {render, doc, 0, allocate(bytes)};
    const double allocated = now();
    double first_draw = draw(&session, 0, page, 0, 0, page.width, page.height);
    const double rendered = now();
    const long first_peak = peak_kib();

    // A host memory copy is only a proxy for handing off the RGBA buffer.
    const double copy_start = now();
    uint8_t *copy = allocate(bytes);
    memcpy(copy, session.pixels, bytes);
    const double copy_ms = now() - copy_start;
    const uint32_t first_crc = crc32(0, copy, (uInt)bytes);
    free(copy);

    Page zoom = page;
    zoom.scale *= 2.5f;
    const double zoom_ms = draw(&session, 0, zoom, page.width * 3 / 4,
                                page.height * 3 / 4, page.width, page.height);
    const uint32_t zoom_crc = crc32(0, session.pixels, (uInt)bytes);
    const int tw = page.width < 512 ? page.width : 512;
    const int th = page.height < 512 ? page.height : 512;
    double tiles_ms = 0;
    uint32_t tiles_crc = 0;
    for (int tile = 0; tile < 4; tile++) {
        tiles_ms += draw(&session, 0, zoom, (tile % 2) * tw, (tile / 2) * th, tw, th);
        tiles_crc = crc32(tiles_crc, session.pixels, (uInt)(tw * th * 4));
    }
    free(session.pixels);
    double next_ms = 0;
    uint32_t next_crc = 0;
    if (pages > 1) {
        Page next = fit(sizes + 2, width, height);
        const size_t length = (size_t)next.width * next.height * 4;
        session.pixels = allocate(length);
        next_ms = draw(&session, 1, next, 0, 0, next.width, next.height);
        next_crc = crc32(0, session.pixels, (uInt)length);
        free(session.pixels);
    }
    free(sizes);
    close(doc);
    printf("{\"pages\":%d,\"width\":%d,\"height\":%d,"
           "\"load_ms\":%.6f,\"snapshot_ms\":%.6f,\"parse_ms\":%.6f,"
           "\"sizes_ms\":%.6f,\"alloc_ms\":%.6f,\"draw_ms\":%.6f,"
           "\"first_ms\":%.6f,\"copy_ms\":%.6f,\"zoom_ms\":%.6f,"
           "\"tiles_ms\":%.6f,\"next_ms\":%.6f,\"first_kib\":%ld,\"peak_kib\":%ld,"
           "\"first_crc\":\"%08x\",\"zoom_crc\":\"%08x\",\"tiles_crc\":\"%08x\","
           "\"next_crc\":\"%08x\"}\n",
           pages, page.width, page.height, loaded - start, read - loaded, opened - read,
           sized - opened, allocated - sized, first_draw, rendered - loaded, copy_ms,
           zoom_ms, tiles_ms, next_ms, first_peak, peak_kib(), first_crc, zoom_crc,
           tiles_crc, next_crc);
    return 0;
}
