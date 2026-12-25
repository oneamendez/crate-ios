// SPDX-License-Identifier: MPL-2.0
// Test with ANGLE, on the same GPU used by the guest.
#import "SharedScanout.h"
#import <dlfcn.h>
#import <assert.h>
#import <stdio.h>

int main(void) {
    @autoreleasepool {
        void *lib = dlopen(getenv("CRATE_EGL"), RTLD_NOW|RTLD_GLOBAL);
        if (!lib) { fprintf(stderr,"%s\n",dlerror()); return 1; }
#define EGL(ret,fn,...) ret (*fn)(__VA_ARGS__) = dlsym(lib,#fn); assert(fn)
        EGL(void *,eglGetProcAddress,const char *);
        EGL(unsigned,eglInitialize,void *,int *,int *);
        EGL(unsigned,eglChooseConfig,void *,const int *,void **,int,int *);
        EGL(void *,eglCreateContext,void *,void *,void *,const int *);
        EGL(unsigned,eglMakeCurrent,void *,void *,void *,void *);
#define GL(ret,fn,...) ret (*fn)(__VA_ARGS__) = eglGetProcAddress(#fn); assert(fn)
        GL(void *,eglGetPlatformDisplayEXT,unsigned,void *,const int *);
        const int attrs[]={0x3203,0x3489,0x3038}; // ANGLE Metal
        void *display=eglGetPlatformDisplayEXT(0x3202,NULL,attrs);
        assert(display && eglInitialize(display,NULL,NULL));
        const int cfg[]={0x3040,64,0x3033,1,0x3024,8,0x3023,8,0x3022,8,0x3021,8,0x3038};
        int count;
        void *config;
        assert(eglChooseConfig(display,cfg,&config,1,&count) && count);
        const int ctx[]={0x3098,3,0x3038};
        void *context=eglCreateContext(display,config,NULL,ctx);
        assert(context && eglMakeCurrent(display,NULL,NULL,context));
        GL(void,glGenTextures,int,unsigned *);
        GL(void,glBindTexture,unsigned,unsigned);
        GL(void,glTexStorage2D,unsigned,int,unsigned,int,int);
        GL(void,glGenFramebuffers,int,unsigned *);
        GL(void,glBindFramebuffer,unsigned,unsigned);
        GL(void,glFramebufferTexture2D,unsigned,unsigned,unsigned,unsigned,int);
        GL(void,glClearColor,float,float,float,float);
        GL(void,glClear,unsigned);
        GL(void,glEnable,unsigned);
        GL(void,glDisable,unsigned);
        GL(void,glScissor,int,int,int,int);
        unsigned tex,fbo;
        glGenTextures(1,&tex); glBindTexture(0xde1,tex);
        glTexStorage2D(0xde1,1,0x8058,884,1636);
        glGenFramebuffers(1,&fbo); glBindFramebuffer(0x8d40,fbo);
        glFramebufferTexture2D(0x8d40,0x8ce0,0xde1,tex,0);
        SharedScanout *pool=[SharedScanout new];
        double ms[100];
        for (int i=0;i<100;i++) @autoreleasepool {
            glClearColor(i%2,0,1,1); glClear(0x4000);
            glEnable(0x0c11); glScissor(2,3,1,1);
            glClearColor(1,0,0,1); glClear(0x4000); glDisable(0x0c11);
            double start=CFAbsoluteTimeGetCurrent();
            CrateSurface *s=[pool captureX:2 y:3 width:880 height:1632];
            ms[i]=1000*(CFAbsoluteTimeGetCurrent()-start);
            if (!s) { NSLog(@"%@",pool.failure); return 2; }
            if (s.readyEvent) {
                id<MTLCommandQueue> q = [s.texture.device newCommandQueue];
                id<MTLCommandBuffer> cmd = [q commandBuffer];
                [cmd encodeWaitForEvent:s.readyEvent value:s.readyValue];
                [cmd commit];
                [cmd waitUntilCompleted];
                assert(cmd.status == MTLCommandBufferStatusCompleted);
                if (!i) printf("Metal shared event signaled.\n");
            } else { assert([s waitForProducer]); }
            uint32_t pixel[2];
            [s.texture getBytes:pixel bytesPerRow:8 fromRegion:MTLRegionMake2D(0,0,2,1) mipmapLevel:0];
            assert(pixel[0]==0xffff0000 && pixel[1]==(i%2 ? 0xffff00ff : 0xff0000ff));
        }
        @autoreleasepool {
            CrateSurface *a=[pool captureX:0 y:0 width:512 height:256];
            CrateSurface *b=[pool captureX:0 y:0 width:512 height:256];
            CrateSurface *c=[pool captureX:0 y:0 width:512 height:256];
            CrateSurface *d=[pool captureX:0 y:0 width:512 height:256];
            assert(d && ![pool captureX:0 y:0 width:512 height:256] && !pool.failure);
            assert([a waitForProducer] && [b waitForProducer] && [c waitForProducer] && [d waitForProducer]);
        }
        assert([[pool captureX:0 y:0 width:64 height:32] waitForProducer]);
        [pool close];
        for(int i=1;i<100;++i) for(int j=i;j>1 && ms[j]<ms[j-1];--j) {
            double tmp=ms[j];ms[j]=ms[j-1];ms[j-1]=tmp;
        }
        printf("100 frames, crop, color, ring and resize passed. Warm submission median %.3f ms, p95 %.3f ms\n",ms[50],ms[95]);
    }
}
