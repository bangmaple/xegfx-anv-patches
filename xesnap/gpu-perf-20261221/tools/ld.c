#include <dlfcn.h>
#include <stdio.h>
#include <unistd.h>
int main(int c,char**v){ void*d=dlopen(v[2],RTLD_NOW); void*h=dlopen(v[1],RTLD_NOW); if(!h){printf("dlopen fail %s\n",dlerror());return 1;}
 usleep(3000000); int(*st)(unsigned long*)=dlsym(d,"xesnap_status"); unsigned long o[4]={0}; int r=st(o);
 printf("status rc=%d %lu %lu %lu %lu\n",r,o[0],o[1],o[2],o[3]); return 0;}
