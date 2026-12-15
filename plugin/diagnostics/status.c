// Read-only diagnostic loaded into our own controller executable so the game's
// existing audit-token authentication stays intact. Never sends Start/Stop/export.
#include <sys/socket.h>
#include <sys/un.h>
#include <libproc.h>
#include <netinet/in.h>
#include <arpa/inet.h>
#include <fcntl.h>
#include <dirent.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

static int transfer(int fd,void *data,size_t size,int writing){char *p=data;while(size){ssize_t n=writing?write(fd,p,size):read(fd,p,size);if(n<=0)return 0;p+=n;size-=(size_t)n;}return 1;}
__attribute__((constructor)) static void diagnose(void) {
 const char *value=getenv("AP_CAPTURE_DIAG_PID");if(!value)return;
 int target=atoi(value);if(target<=0)_exit(2);
 char root[1024],directory[1024];if(!confstr(_CS_DARWIN_USER_TEMP_DIR,root,sizeof(root)))_exit(3);
 if(snprintf(directory,sizeof(directory),"%sap-capture-%u",root,(unsigned)getuid())>=(int)sizeof(directory))_exit(3);
 DIR *dir=opendir(directory);if(!dir)_exit(4);
 int found=0;struct dirent *entry;
 while((entry=readdir(dir))) {
  int pid;unsigned version;char tail;
  if(sscanf(entry->d_name,"%d-%u.sock%c",&pid,&version,&tail)!=2||pid!=target)continue;
  struct sockaddr_un address={.sun_len=sizeof(address),.sun_family=AF_UNIX};
  if(snprintf(address.sun_path,sizeof(address.sun_path),"%s/%s",directory,entry->d_name)>=(int)sizeof(address.sun_path))continue;
  int fd=socket(AF_UNIX,SOCK_STREAM,0);if(fd<0)continue;
  struct timeval timeout={.tv_sec=2};setsockopt(fd,SOL_SOCKET,SO_RCVTIMEO,&timeout,sizeof(timeout));
  int no_signal=1;setsockopt(fd,SOL_SOCKET,SO_NOSIGPIPE,&no_signal,sizeof(no_signal));
  if(connect(fd,(struct sockaddr *)&address,sizeof(address))){close(fd);continue;}
  audit_token_t token;socklen_t size=sizeof(token);uid_t uid;gid_t gid;
  if(getpeereid(fd,&uid,&gid)||uid!=getuid()||getsockopt(fd,0,LOCAL_PEERTOKEN,&token,&size)||token.val[5]!=(unsigned)target||token.val[7]!=version){close(fd);continue;}
  uint32_t request[2]={htonl(4),0},reply[2];char text[4097];
  if(transfer(fd,request,sizeof(request),1)&&transfer(fd,reply,sizeof(reply),0)&&ntohl(reply[0])==0&&ntohl(reply[1])<=4096&&transfer(fd,text,ntohl(reply[1]),0)) {
   text[ntohl(reply[1])]=0;printf("PLUGIN_STATUS %s\n",text);found=1;
  }
  close(fd);
 }
 closedir(dir);
 struct proc_fdinfo fds[8192];int bytes=proc_pidinfo(target,PROC_PIDLISTFDS,0,fds,sizeof(fds));
 for(int i=0;bytes>0&&i<bytes/(int)sizeof(fds[0]);i++) {
  if(fds[i].proc_fdtype!=PROX_FDTYPE_SOCKET)continue;
  struct socket_fdinfo info;if(proc_pidfdinfo(target,fds[i].proc_fd,PROC_PIDFDSOCKETINFO,&info,sizeof(info))!=(int)sizeof(info)||info.psi.soi_family!=AF_INET||info.psi.soi_type!=SOCK_DGRAM)continue;
  struct in_sockinfo *ip=&info.psi.soi_proto.pri_in;char local[INET_ADDRSTRLEN],remote[INET_ADDRSTRLEN];
  inet_ntop(AF_INET,&ip->insi_laddr.ina_46.i46a_addr4,local,sizeof(local));inet_ntop(AF_INET,&ip->insi_faddr.ina_46.i46a_addr4,remote,sizeof(remote));
  printf("GAME_UDP fd=%u nonblocking=%d local=%s:%u remote=%s:%u\n",fds[i].proc_fd,!!(info.pfi.fi_openflags&O_NONBLOCK),local,ntohs((uint16_t)ip->insi_lport),remote,ntohs((uint16_t)ip->insi_fport));
 }
 fflush(stdout);_exit(found?0:5);
}
