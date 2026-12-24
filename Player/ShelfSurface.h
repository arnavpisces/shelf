#import <AppKit/AppKit.h>

NS_ASSUME_NONNULL_BEGIN
@interface ShelfSurface : NSOpenGLView
#ifdef SHELF_TEST
@property(nonatomic, readonly) double frameTime;
#endif
@property(nonatomic, copy, nullable) void (^event)(NSString *, id);
- (instancetype)initWithFrame:(NSRect)frame;
- (BOOL)start;
- (void)send:(NSArray<NSString *> *)args;
@property(nonatomic, readonly, nullable) NSString *lastSubtitlePath;
- (BOOL)attachSubtitle:(NSData *)data language:(NSString *)language title:(NSString *)title;
- (void)stop;
@end
NS_ASSUME_NONNULL_END
