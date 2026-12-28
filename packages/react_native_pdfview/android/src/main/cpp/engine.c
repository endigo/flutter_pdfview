#include <android/bitmap.h>
#include <jni.h>
#ifdef __ANDROID__
#include <android/hardware_buffer_jni.h>
#include <string.h>
#endif
#include "flutter_pdfview_engine.h"

#define BRIDGE(method) Java_dev_fpv_pdfview_Engine_##method

JNIEXPORT jint JNICALL BRIDGE(snapshot)(JNIEnv *env, jobject self, jbyteArray path,
                                         jbyteArray cache, jboolean temporary) {
    if (fpv_abi_version() != 5) return FPV_ERR_INTERNAL;
    jbyte *p = (*env)->GetByteArrayElements(env, path, NULL);
    if (!p) return FPV_ERR_INTERNAL;
    jbyte *c = (*env)->GetByteArrayElements(env, cache, NULL);
    jint result = FPV_ERR_INTERNAL;
    if (c) {
        result = fpv_snapshot_path((uint8_t *)p, (*env)->GetArrayLength(env, path),
                                   (uint8_t *)c, (*env)->GetArrayLength(env, cache),
                                   temporary ? FPV_TEMPORARY : 0);
        (*env)->ReleaseByteArrayElements(env, cache, c, JNI_ABORT);
    }
    (*env)->ReleaseByteArrayElements(env, path, p, JNI_ABORT);
    return result;
}

JNIEXPORT jint JNICALL BRIDGE(open)(JNIEnv *env, jobject self, jint snapshot, jbyteArray password) {
    if (!password) return fpv_open_snapshot(snapshot, NULL, 0);
    jsize length = (*env)->GetArrayLength(env, password);
    if (!length) return fpv_open_snapshot(snapshot, (const uint8_t *)"", 0);
    jbyte *p = (*env)->GetByteArrayElements(env, password, NULL);
    if (!p) return FPV_ERR_INTERNAL;
    jint result = fpv_open_snapshot(snapshot, (uint8_t *)p, length);
    (*env)->ReleaseByteArrayElements(env, password, p, JNI_ABORT);
    return result;
}

JNIEXPORT void JNICALL BRIDGE(close)(JNIEnv *env, jobject self, jint handle) {
    fpv_close(handle);
}

JNIEXPORT jint JNICALL BRIDGE(count)(JNIEnv *env, jobject self, jint doc) {
    return fpv_page_count(doc);
}

JNIEXPORT jint JNICALL BRIDGE(sizes)(JNIEnv *env, jobject self, jint doc, jfloatArray sizes) {
    jfloat *data = (*env)->GetFloatArrayElements(env, sizes, NULL);
    if (!data) return FPV_ERR_INTERNAL;
    jint result = fpv_page_sizes(doc, data, (*env)->GetArrayLength(env, sizes));
    (*env)->ReleaseFloatArrayElements(env, sizes, data, 0);
    return result;
}

JNIEXPORT jint JNICALL BRIDGE(render)(JNIEnv *env, jobject self, jint doc, jint page, jfloat scale,
                                      jint x, jint y, jint order, jboolean dark, jobject bitmap) {
    AndroidBitmapInfo info;
    void *pixels;
    if (AndroidBitmap_getInfo(env, bitmap, &info) != ANDROID_BITMAP_RESULT_SUCCESS ||
        info.format != ANDROID_BITMAP_FORMAT_RGBA_8888 || info.stride != info.width * 4 ||
        AndroidBitmap_lockPixels(env, bitmap, &pixels) != ANDROID_BITMAP_RESULT_SUCCESS) {
        return FPV_ERR_INTERNAL;
    }
    jint result = fpv_render(doc, page, scale, x, y, info.width, info.height,
                             dark ? FPV_RENDER_DARK : 0, order,
                             pixels, (size_t)info.height * info.stride);
    AndroidBitmap_unlockPixels(env, bitmap);
    return result;
}

#ifdef __ANDROID__
// A positive result tells the caller to retry with a software bitmap.
JNIEXPORT jint JNICALL BRIDGE(renderHardware)(JNIEnv *env, jobject self, jint doc, jint page, jfloat scale,
                                              jint x, jint y, jint order, jboolean dark, jobject target) {
    if (__builtin_available(android 26, *)) {
        AHardwareBuffer *buffer = AHardwareBuffer_fromHardwareBuffer(env, target);
        if (!buffer) return 1;
        AHardwareBuffer_Desc info;
        AHardwareBuffer_describe(buffer, &info);
        if (info.format != AHARDWAREBUFFER_FORMAT_R8G8B8A8_UNORM || info.stride < info.width ||
            !info.width || !info.height || info.width > 8192 || info.height > 8192) return 1;
        void *address;
        if (AHardwareBuffer_lock(buffer, AHARDWAREBUFFER_USAGE_CPU_WRITE_OFTEN | AHARDWAREBUFFER_USAGE_CPU_READ_OFTEN,
                                 -1, NULL, &address) != 0) return 1;
        uint8_t *pixels = address;
        const size_t row = info.width * 4;
        jint status = fpv_render(doc, page, scale, x, y, info.width, info.height,
                                 dark ? FPV_RENDER_DARK : 0, order, pixels, row * info.height);
        // The engine writes packed rows. Expand backwards in the same allocation.
        if (status == 0 && info.stride > info.width) {
            for (size_t i = info.height - 1; i > 0; --i) {
                memmove(pixels + i * info.stride * 4, pixels + i * row, row);
            }
        }
        return AHardwareBuffer_unlock(buffer, NULL) == 0 ? status : 1;
    }
    return 1;
}
#endif

JNIEXPORT jbyteArray JNICALL BRIDGE(query)(JNIEnv *env, jobject self, jint doc, jint page, jint kind,
                                          jintArray status) {
    uint8_t *data = NULL;
    size_t length = 0;
    jint result = kind == 1 ? fpv_page_links(doc, page, &data, &length)
                  : kind == 2 ? fpv_outline(doc, &data, &length)
                              : fpv_page_text(doc, page, &data, &length);
    if (result < 0) {
        (*env)->SetIntArrayRegion(env, status, 0, 1, &result);
        return NULL;
    }
    jbyteArray bytes = length <= INT32_MAX ? (*env)->NewByteArray(env, (jsize)length) : NULL;
    if (bytes) (*env)->SetByteArrayRegion(env, bytes, 0, (jsize)length, (jbyte *)data);
    fpv_free(data, length);
    return bytes;
}
