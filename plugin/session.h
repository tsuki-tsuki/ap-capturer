#ifndef AP_SESSION_H
#define AP_SESSION_H
#include <sys/socket.h>
#include <netinet/in.h>
#include <pthread.h>
#include <stdint.h>
#include "../include/ap_capture.h"
struct ap_session {
 pthread_mutex_t lock;
 int enabled,auto_discover,mapped,connected,gamefd,duplicate,downstream,upstream;
 struct sockaddr_in remote,local,exposed_local;
 struct in_addr route_source;
 uint32_t servers[16]; size_t server_count;
 uint64_t socket_identity;
 ApEngine *engine;
 ApBuffer inventory;
 double heartbeat,started,activity;
 const char *notice;
};
extern struct ap_session ap;
double ap_now(void);
void ap_stop_locked(const char *notice);
void ap_close_locked(void);
int ap_mapped_fd_locked(int fd);
int ap_other_view_locked(int excluding);
int ap_map_locked(int fd,const struct sockaddr *remote,socklen_t length);
int ap_destination_locked(int fd,const struct sockaddr *remote,socklen_t length,struct sockaddr_in *out);
int ap_control_start(const char *controller);
int ap_runtime_allowed(void);
void ap_service_if_eligible(void);
extern int (*ap_real_connect)(int,const struct sockaddr *,socklen_t);
extern int (*ap_real_close)(int);
extern int (*ap_real_getsockname)(int,struct sockaddr *,socklen_t *);
extern int (*ap_real_getpeername)(int,struct sockaddr *,socklen_t *);
#endif
