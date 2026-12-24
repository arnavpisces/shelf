#import "ShelfSurface.h"
#import <OpenGL/gl3.h>
#import <AVFoundation/AVFoundation.h>
#include "../Tools/shelf-frame.h"
#include <dlfcn.h>
#include <mpv/client.h>
#include <mpv/render_gl.h>

// libmpv owns the event's storage only until the next mpv_wait_event.
static id convert(const mpv_node *node) {
    if (!node) return NSNull.null;
    switch (node->format) {
        case MPV_FORMAT_STRING: return @(node->u.string) ?: @"";
        case MPV_FORMAT_INT64: return @(node->u.int64);
        case MPV_FORMAT_DOUBLE: return @(node->u.double_);
        case MPV_FORMAT_FLAG: return @(node->u.flag != 0);
        case MPV_FORMAT_NODE_ARRAY: {
            NSMutableArray *array = [NSMutableArray array];
            mpv_node_list *list = node->u.list;
            for (int i = 0; i < list->num; ++i) [array addObject:convert(&list->values[i])];
            return array;
        }
        case MPV_FORMAT_NODE_MAP: {
            NSMutableDictionary *dict = [NSMutableDictionary dictionary];
            mpv_node_list *list = node->u.list;
            for (int i = 0; i < list->num; ++i) dict[@(list->keys[i])] = convert(&list->values[i]);
            return dict;
        }
        default: return NSNull.null;
    }
}

// The libmpv reply owns the RGBA pixels. Reduce them before returning the event.
static NSImage *preview(const mpv_node *result) {
    if (!result || result->format != MPV_FORMAT_NODE_MAP) return nil;
    mpv_node_list *map = result->u.list;
    int64_t w=0, h=0, stride=0;
    mpv_byte_array *pixels = NULL;
    for (int i=0; i<map->num; i++) {
        const char *key = map->keys[i];
        mpv_node v = map->values[i];
        if (!strcmp(key,"data") && v.format == MPV_FORMAT_BYTE_ARRAY) pixels = v.u.ba;
        if (v.format != MPV_FORMAT_INT64) continue;
        if (!strcmp(key,"w")) w=v.u.int64;
        if (!strcmp(key,"h")) h=v.u.int64;
        if (!strcmp(key,"stride")) stride=v.u.int64;
    }
    if (!pixels || w<1 || h<1 || w>16384 || h>16384 || stride<w*4 || pixels->size/h<stride) return nil;
    CGColorSpaceRef rgb = CGColorSpaceCreateDeviceRGB();
    CGDataProviderRef data = CGDataProviderCreateWithData(NULL,pixels->data,pixels->size,NULL);
    CGImageRef full = CGImageCreate(w,h,8,32,stride,rgb,(CGBitmapInfo)kCGImageAlphaNoneSkipLast,data,NULL,true,kCGRenderingIntentDefault);
    CGFloat scale = MIN(1.,640./MAX(w,h));
    size_t width = MAX(1,round(w*scale)), height = MAX(1,round(h*scale));
    CGContextRef ctx = CGBitmapContextCreate(NULL,width,height,8,0,rgb,(CGBitmapInfo)kCGImageAlphaNoneSkipLast);
    NSImage *image = nil;
    if (ctx && full) {
        CGContextDrawImage(ctx,CGRectMake(0,0,width,height),full);
        CGImageRef reduced = CGBitmapContextCreateImage(ctx);
        if (reduced) image = [[NSImage alloc] initWithCGImage:reduced size:NSZeroSize];
        CGImageRelease(reduced);
    }
    CGContextRelease(ctx);
    CGImageRelease(full);
    CGDataProviderRelease(data);
    CGColorSpaceRelease(rgb);
    return image;
}

// Keep the legacy renderer for software decoding and mpv colour transforms.
// Its full-size drawable is allocated only if we actually need it.
@interface ShelfGLView : NSOpenGLView
@property(nonatomic, copy) void (^drawFrame)(void);
@end
@implementation ShelfGLView
- (void)drawRect:(NSRect)dirty { if (self.drawFrame) self.drawFrame(); }
@end

