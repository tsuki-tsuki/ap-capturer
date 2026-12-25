#include "session.h"
#include "policy.h"
#include <errno.h>
#include <fcntl.h>
#include <poll.h>
#include <libproc.h>
#include <stdlib.h>
#include <stdio.h>
#include <time.h>
#include <unistd.h>

struct ap_session ap={.lock=PTHREAD_MUTEX_INITIALIZER,.gamefd=-1,.duplicate=-1,.downstream=-1,.upstream=-1,.notice="Capture stopped"};
double ap_now(void) { struct timespec t;clock_gettime(CLOCK_MONOTONIC,&t);return t.tv_sec+t.tv_nsec/1e9; }
static void closefd(int *fd) { if(*fd>=0) { close(*fd);*fd=-1; } }
void ap_stop_locked(const char *notice) {
 ap.enabled=0;ap.auto_discover=0;
 // Keep the mapped marker until Wine closes its FD. Rekeyed traffic must never
 // fall back directly to the server after Stop or relay failure.
 if(ap.duplicate>=0)shutdown(ap.duplicate,SHUT_RDWR);
 closefd(&ap.downstream);closefd(&ap.upstream);
 if(ap.engine){ap_engine_free(ap.engine);ap.engine=NULL;}
 ap_buffer_free(ap.inventory);ap.inventory=(ApBuffer){0};ap.notice=notice;
}
void ap_close_locked(void) {
 ap_stop_locked("Game connection closed; Start again before a fresh login");
 closefd(&ap.duplicate);ap.mapped=0;ap.gamefd=-1;
}
static uint64_t socket_identity(int fd) {
 struct socket_fdinfo info;
 return proc_pidfdinfo(getpid(),fd,PROC_PIDFDSOCKETINFO,&info,sizeof(info))==(int)sizeof(info)?info.psi.soi_so:0;
}
int ap_mapped_fd_locked(int fd) {
 return ap.mapped&&ap.socket_identity&&socket_identity(fd)==ap.socket_identity;
}
int ap_other_view_locked(int excluding) {
 int bytes=proc_pidinfo(getpid(),PROC_PIDLISTFDS,0,NULL,0);
 if(bytes<=0||bytes>1024*1024)return -1;
 // Extra capacity covers concurrent new FDs; a truncated enumeration fails closed.
 size_t capacity=(size_t)bytes+256*sizeof(struct proc_fdinfo);
 struct proc_fdinfo *fds=malloc(capacity);if(!fds)return -1;
 int found=proc_pidinfo(getpid(),PROC_PIDLISTFDS,0,fds,(int)capacity),other=-1;
 if(found>0&&(size_t)found<capacity)for(size_t i=0;i<(size_t)found/sizeof(*fds);i++) {
  int fd=fds[i].proc_fd;
  if(fd!=excluding&&fd!=ap.duplicate&&fds[i].proc_fdtype==PROX_FDTYPE_SOCKET&&ap_mapped_fd_locked(fd)){other=fd;break;}
 }
 free(fds);return other;
}
static int server_allowed(uint32_t address) {
 if(ap.auto_discover)return ap_ipv4_ok(address);
 for(size_t i=0;i<ap.server_count;i++)if(ap.servers[i]==address)return 1;
 return 0;
}
static int udp_socket(int fd) {
 int type=0;socklen_t n=sizeof(type);
 return getsockopt(fd,SOL_SOCKET,SO_TYPE,&type,&n)==0&&type==SOCK_DGRAM;
}
static int nonblock(int fd) {
 int f=fcntl(fd,F_GETFL);return f>=0&&fcntl(fd,F_SETFL,f|O_NONBLOCK)==0&&fcntl(fd,F_SETFD,FD_CLOEXEC)==0;
}
int ap_map_locked(int fd,const struct sockaddr *address,socklen_t size) {
 if(ap.mapped)return ap_mapped_fd_locked(fd);
 int file_flags=fcntl(fd,F_GETFL);
 if(file_flags<0||!(file_flags&O_NONBLOCK))return 0;
 uint64_t identity=socket_identity(fd);if(!identity)return 0;
 if(!ap.enabled||!address||size<sizeof(struct sockaddr_in)||address->sa_family!=AF_INET||!udp_socket(fd))return 0;
 const struct sockaddr_in *remote=(const struct sockaddr_in *)address;
 if(remote->sin_port!=htons(32001)||!server_allowed(remote->sin_addr.s_addr))return 0;
 struct sockaddr_in client={0};socklen_t length=sizeof(client);
 if(getsockname(fd,(struct sockaddr *)&client,&length)||client.sin_family!=AF_INET)return 0;
 // A game may connect its UDP socket before the listener starts; the kernel
 // then reports a concrete local address. Accept that case only when its
 // existing peer is exactly the eligible game server, not an arbitrary bind.
 if(client.sin_addr.s_addr!=INADDR_ANY&&client.sin_addr.s_addr!=htonl(INADDR_LOOPBACK)) {
  struct sockaddr_in peer;socklen_t peer_length=sizeof(peer);
  if(ap_real_getpeername(fd,(struct sockaddr *)&peer,&peer_length)||peer_length<sizeof(peer)||
     peer.sin_family!=AF_INET||peer.sin_port!=remote->sin_port||peer.sin_addr.s_addr!=remote->sin_addr.s_addr)return 0;
 }
 if(!client.sin_port) {
  client.sin_len=sizeof(client);client.sin_family=AF_INET;
  if(bind(fd,(struct sockaddr *)&client,sizeof(client))||getsockname(fd,(struct sockaddr *)&client,&length))return 0;
 }
 int down=socket(AF_INET,SOCK_DGRAM,0),up=socket(AF_INET,SOCK_DGRAM,0),duplicate=fcntl(fd,F_DUPFD_CLOEXEC,0);
 ApEngine *engine=NULL;
 if(down<0||up<0||duplicate<0)goto fail;
 struct sockaddr_in local={.sin_len=sizeof(local),.sin_family=AF_INET,.sin_addr.s_addr=htonl(INADDR_LOOPBACK)};
 if(bind(down,(struct sockaddr *)&local,sizeof(local)))goto fail;
 length=sizeof(local);if(getsockname(down,(struct sockaddr *)&local,&length))goto fail;
 struct sockaddr_in exposed=client;
 if(client.sin_addr.s_addr==INADDR_ANY)client.sin_addr.s_addr=htonl(INADDR_LOOPBACK);
 // Preserve an already-connected game's source interface for the upstream
 // relay. The downstream listener still binds only to loopback and kernel
 // source filtering admits only this exact game socket's local endpoint.
 if(exposed.sin_addr.s_addr!=INADDR_ANY) {
  struct sockaddr_in source=exposed;source.sin_port=0;
  if(bind(up,(struct sockaddr *)&source,sizeof(source)))goto fail;
 }
 if(connect(down,(struct sockaddr *)&client,sizeof(client))||connect(up,address,sizeof(*remote))||!nonblock(down)||!nonblock(up))goto fail;
 engine=ap_engine_new();if(!engine)goto fail;
 ap.mapped=1;ap.socket_identity=identity;ap.gamefd=fd;ap.duplicate=duplicate;ap.downstream=down;ap.upstream=up;
 struct sockaddr_storage previous;socklen_t previous_size=sizeof(previous);
 ap.connected=ap_real_getpeername(fd,(struct sockaddr *)&previous,&previous_size)==0;
 ap.exposed_local=exposed;
 struct sockaddr_in route;socklen_t route_size=sizeof(route);
 if(getsockname(up,(struct sockaddr *)&route,&route_size)==0)ap.route_source=route.sin_addr;
 if(ap.connected)ap.exposed_local.sin_addr=ap.route_source;
 ap.remote=*remote;ap.local=local;ap.engine=engine;ap.activity=ap_now();
 ap.notice="Relaying the selected game UDP connection";
 return 1;
fail:
 if(engine)ap_engine_free(engine);
 if(down>=0)close(down);if(up>=0)close(up);if(duplicate>=0)close(duplicate);
 ap.notice="Relay allocation failed; traffic was not redirected";return 0;
}
int ap_destination_locked(int fd,const struct sockaddr *address,socklen_t size,struct sockaddr_in *out) {
 if(ap_mapped_fd_locked(fd)) {
  if(!ap.enabled||!ap.engine){errno=ECONNRESET;return -1;}
  int flags=fcntl(fd,F_GETFL);
  if(flags<0||!(flags&O_NONBLOCK)){ap_stop_locked("Native socket became blocking; fresh connection required");errno=ECONNRESET;return -1;}
  if(address&&(size<sizeof(struct sockaddr_in)||address->sa_family!=AF_INET||
    ((const struct sockaddr_in *)address)->sin_port!=ap.remote.sin_port||
    ((const struct sockaddr_in *)address)->sin_addr.s_addr!=ap.remote.sin_addr.s_addr)) {
   ap_stop_locked("Selected UDP socket changed endpoint; fresh connection required");errno=ECONNRESET;return -1;
  }
  *out=ap.local;return 1;
 }
 struct sockaddr_storage peer;socklen_t n=sizeof(peer);
 if(!address) {
  if(ap_real_getpeername(fd,(struct sockaddr *)&peer,&n))return 0;
  address=(struct sockaddr *)&peer;size=n;
 }
 if(!ap_map_locked(fd,address,size))return 0;
 // Connected sockets must receive only from the relay. Unconnected sends keep
 // their original socket semantics and only substitute msg_name.
 struct sockaddr_storage connected;socklen_t len=sizeof(connected);
 if(ap_real_getpeername(fd,(struct sockaddr *)&connected,&len)==0&&
    ap_real_connect(fd,(struct sockaddr *)&ap.local,sizeof(ap.local))) {
  ap_stop_locked("Could not redirect connected socket");errno=ECONNRESET;return -1;
 }
 // Darwin may choose a new source address when an implicitly bound UDP
 // socket is reconnected to loopback. Filter the relay by that actual endpoint.
 struct sockaddr_in actual;socklen_t actual_size=sizeof(actual);
 if(ap_real_getsockname(fd,(struct sockaddr *)&actual,&actual_size)||
    connect(ap.downstream,(struct sockaddr *)&actual,sizeof(actual))) {
  ap_stop_locked("Could not filter redirected socket");errno=ECONNRESET;return -1;
 }
 *out=ap.local;return 1;
}
static int32_t forward(void *unused,uint8_t c2s,const uint8_t *data,size_t length) {
 (void)unused;
 int fd=c2s?ap.upstream:ap.downstream;
 return send(fd,data,length,0)==(ssize_t)length?0:-1;
}
static void *relay_worker(void *unused) {
 (void)unused;
 for(;;) {
  pthread_mutex_lock(&ap.lock);
  double now=ap_now();
  if(ap.enabled&&(now-ap.heartbeat>15||now-ap.started>1800))ap_stop_locked("Capture lease ended");
  if(ap.engine&&now-ap.activity>120)ap_stop_locked("Game UDP connection idle; fresh login required");
  for(int dir=0;dir<2&&ap.engine;dir++)for(int batch=0;batch<32&&ap.engine;batch++) {
   uint8_t bytes[65536];int fd=dir?ap.upstream:ap.downstream;
   ssize_t n=recv(fd,bytes,sizeof(bytes),0);
   if(n<0){if(errno!=EAGAIN&&errno!=EWOULDBLOCK&&errno!=EINTR)ap_stop_locked("Relay receive failed");break;}
   ap.activity=now;
   if(ap_engine_push(ap.engine,dir?0:1,bytes,(size_t)n,forward,NULL))ap_stop_locked("Protocol relay failed; fresh login required");
   if(ap.engine) {
    ApBuffer update=ap_engine_snapshot(ap.engine);
    if(update.data){ap_buffer_free(ap.inventory);ap.inventory=update;}
   }
  }
  if(ap.engine&&ap_engine_tick(ap.engine,forward,NULL))ap_stop_locked("Protocol relay stalled; fresh login required");
  pthread_mutex_unlock(&ap.lock);
  struct timespec delay={.tv_nsec=10000000};nanosleep(&delay,NULL);
 }
 return NULL;
}
int ap_worker_start(void) {pthread_t t;if(pthread_create(&t,NULL,relay_worker,NULL))return 0;pthread_detach(t);return 1;}
