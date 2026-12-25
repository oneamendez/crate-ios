// SPDX-License-Identifier: MPL-2.0
#import <Metal/Metal.h>

NS_ASSUME_NONNULL_BEGIN
/// A lease on one IOSurface. Keep it through completion of the last Metal read.
@interface CrateSurface : NSObject
@property(nonatomic, readonly) id<MTLTexture> texture;
/// With an ANGLE Metal event, encode a wait before the first GPU read.
/// The ordinary EGL fence remains available for CPU consumers.
@property(nonatomic, readonly, nullable) id<MTLSharedEvent> readyEvent;
@property(nonatomic, readonly) uint64_t readyValue;
/// Call once, off the GL and main threads, before sampling the texture.
- (BOOL)waitForProducer;
@end

/// Called exclusively on crate's GPU thread with the primary GLES context current.
@interface SharedScanout : NSObject
@property(nonatomic, readonly, nullable) NSString *failure;
@property(nonatomic, readonly) NSString *backend;
- (nullable CrateSurface *)captureX:(uint32_t)x y:(uint32_t)y width:(uint32_t)w height:(uint32_t)h
    NS_SWIFT_NAME(capture(x:y:width:height:));
- (void)close;
@end
NS_ASSUME_NONNULL_END
