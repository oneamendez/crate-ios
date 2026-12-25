// SPDX-License-Identifier: MPL-2.0
#import "SharedScanout.h"
#import <IOSurface/IOSurfaceRef.h>
#import <dlfcn.h>
#import <stdatomic.h>

// Only the LP64 Vulkan ABI used for VK_EXT_metal_objects. Resolve through
// ANGLE's own VkDevice. Venus can use a different driver in this process.
typedef struct {
    uint32_t type;
    const void *next;
    uint32_t flags, imageType, format, width, height, depth, levels, layers;
    uint32_t samples, tiling, usage, sharing, count;
    const uint32_t *families;
    uint32_t layout;
} ImageInfo;
typedef struct { uint32_t type; const void *next; uint32_t plane; void *texture; } ImportInfo;
typedef struct { uint32_t type; const void *next; IOSurfaceRef surface; } SurfaceInfo;
typedef struct { uint32_t type; const void *next; uint64_t size; uint32_t index; } AllocInfo;
typedef struct { uint64_t size, alignment; uint32_t types; } Requirements;
_Static_assert(sizeof(ImageInfo) == 88 && sizeof(ImportInfo) == 32 && sizeof(AllocInfo) == 32, "Vulkan LP64");
typedef void *(*Lookup)(void *, const char *);
typedef struct {
    void *display, *device;
    void *(*eglCreateImageKHR)(void *, void *, unsigned, void *, const int *);
    unsigned (*eglDestroyImageKHR)(void *, void *);
    void *(*eglCreateSync)(void *, unsigned, const intptr_t *);
    void *(*eglCreateSyncKHR)(void *, unsigned, const int *);
    int (*eglClientWaitSyncKHR)(void *, void *, int, uint64_t);
    unsigned (*eglDestroySyncKHR)(void *, void *);
    void (*glGenTextures)(int, unsigned *);
    void (*glDeleteTextures)(int, const unsigned *);
    void (*glBindTexture)(unsigned, unsigned);
    void (*glEGLImageTargetTexture2DOES)(unsigned, void *);
    void (*glGenFramebuffers)(int, unsigned *);
    void (*glDeleteFramebuffers)(int, const unsigned *);
    void (*glBindFramebuffer)(unsigned, unsigned);
    void (*glFramebufferTexture2D)(unsigned, unsigned, unsigned, unsigned, int);
    unsigned (*glCheckFramebufferStatus)(unsigned);
    void (*glTexImage2D)(unsigned,int,int,int,int,int,unsigned,unsigned,const void *);
    void (*glBlitFramebuffer)(int,int,int,int,int,int,int,int,unsigned,unsigned);
    void (*glGetIntegerv)(unsigned, int *);
    unsigned (*glGetError)(void);
    void (*glFlush)(void);
    void (*glFinish)(void);
    void (*glAcquireTexturesANGLE)(int, const unsigned *, const unsigned *);
    void (*glReleaseTexturesANGLE)(int, const unsigned *, unsigned *);
    int (*vkCreateImage)(void *, const ImageInfo *, const void *, void **);
    void (*vkDestroyImage)(void *, void *, const void *);
    void (*vkGetImageMemoryRequirements)(void *, void *, Requirements *);
    int (*vkAllocateMemory)(void *, const AllocInfo *, const void *, void **);
    void (*vkFreeMemory)(void *, void *, const void *);
    int (*vkBindImageMemory)(void *, void *, void *, uint64_t);
} API;

