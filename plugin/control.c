#include "session.h"
#include "policy.h"
#include <sys/stat.h>
#include <sys/un.h>
#include <libproc.h>
#include <mach/mach.h>
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <stdio.h>
#include <stdlib.h>
#include <unistd.h>

extern int ap_worker_start(void);
static int listener=-1;
static char expected_controller[PATH_MAX];
static int read_all(int fd,void *bytes,size_t length) {
 unsigned char *p=bytes;
 while(length){ssize_t n=read(fd,p,length);if(n<0&&errno==EINTR)continue;if(n<=0)return 0;p+=n;length-=(size_t)n;}return 1;
}
static int write_all(int fd,const void *bytes,size_t length) {
 const unsigned char *p=bytes;
 while(length){ssize_t n=write(fd,p,length);if(n<0&&errno==EINTR)continue;if(n<=0)return 0;p+=n;length-=(size_t)n;}return 1;
}
static int authorized(int fd) {
 uid_t uid;gid_t gid;audit_token_t token;socklen_t size=sizeof(token);
 if(getpeereid(fd,&uid,&gid)||uid!=getuid()||getsockopt(fd,0,LOCAL_PEERTOKEN,&token,&size)||size!=sizeof(token))return 0;
 char path[PROC_PIDPATHINFO_MAXSIZE],resolved[PATH_MAX];
 return proc_pidpath_audittoken(&token,path,sizeof(path))>0&&realpath(path,resolved)&&!strcmp(resolved,expected_controller);
}
static void respond(int fd,uint32_t status,const void *bytes,size_t size) {
 if(size>16*1024*1024)return;
 uint32_t header[2]={htonl(status),htonl((uint32_t)size)};
 if(write_all(fd,header,sizeof(header)))write_all(fd,bytes,size);
}
static int parse_servers(char *text,size_t length,uint32_t *servers,size_t *count) {
 if(!length||length>512||memchr(text,0,length))return 0;
 text[length]=0;*count=0;
 char *save=NULL;
 for(char *p=strtok_r(text,"\n",&save);p;p=strtok_r(NULL,"\n",&save)) {
  struct in_addr address;
  if(*count==16||inet_pton(AF_INET,p,&address)!=1||!ap_ipv4_ok(address.s_addr))return 0;
  for(size_t i=0;i<*count;i++)if(servers[i]==address.s_addr)return 0;
  servers[(*count)++]=address.s_addr;
 }
 return *count>0;
}
static void command(int client) {
 uint32_t header[2];char request[513];
 if(!authorized(client)||!read_all(client,header,sizeof(header)))return;
 uint32_t op=ntohl(header[0]),length=ntohl(header[1]);
 if(length>512||!read_all(client,request,length))return;
 uint32_t servers[16];size_t count=0;
 if((op==1&&length&&!parse_servers(request,length,servers,&count))||(op!=1&&length)){respond(client,1,NULL,0);return;}
 void *response=NULL;size_t response_size=0;uint32_t error=0;char status[2048];
 pthread_mutex_lock(&ap.lock);
 if(op==1) {
  if(ap.mapped||ap.enabled)error=1;
  else {memcpy(ap.servers,servers,count*sizeof(*servers));ap.server_count=count;ap.auto_discover=length==0;ap.enabled=1;ap.started=ap.heartbeat=ap_now();ap.notice=ap.auto_discover?"Listening for Azur Promilia UDP 32001; log in now":"Ready; return to title and log in";}
 } else if(op==2)ap_stop_locked("Capture stopped; reconnect game before restarting");
 else if(op==3) {
  if(!ap.inventory.data)error=1;
  else {response_size=ap.inventory.length;response=malloc(response_size);if(response)memcpy(response,ap.inventory.data,response_size);else error=1;}
 } else if(op==4) {
  if(ap.enabled)ap.heartbeat=ap_now();
  char remote[INET_ADDRSTRLEN]="";
  if(ap.engine)inet_ntop(AF_INET,&ap.remote.sin_addr,remote,sizeof(remote));
  ApBuffer summary=ap_engine_summary(ap.engine);
  int n=snprintf(status,sizeof(status),"{\"appId\":" AP_APPID ",\"enabled\":%s,\"relaying\":%s,\"inventory\":%s,\"serverIPv4\":\"%s\",\"notice\":\"%s\",\"summary\":%.*s}",
   ap.enabled?"true":"false",ap.engine?"true":"false",ap.inventory.data?"true":"false",remote,ap.notice,
   summary.data?(int)summary.length:4,summary.data?(const char *)summary.data:"null");
  ap_buffer_free(summary);
  if(n>0&&(size_t)n<sizeof(status)){response=status;response_size=(size_t)n;}else error=1;
 } else error=1;
 pthread_mutex_unlock(&ap.lock);
 respond(client,error,response,response_size);
 if(response&&response!=status)free(response);
}
static void *control_worker(void *unused) {
 (void)unused;
 for(;;) {
  int client=accept(listener,NULL,NULL);if(client<0){if(errno==EINTR)continue;break;}
  fcntl(client,F_SETFD,FD_CLOEXEC);
  struct timeval timeout={.tv_sec=2};setsockopt(client,SOL_SOCKET,SO_RCVTIMEO,&timeout,sizeof(timeout));setsockopt(client,SOL_SOCKET,SO_SNDTIMEO,&timeout,sizeof(timeout));
  int no_sigpipe=1;setsockopt(client,SOL_SOCKET,SO_NOSIGPIPE,&no_sigpipe,sizeof(no_sigpipe));
  command(client);close(client);
 }
 return NULL;
}
int ap_control_start(const char *controller) {
 char temp[PATH_MAX],directory[PATH_MAX],path[PATH_MAX];
 if(!controller||!realpath(controller,expected_controller))return 0;
 if(!confstr(_CS_DARWIN_USER_TEMP_DIR,temp,sizeof(temp)))return 0;
 if(snprintf(directory,sizeof(directory),"%sap-capture-%u",temp,(unsigned)getuid())>=(int)sizeof(directory))return 0;
 if(mkdir(directory,0700)&&errno!=EEXIST)return 0;
 struct stat st;
 if(lstat(directory,&st)||!S_ISDIR(st.st_mode)||st.st_uid!=getuid()||(st.st_mode&0777)!=0700)return 0;
 audit_token_t self_token;mach_msg_type_number_t token_size=TASK_AUDIT_TOKEN_COUNT;
 if(task_info(mach_task_self(),TASK_AUDIT_TOKEN,(task_info_t)&self_token,&token_size)!=KERN_SUCCESS)return 0;
 if(snprintf(path,sizeof(path),"%s/%d-%u.sock",directory,getpid(),self_token.val[7])>=(int)sizeof(path))return 0;
 // No unlink of an existing endpoint: PID reuse/stale sockets require deliberate cleanup.
 if(lstat(path,&st)==0)return 0;
 struct sockaddr_un address={.sun_family=AF_UNIX};
 if(strlen(path)>=sizeof(address.sun_path))return 0;strcpy(address.sun_path,path);address.sun_len=sizeof(address);
 int fd=socket(AF_UNIX,SOCK_STREAM,0);if(fd<0)return 0;
 fcntl(fd,F_SETFD,FD_CLOEXEC);
 if(bind(fd,(struct sockaddr *)&address,sizeof(address))||chmod(path,0600)||listen(fd,4)){close(fd);unlink(path);return 0;}
 listener=fd;
 if(!ap_worker_start()){close(fd);unlink(path);listener=-1;return 0;}
 pthread_t thread;
 if(pthread_create(&thread,NULL,control_worker,NULL)){close(fd);unlink(path);listener=-1;return 0;}
 pthread_detach(thread);return 1;
}