@implementation ShelfSurface {
    ShelfGLView *_gl;
    AVSampleBufferDisplayLayer *_video;
    CALayer *_captions;
    int64_t _revision;
    BOOL _direct;
#ifdef SHELF_TEST
    CVPixelBufferRef _original;
#endif
    BOOL _scheduled;
    BOOL _pendingFirst;
    CGSize _lastSize;
    mpv_handle *_client;
    mpv_render_context *_renderer;
    NSString *_directory;
    BOOL _shown;
}

- (instancetype)initWithFrame:(NSRect)frame {
    NSOpenGLPixelFormatAttribute attrs[] = { NSOpenGLPFAOpenGLProfile, NSOpenGLProfileVersion3_2Core,
        NSOpenGLPFAAccelerated, NSOpenGLPFADoubleBuffer, NSOpenGLPFAColorSize, 24, 0 };
    NSOpenGLPixelFormat *format = [[NSOpenGLPixelFormat alloc] initWithAttributes:attrs];
    if ((self = [super initWithFrame:frame])) {
        _gl = [[ShelfGLView alloc] initWithFrame:self.bounds pixelFormat:format];
        _gl.wantsBestResolutionOpenGLSurface = YES;
        _gl.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
        __weak ShelfSurface *weakSelf = self;
        _gl.drawFrame = ^{ [weakSelf render]; };
        self.wantsLayer = YES;
        self.layer.backgroundColor = NSColor.blackColor.CGColor;
        self.layer.masksToBounds = YES;
        // A replacement stock libmpv has no frame callback and uses GL.
        _direct = dlsym(RTLD_DEFAULT,"mpv_shelf_direct_v1") != NULL;
#ifdef SHELF_TEST
        if (getenv("IDLE_GL")) _direct = NO;
#endif
        if (!_direct) [self useGL];
    }
    return self;
}

- (BOOL)isFlipped { return YES; }

- (void)useGL {
    _direct = NO;
    [_video.sampleBufferRenderer flush];
    [_video removeFromSuperlayer];
    [_captions removeFromSuperlayer];
    _video = nil;
    _captions = nil;
    _gl.frame = self.bounds;
    [self addSubview:_gl];
    _gl.needsDisplay = YES;
}

// libmpv already paced the frame. Retain the original YUV image through a
// sample buffer so macOS can present it without a window-sized RGB copy.
static bool display(void *owner, void *pixel, int x, int y, int w, int h) {
    ShelfSurface *view = (__bridge ShelfSurface *)owner;
    CVPixelBufferRef image = pixel;
    OSType format = CVPixelBufferGetPixelFormatType(image);
    if (!CVPixelBufferGetIOSurface(image) ||
        (format != kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange &&
         format != kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange)) return false;
    if (!view->_video) {
        view->_video = [AVSampleBufferDisplayLayer layer];
        view->_video.videoGravity = AVLayerVideoGravityResize;
        view->_captions = [CALayer layer];
        [view.layer addSublayer:view->_video];
        [view.layer addSublayer:view->_captions];
        view->_revision = -1;
    }
    AVSampleBufferVideoRenderer *renderer = view->_video.sampleBufferRenderer;
    if (renderer.status == AVQueuedSampleBufferRenderingStatusFailed) return false;
    if (renderer.requiresFlushToResumeDecoding) [renderer flush];
    CGFloat scale = view.window.backingScaleFactor;
    view->_video.frame = CGRectMake(x/scale,y/scale,w/scale,h/scale);
    CMVideoFormatDescriptionRef description = NULL;
    CMSampleBufferRef sample = NULL;
    CMSampleTimingInfo timing = {kCMTimeInvalid, kCMTimeZero, kCMTimeInvalid};
    if (CMVideoFormatDescriptionCreateForImageBuffer(NULL,image,&description)) return false;
    OSStatus result = CMSampleBufferCreateReadyWithImageBuffer(NULL,image,description,&timing,&sample);
    CFRelease(description);
    if (result) return false;
    CFArrayRef attachments = CMSampleBufferGetSampleAttachmentsArray(sample,true);
    CFDictionarySetValue((CFMutableDictionaryRef)CFArrayGetValueAtIndex(attachments,0),
                         kCMSampleAttachmentKey_DisplayImmediately,kCFBooleanTrue);
#ifdef SHELF_TEST
    if (getenv("IDLE_VERIFY")) {
        CVPixelBufferRelease(view->_original);
        view->_original = CVPixelBufferRetain(image);
    }
#endif
    [renderer enqueueSampleBuffer:sample];
    CFRelease(sample);
    return true;
}