static NSString *loadAPI(API *a) {
    const char *name = getenv("CRATE_EGL");
    void *lib = dlopen(name ?: "@rpath/EGL.framework/EGL", RTLD_LAZY | RTLD_NOLOAD);
    if (!lib) return @"EGL unavailable";
    void *(*proc)(const char *) = dlsym(lib,"eglGetProcAddress");
    void *(*current)(void) = dlsym(lib,"eglGetCurrentDisplay");
    const char *(*query)(void *, int) = dlsym(lib,"eglQueryString");
    dlclose(lib); // The host keeps its EGL handle for the lifetime of the process.
    if (!proc || !current || !query || !(a->display = current())) return @"No EGL display";
    const char *ext = query(a->display, 0x3055);
    if (!ext || !strstr(ext,"EGL_KHR_fence_sync")) return @"No EGL fence sync";
#define LOAD(f) if (!(a->f = proc(#f))) return @"Missing " @#f
    LOAD(eglCreateImageKHR); LOAD(eglDestroyImageKHR);
    LOAD(eglCreateSyncKHR); LOAD(eglClientWaitSyncKHR); LOAD(eglDestroySyncKHR);
    LOAD(glGenTextures); LOAD(glDeleteTextures); LOAD(glBindTexture);
    LOAD(glEGLImageTargetTexture2DOES); LOAD(glGenFramebuffers); LOAD(glDeleteFramebuffers);
    LOAD(glBindFramebuffer); LOAD(glFramebufferTexture2D); LOAD(glCheckFramebufferStatus); LOAD(glTexImage2D);
    LOAD(glBlitFramebuffer); LOAD(glGetIntegerv); LOAD(glGetError); LOAD(glFlush); LOAD(glFinish);
    if (strstr(ext,"EGL_ANGLE_metal_texture_client_buffer")) {
        const char *events = getenv("CRATE_METAL_EVENTS");
        if ((!events || strcmp(events, "0")) && strstr(ext, "EGL_ANGLE_metal_shared_event_sync"))
            a->eglCreateSync = proc("eglCreateSync"); // EGL 1.5 pointer-sized attributes
        return nil;
    }
    if (!strstr(ext,"EGL_ANGLE_vulkan_image")) return @"No ANGLE image interop";
    LOAD(glAcquireTexturesANGLE); LOAD(glReleaseTexturesANGLE);
#undef LOAD
    unsigned (*displayAttr)(void *, int, intptr_t *) = proc("eglQueryDisplayAttribEXT");
    unsigned (*deviceAttr)(void *, int, intptr_t *) = proc("eglQueryDeviceAttribEXT");
    intptr_t eglDevice, instance, device, lookup;
    if (!displayAttr || !deviceAttr || !displayAttr(a->display,0x322C,&eglDevice) ||
        !deviceAttr((void *)eglDevice,0x34A9,&instance) || !deviceAttr((void *)eglDevice,0x34AC,&device) ||
        !deviceAttr((void *)eglDevice,0x34D1,&lookup) || !lookup || !device) return @"No ANGLE Vulkan device";
    Lookup get = ((Lookup)lookup)((void *)instance,"vkGetDeviceProcAddr");
    if (!get) return @"No Vulkan device query";
    a->device = (void *)device;
#define VK(f) if (!(a->f = get(a->device,#f))) return @"Missing " @#f
    VK(vkCreateImage); VK(vkDestroyImage); VK(vkGetImageMemoryRequirements);
    VK(vkAllocateMemory); VK(vkFreeMemory); VK(vkBindImageMemory);
#undef VK
    return nil;
}

@interface ScanoutSlot : NSObject {
@public
    atomic_bool busy;
    unsigned fbo, name, layout;
    BOOL released;
    void *image, *memory, *egl;
    id<MTLTexture> texture;
    id<MTLSharedEvent> event;
    uint64_t value;
}
@end
@implementation ScanoutSlot
@end

@implementation CrateSurface {
    ScanoutSlot *_slot;
    API _api;
    void *_sync;
}
- (instancetype)initWithSlot:(ScanoutSlot *)slot api:(API)api sync:(void *)sync {
    if ((self = [super init])) { _slot = slot; _api = api; _sync = sync; }
    return self;
}
- (id<MTLTexture>)texture { return _slot->texture; }
- (id<MTLSharedEvent>)readyEvent { return _slot ? _slot->event : nil; }
- (uint64_t)readyValue { return _slot ? _slot->value : 0; }
- (BOOL)waitForProducer {
    if (!_sync) return NO;
    int result = _api.eglClientWaitSyncKHR(_api.display,_sync,0,1000000000ULL);
    _api.eglDestroySyncKHR(_api.display,_sync);
    _sync = NULL;
    return result == 0x30F6; // EGL_CONDITION_SATISFIED_KHR
}
- (void)dealloc {
    if (_sync) _api.eglDestroySyncKHR(_api.display,_sync);
    if (_slot) atomic_store(&_slot->busy, false);
}
@end

