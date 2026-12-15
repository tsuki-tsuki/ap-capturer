#include <sys/socket.h>
#include <stdint.h>
#include <unistd.h>
#include <string.h>
#include <stdlib.h>
#include "../local_target.h"
// An isolated Wine-shaped image; no actual game or Wine process is launched.
static unsigned char teb[0x100],peb[0x100],parameters[0x100];
static uint16_t image[1024];
__attribute__((constructor))static void init(void) {
 const char *p=getenv("AP_FIXTURE_IMAGE");if(!p)p=AP_GAME_IMAGE;size_t n=strlen(p);for(size_t i=0;i<n;i++)image[i]=(unsigned char)p[i];
 *(void **)(teb+0x60)=peb;*(void **)(peb+0x20)=parameters;
 *(uint16_t *)(parameters+0x60)=(uint16_t)(n*2);*(uint16_t *)(parameters+0x62)=(uint16_t)(n*2+2);*(void **)(parameters+0x68)=image;
}
void *NtCurrentTeb(void){return getenv("AP_FIXTURE_UNREADY")?(void *)(uintptr_t)1:teb;}
int fixture_connect(int fd,const struct sockaddr *a,socklen_t n){return connect(fd,a,n);}
ssize_t fixture_sendmsg(int fd,const struct msghdr *m,int flags){return sendmsg(fd,m,flags);}
ssize_t fixture_recvmsg(int fd,struct msghdr *m,int flags){return recvmsg(fd,m,flags);}
ssize_t fixture_send(int fd,const void *b,size_t n,int flags){return send(fd,b,n,flags);}
int fixture_peer(int fd,struct sockaddr *a,socklen_t *n){return getpeername(fd,a,n);}
int fixture_close(int fd){return close(fd);}

int fixture_local(int fd,struct sockaddr *a,socklen_t *n){return getsockname(fd,a,n);}
