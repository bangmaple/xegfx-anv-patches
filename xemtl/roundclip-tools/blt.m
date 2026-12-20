// blt: private MTLBuffer upload via blit copy then readback, varied sizes/offsets (Dawn Graphite static buffers: 5092 B private)
#import <Metal/Metal.h>
#import "xemtl_load.h"
int main(void){@autoreleasepool{ id<MTLDevice> d=xemtl_device(); id<MTLCommandQueue> q=[d newCommandQueue]; int bad=0;
 size_t sz[]={16,64,4092,5088,5092,5096,16388,5092}; size_t so[]={0,0,0,0,0,0,0,256}; size_t dof[]={0,0,0,0,0,0,0,512};
 for(int t=0;t<8;t++){ size_t n=sz[t]; id<MTLBuffer> src=[d newBufferWithLength:n+so[t]+16 options:MTLResourceStorageModeShared]; uint8_t*p=src.contents; for(size_t i=0;i<n+so[t]+16;i++)p[i]=(uint8_t)(i*7+3);
  id<MTLBuffer> pv=[d newBufferWithLength:n+dof[t]+64 options:MTLResourceStorageModePrivate]; id<MTLBuffer> rb=[d newBufferWithLength:n+dof[t]+64 options:MTLResourceStorageModeShared]; memset(rb.contents,0xEE,rb.length);
  id<MTLCommandBuffer> cb=[q commandBuffer]; id<MTLBlitCommandEncoder> b=[cb blitCommandEncoder];
  [b copyFromBuffer:src sourceOffset:so[t] toBuffer:pv destinationOffset:dof[t] size:n]; [b endEncoding];
  id<MTLBlitCommandEncoder> b2=[cb blitCommandEncoder]; [b2 copyFromBuffer:pv sourceOffset:dof[t] toBuffer:rb destinationOffset:dof[t] size:n]; [b2 endEncoding]; [cb commit]; [cb waitUntilCompleted];
  const uint8_t*r=rb.contents; size_t first=(size_t)-1,cnt=0; for(size_t i=0;i<n;i++) if(r[dof[t]+i]!=p[so[t]+i]){cnt++; if(first==(size_t)-1)first=i;}
  printf("n=%zu so=%zu do=%zu: %s (mismatch %zu first %zd)\n",n,so[t],dof[t],cnt?"FAIL":"ok",cnt,(ssize_t)first); bad+=cnt?1:0; }
 printf("%s\n",bad?"BLIT FAIL":"all blit ok");}}