enum { Texture2D=0x0DE1, Draw=0x8CA9, End=0x3038, Complete=0x8CD5, ScanoutSlots=4 };

static void *gCheckedDisplay = NULL;
static BOOL gCheckedImportSurface = NO;

@implementation SharedScanout {
    API _a;
    ScanoutSlot *_slots[ScanoutSlots];
    id<MTLDevice> _device;
    BOOL _checked;
    BOOL _importSurface;
}
- (NSString *)backend { return _a.device ? (_importSurface ? @"Vulkan (surface)" : @"Vulkan") : @"Metal"; }
- (void)destroy:(ScanoutSlot *)s {
    if (!s) return;
    if (s->fbo) _a.glDeleteFramebuffers(1,&s->fbo);
    if (s->name) _a.glDeleteTextures(1,&s->name);
    if (s->egl) _a.eglDestroyImageKHR(_a.display,s->egl);
    if (s->image) _a.vkDestroyImage(_a.device,s->image,NULL);
    if (s->memory) _a.vkFreeMemory(_a.device,s->memory,NULL);
}
- (void)close {
    // Drain outstanding writes before teardown. Leases keep the underlying
    // IOSurface and Metal texture alive even after the GL imports are gone.
    BOOL anySlot = NO;
    for (int i=0; i<ScanoutSlots; ++i) { if (_slots[i]) anySlot = YES; }
    if (_a.glFinish && anySlot) _a.glFinish();
    for (int i=0; i<ScanoutSlots; ++i) { [self destroy:_slots[i]]; _slots[i] = nil; }
    _device = nil;
    _checked = NO;
    _importSurface = NO;
    _a = (API){0};
    _failure = nil;
}

- (BOOL)wrap:(ScanoutSlot *)s width:(unsigned)w height:(unsigned)h {
    void *tex = (__bridge void *)s->texture;
    if (!_a.device) {
        const int attrs[] = { End };
        s->egl = _a.eglCreateImageKHR(_a.display,NULL,0x34A7,tex,attrs);
        return s->egl != NULL;
    }
    // VK_EXT_metal_objects, plane 0. Match the actual BGRA8Unorm texture,
    // one mip level, no MSAA. COLOR_ATTACHMENT | SAMPLED | TRANSFER_SRC/DST.
    ImportInfo imp = {1000311007,NULL,0x10,tex};
    SurfaceInfo surface = {1000311009,NULL,s->texture.iosurface};
    ImageInfo info = {14,&imp,0,1,44,w,h,1,1,1,1,0,0x17,0,0,NULL,0};
    if (_importSurface) info.next = &surface;
    if (_a.vkCreateImage(_a.device,&info,NULL,&s->image)) return NO;
    Requirements req = {0};
    _a.vkGetImageMemoryRequirements(_a.device,s->image,&req);
    if (!req.types || !req.size) return NO;
    AllocInfo alloc = {5,NULL,req.size,(uint32_t)__builtin_ctz(req.types)};
    if (_a.vkAllocateMemory(_a.device,&alloc,NULL,&s->memory) ||
        _a.vkBindImageMemory(_a.device,s->image,s->memory,0)) return NO;
    info.next = NULL;
    uintptr_t p = (uintptr_t)&info;
    const int attrs[] = { 0x34D4,(int)(p>>32),0x34D5,(int)p,End };
    s->egl = _a.eglCreateImageKHR(_a.display,NULL,0x34D3,&s->image,attrs);
    return s->egl != NULL;
}