static bool beginOverlay(void *owner, int64_t revision) {
    ShelfSurface *view = (__bridge ShelfSurface *)owner;
    if (view->_revision == revision) return false;
    view->_revision = revision;
    view->_captions.frame = view.bounds;
    view->_captions.sublayers = nil;
    return true;
}

// Copy only changed libass/bitmap rectangles. Source rows can be part of
// a larger atlas and must not be retained across calls to libmpv.
static void bitmap(void *owner, const void *bgra, int stride, int w, int h,
                   int left, int top, int dw, int dh) {
    ShelfSurface *view = (__bridge ShelfSurface *)owner;
    if (!bgra || w<=0 || h<=0 || w>16384 || h>16384 || stride<4*w || dw<=0 || dh<=0) return;
    CGColorSpaceRef color = CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx = CGBitmapContextCreate(NULL,w,h,8,w*4,color,
        (CGBitmapInfo)kCGImageAlphaPremultipliedFirst | kCGBitmapByteOrder32Little);
    CGColorSpaceRelease(color);
    if (!ctx) return;
    uint8_t *dest = CGBitmapContextGetData(ctx);
    for (int i=0; i<h; ++i)
        memcpy(dest+(size_t)i*w*4,(const uint8_t *)bgra+(size_t)i*stride,w*4);
    CGImageRef img = CGBitmapContextCreateImage(ctx);
    CGContextRelease(ctx);
    if (!img) return;
    CGFloat scale = view.window.backingScaleFactor;
    CALayer *part = [CALayer layer];
    part.frame = CGRectMake(left/scale,top/scale,dw/scale,dh/scale);
    part.contents = (__bridge id)img;
    CGImageRelease(img);
    [view->_captions addSublayer:part];
}

- (void)schedule {
    if (!_renderer || !self.window || _scheduled) return;
    if (!_direct) { _gl.needsDisplay = YES; return; }
    _scheduled = YES;
    dispatch_async(dispatch_get_main_queue(), ^{
        self->_scheduled = NO;
        if (self->_direct && self.window) [self render];
    });
}

- (void)viewDidMoveToWindow { [super viewDidMoveToWindow]; [self schedule]; }
- (void)viewDidChangeBackingProperties { [super viewDidChangeBackingProperties]; [self schedule]; }
- (void)layout { [super layout]; [self schedule]; }

static void *resolve(void *ctx, const char *name) { return dlsym(RTLD_DEFAULT, name); }

// Never enter mpv or AppKit from a decoder callback. Shutdown detaches both
// callbacks before releasing the client. Queued blocks see a cleared handle.
static void awake(void *ptr) {
    ShelfSurface *view = (__bridge ShelfSurface *)ptr;
    dispatch_async(dispatch_get_main_queue(), ^{ [view drainEvents]; });
}
static void update(void *ptr) {
    ShelfSurface *view = (__bridge ShelfSurface *)ptr;
    dispatch_async(dispatch_get_main_queue(), ^{
        [view schedule];
    });
}

