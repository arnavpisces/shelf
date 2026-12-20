package main

/*
#include <jni.h>
#include <stdlib.h>
static inline const char* chars(JNIEnv* env, jstring s) {
    return (*env)->GetStringUTFChars(env, s, NULL);
}
static inline void releaseChars(JNIEnv* env, jstring s, const char* str) {
    (*env)->ReleaseStringUTFChars(env, s, str);
}
static inline jstring result(JNIEnv* env, char* message) {
    jstring out = (*env)->NewStringUTF(env, message);
    free(message);
    return out;
}
*/
import "C"

import (
	"context"
	"fmt"
	"os"
	"path/filepath"
	"runtime/debug"
	"strings"
	"sync"
)

// Serialise disk ownership even when Back is followed by an immediate retry.
// JNI only copies parameters and status. Network and disk work stay off the UI thread.
var tv struct {
	sync.Mutex
	disk       sync.Mutex
	cancel     context.CancelFunc
	status     string
	transfer   string
	generation int64
}

func stringArg(env *C.JNIEnv, value C.jstring) string {
	p := C.chars(env, value)
	defer C.releaseChars(env, value, p)
	return C.GoString(p)
}

//export Java_io_shelf_tv_Peer_begin
func Java_io_shelf_tv_Peer_begin(env *C.JNIEnv, _ C.jobject, cache, hash C.jstring, index, fixture C.jint) C.jlong {
	dir := filepath.Join(stringArg(env, cache), "shelf-stream")
	s := source{InfoHash: stringArg(env, hash)}
	if i := int(index); i >= 0 {
		s.FileIdx = &i
	}
	tv.Lock()
	defer tv.Unlock()
	if tv.cancel != nil {
		tv.cancel()
	}
	tv.generation++
	id := tv.generation
	ctx, cancel := context.WithCancel(context.Background())
	tv.cancel = cancel
	tv.status = ""
	tv.transfer = ""
	report := func(format string, args ...any) {
		tv.Lock()
		defer tv.Unlock()
		if id != tv.generation || ctx.Err() != nil {
			return
		}
		// The ready address must survive polling, but transfer data is live.
		if strings.HasPrefix(format, "stats ") {
			tv.transfer = fmt.Sprintf(format, args...)
		}
		if strings.HasPrefix(tv.status, "ready ") || strings.HasPrefix(tv.status, "error ") {
			return
		}
		tv.status = fmt.Sprintf(format, args...)
	}
	go func() {
		tv.disk.Lock()
		defer tv.disk.Unlock()
		if ctx.Err() != nil {
			return
		}
		debug.SetMemoryLimit(48 << 20)
		os.RemoveAll(dir)
		if os.MkdirAll(dir, 0700) != nil {
			report("error Cannot open playback cache.")
			return
		}
		defer os.RemoveAll(dir)
		if err := stream(ctx, s, dir, nil, 160<<20, int(fixture), report); err != nil {
			report("error %s", err)
		}
	}()
	return C.jlong(id)
}

//export Java_io_shelf_tv_Peer_poll
func Java_io_shelf_tv_Peer_poll(env *C.JNIEnv, _ C.jobject, id C.jlong) C.jstring {
	tv.Lock()
	defer tv.Unlock()
	status := tv.status
	if int64(id) != tv.generation {
		status = "error Session ended."
	}
	return C.result(env, C.CString(status))
}

//export Java_io_shelf_tv_Peer_transfer
func Java_io_shelf_tv_Peer_transfer(env *C.JNIEnv, _ C.jobject, id C.jlong) C.jstring {
	tv.Lock()
	defer tv.Unlock()
	if int64(id) != tv.generation || tv.cancel == nil {
		return C.result(env, C.CString(""))
	}
	return C.result(env, C.CString(tv.transfer))
}

//export Java_io_shelf_tv_Peer_end
func Java_io_shelf_tv_Peer_end(env *C.JNIEnv, _ C.jobject, id C.jlong) {
	tv.Lock()
	defer tv.Unlock()
	if int64(id) == tv.generation && tv.cancel != nil {
		tv.cancel()
		tv.cancel = nil
		tv.status = ""
	}
}