- (BOOL)setup:(ScanoutSlot *)s width:(unsigned)w height:(unsigned)h {
    NSDictionary *props = @{(id)kIOSurfaceWidth:@(w), (id)kIOSurfaceHeight:@(h),
        (id)kIOSurfaceBytesPerElement:@4, (id)kIOSurfacePixelFormat:@(0x42475241)};
    IOSurfaceRef surface = IOSurfaceCreate((__bridge CFDictionaryRef)props);
    if (!surface) return NO;
    MTLTextureDescriptor *desc = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm
        width:w height:h mipmapped:NO];
    desc.storageMode = MTLStorageModeShared;
    desc.usage = MTLTextureUsageShaderRead | MTLTextureUsageRenderTarget | MTLTextureUsagePixelFormatView;
    s->texture = [_device newTextureWithDescriptor:desc iosurface:surface plane:0];
    CFRelease(surface);
    if (!s->texture || ![self wrap:s width:w height:h]) return NO;
    int oldTexture;
    _a.glGetIntegerv(0x8069,&oldTexture);
    _a.glGenTextures(1,&s->name);
    _a.glBindTexture(Texture2D,s->name);
    _a.glEGLImageTargetTexture2DOES(Texture2D,s->egl);
    _a.glBindTexture(Texture2D,oldTexture);
    if (_a.device) {
        const unsigned layout = 0x958D;
        _a.glAcquireTexturesANGLE(1,&s->name,&layout);
    }
    _a.glGenFramebuffers(1,&s->fbo);
    _a.glBindFramebuffer(Draw,s->fbo);
    _a.glFramebufferTexture2D(Draw,0x8CE0,Texture2D,s->name,0);
    return s->name && s->fbo && _a.glCheckFramebufferStatus(Draw) == Complete && !_a.glGetError();
}

// ANGLE Vulkan can defer clears. Transfer ownership to the external reader
// before signalling the fence, then reacquire only after the lease expires.
- (void)publish:(ScanoutSlot *)s {
    if (!_a.device) return;
    _a.glReleaseTexturesANGLE(1,&s->name,&s->layout);
    s->released = YES;
}

- (void)acquire:(ScanoutSlot *)s {
    if (!s->released) return;
    _a.glAcquireTexturesANGLE(1,&s->name,&s->layout);
    s->released = NO;
}

// Exercise the same blit and handoff as scanout. A GLES clear alone can
// stay deferred until a later pass and is not a reliable sharing test.
- (NSString *)probe:(ScanoutSlot *)s {
    const unsigned read = 0x8CA8, rgba = 0x1908;
    const uint8_t pattern[] = {255,0,0,255, 0,0,255,255};
    int oldRead, oldTexture;
    _a.glGetIntegerv(0x8CAA,&oldRead);
    _a.glGetIntegerv(0x8069,&oldTexture);
    unsigned fb = 0, tex = 0;
    _a.glGenTextures(1,&tex);
    _a.glBindTexture(Texture2D,tex);
    _a.glTexImage2D(Texture2D,0,0x8058,2,1,0,rgba,0x1401,pattern);
    _a.glBindTexture(Texture2D,oldTexture);
    _a.glGenFramebuffers(1,&fb);
    _a.glBindFramebuffer(read,fb);
    _a.glFramebufferTexture2D(read,0x8CE0,Texture2D,tex,0);
    _a.glBindFramebuffer(Draw,s->fbo);
    int width = s->texture.width > 1 ? 2 : 1;
    _a.glBlitFramebuffer(0,0,width,1,0,0,width,1,0x4000,0x2600);
    _a.glBindFramebuffer(read,oldRead);
    _a.glDeleteFramebuffers(1,&fb);
    _a.glDeleteTextures(1,&tex);
    [self publish:s];
    _a.glFinish();
    unsigned error = _a.glGetError();
    uint32_t pixels[2] = {0};
    [s->texture getBytes:pixels bytesPerRow:8 fromRegion:MTLRegionMake2D(0,0,width,1) mipmapLevel:0];
    if (error || pixels[0] != 0xffff0000 || (width == 2 && pixels[1] != 0xff0000ff)) {
        return [NSString stringWithFormat:@"GLES to Metal color check failed (%@, GL %#x, %08x %08x)",
                self.backend,error,pixels[0],pixels[1]];
    }
    return nil;
}

