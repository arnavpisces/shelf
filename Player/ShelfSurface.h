#import <AppKit/AppKit.h>

NS_ASSUME_NONNULL_BEGIN
@interface ShelfSurface : NSOpenGLView
@property(nonatomic, copy, nullable) void (^event)(NSString *, id);
- (instancetype)initWithFrame:(NSRect)frame;
- (BOOL)start;
- (void)send:(NSArray<NSString *> *)args;
- (void)stop;
@end
NS_ASSUME_NONNULL_END
