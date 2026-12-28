#include <android/bitmap.h>
#include <jni.h>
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
