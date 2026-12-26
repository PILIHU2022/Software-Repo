//go:build android || jni

package main

// JNI entry points for the Android GoCore object:
//
//	com.pengstem.baidunetgo.goapi.GoCore.nativeStart(String): String
//	com.pengstem.baidunetgo.goapi.GoCore.nativeStop()
//
// They are the same start/stop pair BngStart/BngStop expose to Flutter, so
// both frontends keep one libbngcore.so and one core lifecycle. The Android
// build gets these symbols by default (GOOS=android); a desktop test build can
// opt in with `-tags jni` and the JDK include paths in CGO_CFLAGS.
//
// These functions have to live in a file with //export, whose preamble may
// only contain declarations: the JNIEnv calls are C helpers with internal
// linkage, so each generated C file gets its own copy.

/*
#include <jni.h>
#include <stdlib.h>
#include <string.h>

static char *bngJStringToC(JNIEnv *env, jstring s) {
	if (s == NULL) {
		return NULL;
	}
	const char *utf = (*env)->GetStringUTFChars(env, s, NULL);
	if (utf == NULL) {
		return NULL;
	}
	char *out = (char *)malloc(strlen(utf) + 1);
	if (out != NULL) {
		strcpy(out, utf);
	}
	(*env)->ReleaseStringUTFChars(env, s, utf);
	return out;
}

static jstring bngNewStringUTF(JNIEnv *env, const char *s) {
	if (s == NULL) {
		return NULL;
	}
	return (*env)->NewStringUTF(env, s);
}
*/
import "C"

import "unsafe"

// Java_com_pengstem_baidunetgo_goapi_GoCore_nativeStart backs
// GoCore.nativeStart(config): it starts the core from the same JSON config and
// returns the same JSON as BngStart.
//
//export Java_com_pengstem_baidunetgo_goapi_GoCore_nativeStart
func Java_com_pengstem_baidunetgo_goapi_GoCore_nativeStart(env *C.JNIEnv, thiz C.jobject, config C.jstring) C.jstring {
	cs := C.bngJStringToC(env, config)
	if cs == nil {
		return newJString(env, `{"error":"配置不能为空"}`)
	}
	defer C.free(unsafe.Pointer(cs))
	return newJString(env, resultJSONString(startFromJSON(C.GoString(cs), true)))
}

// Java_com_pengstem_baidunetgo_goapi_GoCore_nativeStop backs
// GoCore.nativeStop(): the same stop BngStop performs.
//
//export Java_com_pengstem_baidunetgo_goapi_GoCore_nativeStop
func Java_com_pengstem_baidunetgo_goapi_GoCore_nativeStop(env *C.JNIEnv, thiz C.jobject) {
	stopCore()
}

// newJString copies s into a Java string. s is UTF-8; the C string returned
// by NewStringUTF is freed by the caller, never by the JVM.
func newJString(env *C.JNIEnv, s string) C.jstring {
	cs := C.CString(s)
	defer C.free(unsafe.Pointer(cs))
	return C.bngNewStringUTF(env, cs)
}
