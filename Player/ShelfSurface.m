#import "ShelfSurface.h"
#import <OpenGL/gl3.h>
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

@implementation ShelfSurface {
    mpv_handle *_client;
    mpv_render_context *_renderer;
    NSString *_directory;
    BOOL _shown;
}

- (instancetype)initWithFrame:(NSRect)frame {
    NSOpenGLPixelFormatAttribute attrs[] = { NSOpenGLPFAOpenGLProfile, NSOpenGLProfileVersion3_2Core,
        NSOpenGLPFAAccelerated, NSOpenGLPFADoubleBuffer, NSOpenGLPFAColorSize, 24, 0 };
    NSOpenGLPixelFormat *format = [[NSOpenGLPixelFormat alloc] initWithAttributes:attrs];
    if ((self = [super initWithFrame:frame pixelFormat:format])) {
        self.wantsBestResolutionOpenGLSurface = YES;
    }
    return self;
}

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
        if (view->_renderer) view.needsDisplay = YES;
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
    [self.openGLContext makeCurrentContext];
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

- (void)drawRect:(NSRect)dirty {
    if (!_renderer) return;
    [self.openGLContext makeCurrentContext];
    NSSize size = [self convertRectToBacking:self.bounds].size;
    int flip = 1, block = 0;
    mpv_opengl_fbo fbo = {.w=(int)size.width, .h=(int)size.height};
    glGetIntegerv(GL_DRAW_FRAMEBUFFER_BINDING, &fbo.fbo);
    mpv_render_param params[] = {
        {MPV_RENDER_PARAM_OPENGL_FBO, &fbo}, {MPV_RENDER_PARAM_FLIP_Y, &flip},
        {MPV_RENDER_PARAM_BLOCK_FOR_TARGET_TIME, &block}, {0}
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
    int result = mpv_render_context_render(_renderer, params);
    [self.openGLContext flushBuffer];
#ifdef SHELF_TEST
    if (result >= 0 && (info.flags & MPV_RENDER_FRAME_INFO_PRESENT) && !(info.flags & MPV_RENDER_FRAME_INFO_REDRAW))
        _frameTime = NSProcessInfo.processInfo.systemUptime;
#endif
    if (!_shown && result >= 0 && (info.flags & MPV_RENDER_FRAME_INFO_PRESENT) && !(info.flags & MPV_RENDER_FRAME_INFO_REDRAW) && fbo.w && fbo.h) {
        _shown = YES;
        if (self.event) self.event(@"frame", @YES);
    }
}

- (void)stop {
    self.event = nil;
    if (!_client) return;
    mpv_set_wakeup_callback(_client, NULL, NULL);
    if (_renderer) {
        [self.openGLContext makeCurrentContext];
        mpv_render_context_set_update_callback(_renderer, NULL, NULL);
        mpv_render_context_free(_renderer);
        _renderer = NULL;
        self.hidden = YES;
        self.layer.contents = nil;
        [self.openGLContext clearDrawable];
        [self clearGLContext];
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