- (BOOL)start {
    _client = mpv_create();
    if (!_client) return NO;
    char pattern[] = "/tmp/shelf-XXXXXXXX";
    if (!mkdtemp(pattern)) return NO;
    _directory = [NSString stringWithUTF8String:pattern];
    NSString *script = [NSBundle.mainBundle pathForResource:@"sync" ofType:@"lua"];
    if (!script) return NO;
    NSDictionary *options = @{
        @"config":@"no", @"terminal":@"no", @"osc":@"no", @"ytdl":@"no",
        @"load-scripts":@"no", @"autoload-files":@"no", @"access-references":@"no",
        @"input-default-bindings":@"no", @"osd-level":@"0", @"idle":@"yes",
        @"volume-max":@"150", @"volume":@"100",
        @"vo":@"libmpv", @"hwdec":@"videotoolbox,videotoolbox-copy",
        @"cache":@"yes", @"cache-pause-wait":@"0.6", @"stream-buffer-size":@"64KiB",
        @"demuxer-seekable-cache":@"yes", @"demuxer-max-bytes":@"32MiB",
        @"demuxer-max-back-bytes":@"16MiB", @"network-timeout":@"75",
        @"script-opts":[NSString stringWithFormat:@"shelf-levels=%@/levels",_directory],
        @"scripts":script
    };
    for (NSString *key in options) {
        if (mpv_set_option_string(_client, key.UTF8String, [options[key] UTF8String]) < 0) {
            NSLog(@"Unsupported player option %@",key);
            return NO;
        }
    }
    if (mpv_initialize(_client) < 0) return NO;
#ifdef SHELF_TEST
    mpv_request_log_messages(_client, "warn");
    mpv_observe_property(_client, 0, "sub-text", MPV_FORMAT_NODE);
#endif
    [_gl.openGLContext makeCurrentContext];
    mpv_opengl_init_params init = { .get_proc_address = resolve };
    mpv_render_param params[] = {
        {MPV_RENDER_PARAM_API_TYPE, MPV_RENDER_API_TYPE_OPENGL},
        {MPV_RENDER_PARAM_OPENGL_INIT_PARAMS, &init}, {0}
    };
    int result = mpv_render_context_create(&_renderer, _client, params);
    [NSOpenGLContext clearCurrentContext];
    if (result < 0) return NO;
    mpv_render_context_set_update_callback(_renderer, update, (__bridge void *)self);
    for (NSString *name in @[@"time-pos", @"duration", @"seekable", @"pause", @"paused-for-cache",
            @"track-list", @"sid", @"aid", @"chapter-list", @"demuxer-cache-state", @"sub-delay",
            @"sub-scale", @"sub-color", @"speed", @"volume", @"mute", @"hwdec-current", @"container-fps",
            @"user-data/shelf/sync-status", @"user-data/shelf/auto"]) {
        mpv_observe_property(_client, 0, name.UTF8String, MPV_FORMAT_NODE);
    }
    mpv_set_wakeup_callback(_client, awake, (__bridge void *)self);
    return YES;
}

- (void)send:(NSArray<NSString *> *)args {
    if (!_client || !args.count || args.count > 12) return;
    const char *argv[13] = {0};
    for (NSUInteger i=0; i<args.count; ++i) argv[i] = args[i].UTF8String;
    uint64_t tag = [args.firstObject isEqual:@"loadfile"] ? 1 : ([args.firstObject isEqual:@"sub-add"] ? 2 : 0);
    if ([args.firstObject isEqual:@"screenshot-raw"]) tag = 3;
    if (mpv_command_async(_client, tag, argv) < 0 && self.event) {
        if (tag == 2) self.event(@"caption-failed", @YES);
        if (tag == 3) self.event(@"preview", NSNull.null);
    }
}