- (CrateSurface *)captureX:(uint32_t)x y:(uint32_t)y width:(uint32_t)w height:(uint32_t)h {
    if (_failure) return nil;
    if (!_device) {
        _device = MTLCreateSystemDefaultDevice();
        _failure = _device ? loadAPI(&_a) : @"Metal unavailable";
        if (_failure) return nil;
    }
    if (!w || !h || (uint64_t)w*h > 8388608 || x > INT_MAX-w || y > INT_MAX-h) {
        _failure = @"Scanout outside Metal budget";
        return nil;
    }
    int slot = 0;
    while (slot < ScanoutSlots && _slots[slot] && atomic_load(&_slots[slot]->busy)) ++slot;
    if (slot == ScanoutSlots) return nil; // Coalesce. A display tick will request the last frame.
    int oldDraw;
    _a.glGetIntegerv(0x8CA6,&oldDraw);
    ScanoutSlot *s = _slots[slot];
    if (!s || s->texture.width != w || s->texture.height != h) {
        [self destroy:s];
        _slots[slot] = s = [ScanoutSlot new];
        if (![self setup:s width:w height:h]) _failure = @"IOSurface import or framebuffer incomplete";
    }
    if (!_checked) {
        if (gCheckedDisplay == _a.display) {
            if (_a.device && gCheckedImportSurface && !_importSurface) {
                [self destroy:s];
                _slots[slot] = s = [ScanoutSlot new];
                _importSurface = YES;
                if (![self setup:s width:w height:h]) _failure = @"IOSurface import failed";
            }
            _checked = !_failure;
        } else {
            if (!_failure) _failure = [self probe:s];
            if (_failure && _a.device && !_importSurface) {
                NSString *first = _failure;
                [self destroy:s];
                _slots[slot] = s = [ScanoutSlot new];
                _importSurface = YES;
                _failure = [self setup:s width:w height:h] ? [self probe:s] : @"IOSurface import failed";
                if (_failure) _failure = [NSString stringWithFormat:@"%@, %@", first, _failure];
            }
            _checked = !_failure;
            if (_checked) {
                gCheckedDisplay = _a.display;
                gCheckedImportSurface = _importSurface;
            }
        }
    }
    void *sync = NULL;
    if (!_failure) {
        [self acquire:s];
        _a.glBindFramebuffer(Draw,s->fbo);
        // Preserve GL's first-row convention. Every rotating slot receives
        // a complete screen, even after unrelated damage or skipped flushes.
        _a.glBlitFramebuffer(x,y,x+w,y+h,0,0,w,h,0x4000,0x2600);
        [self publish:s];
        if (!_a.glGetError()) {
            // One monotonic timeline per leased slot. A later frame on another
            // slot cannot make this frame visible to the compositor early.
            if (_a.eglCreateSync) {
                if (!s->event) s->event = [_device newSharedEvent];
                if (s->event) {
                    uint64_t value = ++s->value;
                    const intptr_t eventAttrs[] = {
                        0x34D9, (intptr_t)(__bridge void *)s->event,
                        0x34DA, (uint32_t)value, 0x34DB, (uint32_t)(value >> 32), End
                    };
                    sync = _a.eglCreateSync(_a.display,0x34D8,eventAttrs);
                }
                if (!sync) _a.eglCreateSync = NULL;
            }
            if (!sync) {
                s->event = nil;
                const int attrs[] = { End };
                sync = _a.eglCreateSyncKHR(_a.display,0x30F9,attrs);
            }
        }
        _a.glFlush();
        if (!sync) _failure = @"Scanout blit or EGL fence failed";
    }
    _a.glBindFramebuffer(Draw,oldDraw);
    if (!sync) return nil;
    atomic_store(&s->busy,true);
    return [[CrateSurface alloc] initWithSlot:s api:_a sync:sync];
}
@end
