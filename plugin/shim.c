#include "session.h"
#include "policy.h"
#include "np_api.h"
#include <dlfcn.h>
#include <errno.h>
#include <limits.h>
#include <mach/mach.h>
#include <mach/mach_vm.h>
#include <stdatomic.h>
#include <stdio.h>
#include <unistd.h>

int (*ap_real_connect)(int,const struct sockaddr *,socklen_t);
int (*ap_real_close)(int);
int (*ap_real_getsockname)(int,struct sockaddr *,socklen_t *);
int (*ap_real_getpeername)(int,struct sockaddr *,socklen_t *);
static ssize_t (*real_sendmsg)(int,const struct msghdr *,int);
static ssize_t (*real_recvmsg)(int,struct msghdr *,int);
static ssize_t (*real_send)(int,const void *,size_t,int);
static const struct ap_np_api *api;
static atomic_int committed,eligible,service;
static char controller[PATH_MAX];
static pid_t owner;
static _Thread_local int checking;

// Wine's native ntdll image is visible to dyld before its main thread/PEB
// exists. NtCurrentTeb can therefore return a non-null, unreadable value during
// loader notifications. Never dereference Wine bootstrap pointers directly.
static int read_wine_memory(uintptr_t base,size_t offset,void *out,size_t length) {
 if(!base||offset>UINTPTR_MAX-base||length>UINTPTR_MAX-(base+offset))return 0;
 mach_vm_size_t copied=0;
 return mach_vm_read_overwrite(mach_task_self(),(mach_vm_address_t)(base+offset),
  (mach_vm_size_t)length,(mach_vm_address_t)(uintptr_t)out,&copied)==KERN_SUCCESS&&copied==length;
}
static int game_image(char *out,size_t capacity) {
 void *(*get_teb)(void)=dlsym(RTLD_DEFAULT,"NtCurrentTeb");
 uintptr_t teb=(uintptr_t)(get_teb?get_teb():NULL),peb=0,parameters=0;
 struct {uint16_t length,maximum;uint32_t padding;uintptr_t buffer;} image;
 if(!read_wine_memory(teb,0x60,&peb,sizeof(peb))||
    !read_wine_memory(peb,0x20,&parameters,sizeof(parameters))||
    !read_wine_memory(parameters,0x60,&image,sizeof(image)))return 0;
 if(!image.length||(image.length&1)||image.length>image.maximum||image.length/2>=capacity)return 0;
 uint16_t text[PATH_MAX];
 if(image.length>sizeof(text)||!read_wine_memory(image.buffer,0,text,image.length))return 0;
 for(unsigned i=0;i<image.length/2;i++){if(!text[i]||text[i]>127)return 0;out[i]=(char)text[i];}
 out[image.length/2]=0;return 1;
}

