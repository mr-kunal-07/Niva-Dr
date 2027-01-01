// Thin Android bridge for Telegram TinyASR v10. A single Java executor owns
// all model and session handles. No native handles cross the Flutter channel.
#include <android/asset_manager.h>
#include <android/asset_manager_jni.h>
#include <jni.h>
#include <stdint.h>
#include <string.h>
#include "tinyasr.h"

#define NIVA(name) Java_in_nivaclinic_niva_1clinic_TinyASR_##name
#define MODEL(handle) ((tinyasr_models *)(uintptr_t) (handle))
#define SESSION(handle) ((tinyasr_session *)(uintptr_t) (handle))

// The model files live in the signed APK. No model downloads or writable
// external storage are needed. tinyasr_load copies the input during loading.
JNIEXPORT jlong JNICALL NIVA(load)(JNIEnv *env, jclass cls, jobject assets, jboolean hindi) {
    AAssetManager *manager = AAssetManager_fromJava(env, assets);
    if (!manager || tinyasr_version() != 10) return 0;
    const char *name = hindi ? "tinyasr/hi-mr-ur.tzf" : "tinyasr/en-ru-uk.tzf";
    AAsset *model = AAssetManager_open(manager, name, AASSET_MODE_BUFFER);
    AAsset *vad = AAssetManager_open(manager, "tinyasr/silero_vad.onnx", AASSET_MODE_BUFFER);
    tinyasr_models *result = NULL;
    if (model && vad) {
        const uint8_t *weights = AAsset_getBuffer(model);
        const uint8_t *activity = AAsset_getBuffer(vad);
        if (weights && activity) {
            result = tinyasr_load(weights, AAsset_getLength(model), activity, AAsset_getLength(vad), NULL, 0);
        }
    }
    if (model) AAsset_close(model);
    if (vad) AAsset_close(vad);
    if (result) tinyasr_set_threads(result, 2);
    return (jlong)(uintptr_t) result;
}

JNIEXPORT void JNICALL NIVA(unload)(JNIEnv *env, jclass cls, jlong model) {
    tinyasr_free(MODEL(model));
}

JNIEXPORT jlong JNICALL NIVA(open)(JNIEnv *env, jclass cls, jlong model, jboolean hindi) {
    return (jlong)(uintptr_t) tinyasr_session_new(MODEL(model), hindi ? "hi-Deva" : "en", NULL, 4, 0, NULL, 0);
}

// TinyASR returns UTF-8 (not JNI's modified UTF-8). Copy the borrowed JSON
// before the next call and decode it in Java, including Indic and non-BMP text.
static jbyteArray copy_events(JNIEnv *env, const char *events) {
    if (!events) return NULL;
    const jsize size = (jsize) strlen(events);
    jbyteArray bytes = (*env)->NewByteArray(env, size);
    if (bytes) (*env)->SetByteArrayRegion(env, bytes, 0, size, (const jbyte *)events);
    return bytes;
}

JNIEXPORT jbyteArray JNICALL NIVA(push)(JNIEnv *env, jclass cls, jlong session, jshortArray pcm) {
    const jsize n = (*env)->GetArrayLength(env, pcm);
    if (n < 1 || n > 1600) return NULL;
    jshort samples[1600];
    float audio[1600];
    (*env)->GetShortArrayRegion(env, pcm, 0, n, samples);
    if ((*env)->ExceptionCheck(env)) return NULL;
    for (int i = 0; i < n; i++) audio[i] = samples[i] / 32768.0f;
    return copy_events(env, tinyasr_session_push(SESSION(session), audio, n));
}

JNIEXPORT jbyteArray JNICALL NIVA(flush)(JNIEnv *env, jclass cls, jlong session) {
    return copy_events(env, tinyasr_session_finish(SESSION(session)));
}

JNIEXPORT void JNICALL NIVA(close)(JNIEnv *env, jclass cls, jlong session) {
    tinyasr_session_free(SESSION(session));
}