- (BOOL)attachSubtitle:(NSData *)data language:(NSString *)language title:(NSString *)title {
    if (!_client || !_directory || data.length > 2*1024*1024) return NO;
    NSString *file = [NSUUID.UUID.UUIDString stringByAppendingPathExtension:@"srt"];
    NSString *path = [_directory stringByAppendingPathComponent:file];
    if (![data writeToFile:path options:NSDataWritingAtomic error:nil]) return NO;
    _lastSubtitlePath = path;
    [self send:@[@"sub-add",path,@"select",title,language]];
    return YES;
}

- (void)drainEvents {
    while (_client && self.event) {
        mpv_event *e = mpv_wait_event(_client, 0);
        switch (e->event_id) {
            case MPV_EVENT_NONE: return;
            case MPV_EVENT_PROPERTY_CHANGE: {
                mpv_event_property *p = e->data;
                self.event(@(p->name), convert(p->data));
                break;
            }
            case MPV_EVENT_END_FILE: {
                mpv_event_end_file *end = e->data;
                if (end->reason == MPV_END_FILE_REASON_EOF) self.event(@"finished", @YES);
                if (end->reason == MPV_END_FILE_REASON_ERROR) self.event(@"failed", @(end->error));
                break;
            }
            case MPV_EVENT_COMMAND_REPLY:
                if (e->reply_userdata == 3) {
                    mpv_event_command *reply = e->data;
                    NSImage *image = e->error >= 0 && reply ? preview(&reply->result) : nil;
                    self.event(@"preview", image ?: NSNull.null);
                }
                if (e->error < 0 && e->reply_userdata == 1) self.event(@"failed", @(e->error));
                if (e->error < 0 && e->reply_userdata == 2) self.event(@"caption-failed", @(e->error));
                break;
            case MPV_EVENT_PLAYBACK_RESTART: self.event(@"playing", @YES); break;
#ifdef SHELF_TEST
            case MPV_EVENT_LOG_MESSAGE: fprintf(stderr,"%s", ((mpv_event_log_message *)e->data)->text); break;
#endif
            default: break;
        }
    }
}

- (void)render {
    if (!_renderer || !self.window) return;
    [_gl.openGLContext makeCurrentContext];
    NSSize size = [self convertRectToBacking:self.bounds].size;
    if (size.width < 1 || size.height < 1) return;
    if (!CGSizeEqualToSize(_lastSize,size)) { _lastSize = size; _revision = -1; }
    struct shelf_frame direct = {
        .owner=(__bridge void *)self, .width=size.width, .height=size.height,
        .display=display, .begin_overlay=beginOverlay, .bitmap=bitmap
    };
    int flip = 1, block = 0;
    mpv_opengl_fbo fbo = {.w=(int)size.width, .h=(int)size.height};
    if (!_direct) glGetIntegerv(GL_DRAW_FRAMEBUFFER_BINDING, &fbo.fbo);
    mpv_render_param params[] = {
        {MPV_RENDER_PARAM_OPENGL_FBO, &fbo}, {MPV_RENDER_PARAM_FLIP_Y, &flip},
        {MPV_RENDER_PARAM_BLOCK_FOR_TARGET_TIME, &block},
        {_direct ? SHELF_FRAME_V1 : 0, &direct}, {0}
    };
    mpv_render_context_update(_renderer);
    mpv_render_frame_info info = {0};
#ifndef SHELF_TEST
    if (!_shown)
#endif
    {
        mpv_render_param query = {MPV_RENDER_PARAM_NEXT_FRAME_INFO, &info};
        mpv_render_context_get_info(_renderer, query);
    }
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    int result = mpv_render_context_render(_renderer, params);
    BOOL frame = (info.flags & MPV_RENDER_FRAME_INFO_PRESENT) && !(info.flags & MPV_RENDER_FRAME_INFO_REDRAW);
    if (_direct && !direct.presented && (frame || _shown)) {
        _pendingFirst = !_shown && frame;
        [self useGL];
        [CATransaction commit];
        return;
    }
    if (!_direct) [_gl.openGLContext flushBuffer];
    [CATransaction commit];
    frame = frame || _pendingFirst;
    _pendingFirst = NO;
#ifdef SHELF_TEST
    if (result >= 0 && frame)
    {
        _frameTime = NSProcessInfo.processInfo.systemUptime;
        _frames++;
        _presentation = _direct ? @"Direct" : @"GL";
    }
#endif
    if (!_shown && result >= 0 && frame && fbo.w && fbo.h) {
        _shown = YES;
        if (self.event) self.event(@"frame", @YES);
    }
}