int ap_runtime_allowed(void) {
 if(getpid()!=owner)return 0;
 int cached=atomic_load(&eligible);if(cached)return cached>0;
 if(checking)return 0;checking=1;
 char image[PATH_MAX];int ready=game_image(image,sizeof(image));
 if(ready)atomic_store(&eligible,ap_scope_ok(ap_effective_app(getenv("STEAM_COMPAT_APP_ID"),getenv("SteamAppId"),getenv("SteamGameId")),getenv("SteamGameId"),getenv("WINEPREFIX"),image)?1:-1);
 checking=0;return atomic_load(&eligible)>0;
}
void ap_service_if_eligible(void) {
 if(!atomic_load(&committed)||!ap_runtime_allowed())return;
 int expected=0;
 if(atomic_compare_exchange_strong(&service,&expected,1)&&!ap_control_start(controller))atomic_store(&service,-1);
}
static int hook_connect(int fd,const struct sockaddr *address,socklen_t length) {
 ap_service_if_eligible();if(!ap_runtime_allowed())return ap_real_connect(fd,address,length);
 pthread_mutex_lock(&ap.lock);
 struct sockaddr_in target;int selected=ap_destination_locked(fd,address,length,&target);
 if(!selected){pthread_mutex_unlock(&ap.lock);return ap_real_connect(fd,address,length);}
 int result=selected<0?-1:ap_real_connect(fd,(struct sockaddr *)&target,sizeof(target));
 if(selected>0&&result==0){ap.connected=1;ap.exposed_local.sin_addr=ap.route_source;}
 pthread_mutex_unlock(&ap.lock);return result;
}
static ssize_t hook_sendmsg(int fd,const struct msghdr *message,int flags) {
 ap_service_if_eligible();if(!ap_runtime_allowed()||!message)return real_sendmsg(fd,message,flags);
 pthread_mutex_lock(&ap.lock);
 struct sockaddr_in target;int selected=ap_destination_locked(fd,message->msg_name,message->msg_namelen,&target);
 if(!selected){pthread_mutex_unlock(&ap.lock);return real_sendmsg(fd,message,flags);}
 ssize_t result=-1;
 if(selected>0){
  struct msghdr copy=*message;
  // Connected Wine UDP sends have no msg_name. Darwin rejects adding one
  // with EISCONN; the socket already points at our relay after admission.
  if(message->msg_name){copy.msg_name=&target;copy.msg_namelen=sizeof(target);}
  result=real_sendmsg(fd,&copy,flags);
 }
 pthread_mutex_unlock(&ap.lock);return result;
}
static ssize_t hook_send(int fd,const void *bytes,size_t length,int flags) {
 ap_service_if_eligible();if(!ap_runtime_allowed())return real_send(fd,bytes,length,flags);
 pthread_mutex_lock(&ap.lock);
 struct sockaddr_in target;int selected=ap_destination_locked(fd,NULL,0,&target);
 if(!selected){pthread_mutex_unlock(&ap.lock);return real_send(fd,bytes,length,flags);}
 // Admission requires a kernel O_NONBLOCK Wine socket, checked on every send.
 // Never rely on MSG_DONTWAIT, which Darwin does not honor for every send path.
 ssize_t result=selected<0?-1:real_send(fd,bytes,length,flags);
 pthread_mutex_unlock(&ap.lock);return result;
}
static ssize_t hook_recvmsg(int fd,struct msghdr *message,int flags) {
 ap_service_if_eligible();if(!ap_runtime_allowed())return real_recvmsg(fd,message,flags);
 // Wine normally calls recvmsg nonblocking, but never hold the session lock
 // across a potentially blocking read; dup retains socket identity against reuse.
 pthread_mutex_lock(&ap.lock);
 int selected=ap_mapped_fd_locked(fd);
 int blocked=selected&&(!ap.enabled||!ap.engine);
 struct sockaddr_in local=ap.local,remote=ap.remote;
 pthread_mutex_unlock(&ap.lock);
 if(blocked){errno=ECONNRESET;return -1;}
 if(!selected||!message)return real_recvmsg(fd,message,flags);
 socklen_t capacity=message->msg_namelen;
 struct sockaddr_storage source={0};
 struct msghdr copy=*message;
 if(message->msg_name){copy.msg_name=&source;copy.msg_namelen=sizeof(source);}
 ssize_t result=real_recvmsg(fd,&copy,flags);
 message->msg_flags=copy.msg_flags;message->msg_controllen=copy.msg_controllen;
 if(result>=0&&message->msg_name) {
  if(selected&&copy.msg_namelen>=sizeof(local)) {
   const struct sockaddr_in *from=(const struct sockaddr_in *)&source;
   if(from->sin_family==AF_INET&&from->sin_port==local.sin_port&&from->sin_addr.s_addr==local.sin_addr.s_addr)memcpy(&source,&remote,sizeof(remote));
  }
  size_t bytes=capacity<copy.msg_namelen?capacity:copy.msg_namelen;
  if(bytes>sizeof(source))bytes=sizeof(source);
  memcpy(message->msg_name,&source,bytes);message->msg_namelen=copy.msg_namelen;
 }
 return result;
}
static int hook_peer(int fd,struct sockaddr *address,socklen_t *length) {
 ap_service_if_eligible();if(!ap_runtime_allowed())return ap_real_getpeername(fd,address,length);
 pthread_mutex_lock(&ap.lock);
 int result;
 if(ap_mapped_fd_locked(fd)&&ap.connected&&address&&length){socklen_t n=*length;memcpy(address,&ap.remote,n<sizeof(ap.remote)?n:sizeof(ap.remote));*length=sizeof(ap.remote);result=0;}
 else result=ap_real_getpeername(fd,address,length);
 pthread_mutex_unlock(&ap.lock);return result;
}
static int hook_local(int fd,struct sockaddr *address,socklen_t *length) {
 ap_service_if_eligible();if(!ap_runtime_allowed())return ap_real_getsockname(fd,address,length);
 pthread_mutex_lock(&ap.lock);
 int result;
 if(ap_mapped_fd_locked(fd)&&address&&length){socklen_t n=*length;memcpy(address,&ap.exposed_local,n<sizeof(ap.exposed_local)?n:sizeof(ap.exposed_local));*length=sizeof(ap.exposed_local);result=0;}
 else result=ap_real_getsockname(fd,address,length);
 pthread_mutex_unlock(&ap.lock);return result;
}
static int hook_close(int fd) {
 ap_service_if_eligible();
 if(!ap_runtime_allowed())return ap_real_close(fd);
 pthread_mutex_lock(&ap.lock);
 if(!ap_mapped_fd_locked(fd)){pthread_mutex_unlock(&ap.lock);return ap_real_close(fd);}
 if(fd==ap.gamefd) {
  int other=ap_other_view_locked(fd);
  if(other>=0)ap.gamefd=other;else ap_close_locked();
 }
 int result=ap_real_close(fd);pthread_mutex_unlock(&ap.lock);return result;
}
struct binding {const char *name;uintptr_t replacement;void *original;uintptr_t *slot;};
static void bind_image(const struct mach_header_64 *mh,intptr_t slide,const char *path) {
 (void)path;
 if(atomic_load(&committed))return;
 struct binding bindings[]={
  {"connect",(uintptr_t)hook_connect,ap_real_connect,NULL},
  {"sendmsg",(uintptr_t)hook_sendmsg,real_sendmsg,NULL},
  {"recvmsg",(uintptr_t)hook_recvmsg,real_recvmsg,NULL},
  {"send",(uintptr_t)hook_send,real_send,NULL},
  {"getpeername",(uintptr_t)hook_peer,ap_real_getpeername,NULL},
  {"getsockname",(uintptr_t)hook_local,ap_real_getsockname,NULL},
  {"close",(uintptr_t)hook_close,ap_real_close,NULL}};
 size_t count=sizeof(bindings)/sizeof(bindings[0]);
 for(size_t i=0;i<count;i++)if(!bindings[i].original||api->count_pointers(mh,slide,(uintptr_t)bindings[i].original,&bindings[i].slot)!=1)return;
 size_t done=0;
 for(;done<count;done++)if(!api->swap_pointer(bindings[done].slot,(uintptr_t)bindings[done].original,bindings[done].replacement))break;
 if(done!=count){while(done){done--;api->swap_pointer(bindings[done].slot,bindings[done].replacement,(uintptr_t)bindings[done].original);}return;}
 atomic_store(&committed,1);ap_service_if_eligible();
}
__attribute__((constructor)) static void initialize(void) {
 owner=getpid();
 if(!getenv("AP_CAPTURE_LOCAL_PLUGIN")||strcmp(getenv("AP_CAPTURE_LOCAL_PLUGIN"),"1")||
    !ap_effective_app(getenv("STEAM_COMPAT_APP_ID"),getenv("SteamAppId"),getenv("SteamGameId"))||
    !getenv("WINEPREFIX")||strcmp(getenv("WINEPREFIX"),AP_PREFIX))return;
 Dl_info info;
 if(!dladdr((void *)initialize,&info)||!info.dli_fname)return;
 char directory[PATH_MAX];if(!realpath(info.dli_fname,directory))return;
 char *slash=strrchr(directory,'/');if(!slash)return;*slash=0;
 if(snprintf(controller,sizeof(controller),"%s/AP Capture.app/Contents/MacOS/APCapture",directory)>=(int)sizeof(controller))return;
 ap_real_connect=dlsym(RTLD_DEFAULT,"connect");ap_real_close=dlsym(RTLD_DEFAULT,"close");
 ap_real_getpeername=dlsym(RTLD_DEFAULT,"getpeername");ap_real_getsockname=dlsym(RTLD_DEFAULT,"getsockname");real_sendmsg=dlsym(RTLD_DEFAULT,"sendmsg");
 real_recvmsg=dlsym(RTLD_DEFAULT,"recvmsg");real_send=dlsym(RTLD_DEFAULT,"send");
 char host[PATH_MAX];const char *home=getenv("HOME");if(!home)return;
 if(snprintf(host,sizeof(host),"%s/Library/Application Support/notproton/plugin-host.dylib",home)>=(int)sizeof(host))return;
 void *library=dlopen(host,RTLD_NOW|RTLD_LOCAL);if(!library)return;
 const struct ap_np_api *(*get)(unsigned)=dlsym(library,"np_plugin_api_get");api=get?get(1):NULL;
 if(!api||api->version!=1)return;
 api->on_first_image("ntdll.so","-unix/",bind_image);
}

#ifdef AP_CAPTURE_TESTING
int ap_test_retained_fd(void){return ap.duplicate;}
#endif
