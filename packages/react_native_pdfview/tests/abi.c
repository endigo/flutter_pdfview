#include "flutter_pdfview_engine.h"
#include <assert.h>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

static int snapshot(const char *path) {
    int id = fpv_snapshot_path((const uint8_t *)path, strlen(path), NULL, 0, 0);
    assert(id > 0);
    return id;
}

static void *read_text(void *handle) {
    int doc = *(int *)handle;
    uint8_t *data = NULL;
    size_t len = 0;
    assert(fpv_page_text(doc, 0, &data, &len) == 0);
    const char expected[] = "Alpha searchable Beta";
    assert(memmem(data, len, expected, strlen(expected)));
    fpv_free(data, len);
    assert(fpv_page_text(doc, 3, &data, &len) == FPV_ERR_ARGUMENT);
    return NULL;
}

int main(int argc, char **argv) {
    assert(argc == 3 && fpv_abi_version() == 5);
    char copy[] = "sample.XXXXXX";
    int fd = mkstemp(copy);
    assert(fd >= 0);
    FILE *source = fopen(argv[1], "rb");
    assert(source);
    uint8_t buffer[4096];
    size_t size;
    while ((size = fread(buffer, 1, sizeof buffer, source)) > 0)
        assert(write(fd, buffer, size) == (ssize_t)size);
    assert(feof(source));
    fclose(source);
    close(fd);
    int id = snapshot(copy);
    assert(unlink(copy) == 0);
    int doc = fpv_open_snapshot(id, NULL, 0);
    fpv_close(id);
    assert(fpv_page_count(doc) == 3);
    float sizes[6];
    assert(fpv_page_sizes(doc, sizes, 6) == 6);
    assert(sizes[0] == 612 && sizes[1] == 792);

    pthread_t worker;
    assert(pthread_create(&worker, NULL, read_text, &doc) == 0);
    uint8_t region[256 * 96 * 4], strip[612 * 160 * 4];
    assert(fpv_render(doc, 0, 1, 0, 0, 612, 160, 0, 1, strip, sizeof strip) == 0);
    assert(fpv_render(doc, 0, 1, 64, 32, 256, 96, 0, 2, region, sizeof region) == 0);
    assert(memchr(region, 0, sizeof region));
    for (int row = 0; row < 96; row++)
        assert(memcmp(region + row * 256 * 4, strip + ((row + 32) * 612 + 64) * 4, 256 * 4) == 0);
    assert(pthread_join(worker, NULL) == 0);
    fpv_close(doc);
    assert(fpv_page_count(doc) == FPV_ERR_ARGUMENT);

    id = snapshot(argv[2]);
    assert(fpv_open_snapshot(id, NULL, 0) == FPV_ERR_PASSWORD_MISSING);
    assert(fpv_open_snapshot(id, (const uint8_t *)"", 0) == FPV_ERR_PASSWORD_INCORRECT);
    doc = fpv_open_snapshot(id, (const uint8_t *)"hunter2", 7);
    assert(fpv_page_count(doc) == 2);
    fpv_close(id);
    fpv_close(doc);
    printf("ABI v%u snapshot, concurrent text and crop, ownership and password retries passed\n",
           fpv_abi_version());
}