#ifdef SHELF_TEST
- (int64_t)droppedFrames {
    int64_t count = -1;
    mpv_get_property(_client,"frame-drop-count",MPV_FORMAT_INT64,&count);
    return count;
}

// Compare a settled, paused frame to what the display renderer retained.
// Exclude row padding and test both luma and interleaved chroma.
- (BOOL)verifyFrame {
    CVPixelBufferRef a = _original, b = [_video.sampleBufferRenderer copyDisplayedPixelBuffer];
    if (!a || !b) { CVPixelBufferRelease(b); return NO; }
    BOOL equal = CVPixelBufferGetPixelFormatType(a) == CVPixelBufferGetPixelFormatType(b)
        && CVPixelBufferGetPlaneCount(a) == 2 && CVPixelBufferGetPlaneCount(b) == 2;
    size_t bytes = CVPixelBufferGetPixelFormatType(a) == kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange ? 2 : 1;
    BOOL lockA = !CVPixelBufferLockBaseAddress(a,kCVPixelBufferLock_ReadOnly);
    BOOL lockB = !CVPixelBufferLockBaseAddress(b,kCVPixelBufferLock_ReadOnly);
    equal = equal && lockA && lockB;
    for (int plane=0; plane<2 && equal; ++plane) {
        size_t width = CVPixelBufferGetWidthOfPlane(a,plane);
        size_t height = CVPixelBufferGetHeightOfPlane(a,plane);
        equal = width == CVPixelBufferGetWidthOfPlane(b,plane) && height == CVPixelBufferGetHeightOfPlane(b,plane);
        const uint8_t *src = CVPixelBufferGetBaseAddressOfPlane(a,plane);
        const uint8_t *dst = CVPixelBufferGetBaseAddressOfPlane(b,plane);
        for (size_t y=0; y<height && equal; ++y) {
            equal = !memcmp(src,dst,width*bytes*(plane+1));
            src += CVPixelBufferGetBytesPerRowOfPlane(a,plane);
            dst += CVPixelBufferGetBytesPerRowOfPlane(b,plane);
        }
    }
    if (lockA) CVPixelBufferUnlockBaseAddress(a,kCVPixelBufferLock_ReadOnly);
    if (lockB) CVPixelBufferUnlockBaseAddress(b,kCVPixelBufferLock_ReadOnly);
    CVPixelBufferRelease(b);
    return equal;
}
#endif

- (void)stop {
#ifdef SHELF_TEST
    CVPixelBufferRelease(_original);
    _original = NULL;
#endif
    self.event = nil;
    if (!_client) return;
    mpv_set_wakeup_callback(_client, NULL, NULL);
    if (_renderer) {
        [_gl.openGLContext makeCurrentContext];
        mpv_render_context_set_update_callback(_renderer, NULL, NULL);
        mpv_render_context_free(_renderer);
        _renderer = NULL;
        self.hidden = YES;
        [_video.sampleBufferRenderer flush];
        [_video removeFromSuperlayer];
        [_captions removeFromSuperlayer];
        _gl.drawFrame = nil;
        _gl.layer.contents = nil;
        [_gl.openGLContext clearDrawable];
        [_gl clearGLContext];
        [NSOpenGLContext clearCurrentContext];
    }
    mpv_handle *client = _client;
    _client = NULL;
    NSString *path = _directory;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        mpv_terminate_destroy(client);
        if (path) [NSFileManager.defaultManager removeItemAtPath:path error:nil];
    });
}
@end
