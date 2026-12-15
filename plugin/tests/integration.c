#include <assert.h>
#include <arpa/inet.h>
#include <dlfcn.h>
#include <errno.h>
#include <limits.h>
#include <mach/mach.h>
#include <pthread.h>
#include <poll.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/un.h>
#include <unistd.h>
#include <sys/wait.h>
#include <sys/mman.h>
#include <fcntl.h>
#include <stdatomic.h>
#include <ifaddrs.h>
#include <net/if.h>

#define CHECK(x) do{if(!(x)){fprintf(stderr,"FAIL line %d: %s errno=%d\n",__LINE__,#x,errno);exit(1);}}while(0)
static int (*c_connect)(int,const struct sockaddr *,socklen_t);
static ssize_t (*c_sendmsg)(int,const struct msghdr *,int);
static ssize_t (*c_recvmsg)(int,struct msghdr *,int);
static ssize_t (*c_send)(int,const void *,size_t,int);
static int (*c_peer)(int,struct sockaddr *,socklen_t *);
static int (*c_local)(int,struct sockaddr *,socklen_t *);
static int (*c_close)(int);
static char socket_path[104];
static int all(int fd,void *data,size_t n,int writing){char *p=data;while(n){ssize_t r=writing?write(fd,p,n):read(fd,p,n);if(r<=0)return 0;p+=r;n-=(size_t)r;}return 1;}
static int control_at(const char *path,unsigned op,const char *payload,char *out,size_t cap) {
 int fd=socket(AF_UNIX,SOCK_STREAM,0);CHECK(fd>=0);
 struct sockaddr_un a={.sun_family=AF_UNIX,.sun_len=sizeof(a)};CHECK(strlen(path)<sizeof(a.sun_path));strcpy(a.sun_path,path);
 if(connect(fd,(struct sockaddr *)&a,sizeof(a))){close(fd);return -2;}
 struct timeval timeout={.tv_sec=3};setsockopt(fd,SOL_SOCKET,SO_RCVTIMEO,&timeout,sizeof(timeout));
 uint32_t request[2]={htonl(op),htonl(payload?(uint32_t)strlen(payload):0)};
 if(!all(fd,request,sizeof(request),1)||(payload&&!all(fd,(void *)payload,strlen(payload),1))){close(fd);return -1;}
 uint32_t header[2];if(!all(fd,header,sizeof(header),0)){close(fd);return -1;}
 size_t size=ntohl(header[1]);CHECK(size<cap);CHECK(all(fd,out,size,0));out[size]=0;close(fd);return (int)ntohl(header[0]);
}
static int control(unsigned op,const char *payload){char out[4096];return control_at(socket_path,op,payload,out,sizeof(out));}
static int sock(void){int fd=socket(AF_INET,SOCK_DGRAM,0);CHECK(fd>=0);struct timeval timeout={.tv_sec=3};setsockopt(fd,SOL_SOCKET,SO_RCVTIMEO,&timeout,sizeof(timeout));return fd;}
static struct sockaddr_in remote(int port){struct sockaddr_in a={.sin_len=sizeof(a),.sin_family=AF_INET,.sin_port=htons((uint16_t)port)};CHECK(inet_pton(AF_INET,"127.0.0.1",&a.sin_addr)==1);return a;}
struct echo {int fd;int expected_port;};
static void *echo_once(void *arg){struct echo *e=arg;char data[64];struct sockaddr_in from;socklen_t size=sizeof(from);ssize_t n=recvfrom(e->fd,data,sizeof(data),0,(struct sockaddr *)&from,&size);CHECK(n==5&&!memcmp(data,"hello",5));if(e->expected_port>0)CHECK(ntohs(from.sin_port)==e->expected_port);if(e->expected_port<0)CHECK(ntohs(from.sin_port)!=-e->expected_port);CHECK(sendto(e->fd,data,(size_t)n,0,(struct sockaddr *)&from,size)==n);return NULL;}
static atomic_int sender_started;
static void *blocked_send(void *pointer){int fd=*(int *)pointer;atomic_store(&sender_started,1);CHECK(c_send(fd,"x",1,0)==1);return NULL;}
static void stop_with_unrelated_blocking_send(void) {
 int pair[2];CHECK(!socketpair(AF_UNIX,SOCK_STREAM,0,pair));
 int small=1024;setsockopt(pair[0],SOL_SOCKET,SO_SNDBUF,&small,sizeof(small));
 int flags=fcntl(pair[0],F_GETFL);CHECK(!fcntl(pair[0],F_SETFL,flags|O_NONBLOCK));
 CHECK(!fcntl(pair[1],F_SETFL,fcntl(pair[1],F_GETFL)|O_NONBLOCK));
 char bytes[1024]={0};while(send(pair[0],bytes,sizeof(bytes),0)>0){}
 CHECK(!fcntl(pair[0],F_SETFL,flags));
 pthread_t sender;atomic_store(&sender_started,0);CHECK(!pthread_create(&sender,NULL,blocked_send,&pair[0]));
 while(!atomic_load(&sender_started))usleep(1000);usleep(20000);
 // Must not wait for an unrelated blocked stream to release the capture lock.
 CHECK(control(2,NULL)==0);
 while(recv(pair[1],bytes,sizeof(bytes),MSG_DONTWAIT)>0){}
 pthread_join(sender,NULL);close(pair[0]);close(pair[1]);
 CHECK(control(1,"127.0.0.1")==0);
}
static void unselected_traffic(void) {
 int server=sock(),game=sock();CHECK(!fcntl(game,F_SETFL,fcntl(game,F_GETFL)|O_NONBLOCK));struct sockaddr_in address=remote(32002);CHECK(!bind(server,(struct sockaddr *)&address,sizeof(address)));
 struct iovec vector={"hello",5};struct msghdr message={.msg_name=&address,.msg_namelen=sizeof(address),.msg_iov=&vector,.msg_iovlen=1};
 CHECK(c_sendmsg(game,&message,0)==5);
 struct sockaddr_in local,from;socklen_t n=sizeof(local);CHECK(!getsockname(game,(struct sockaddr *)&local,&n));
 char bytes[64];n=sizeof(from);CHECK(recvfrom(server,bytes,sizeof(bytes),0,(struct sockaddr *)&from,&n)==5);
 CHECK(from.sin_port==local.sin_port); // Direct source is the original game's socket, not a relay.
 close(server);CHECK(!c_close(game));
 char response[4096];CHECK(control_at(socket_path,4,NULL,response,sizeof(response))==0);CHECK(strstr(response,"\"relaying\":false"));
 // TCP on the approved address/port also remains direct.
 server=socket(AF_INET,SOCK_STREAM,0);game=socket(AF_INET,SOCK_STREAM,0);CHECK(server>=0&&game>=0);
 address=remote(32001);int reuse=1;CHECK(!setsockopt(server,SOL_SOCKET,SO_REUSEADDR,&reuse,sizeof(reuse)));CHECK(!bind(server,(struct sockaddr *)&address,sizeof(address)));CHECK(!listen(server,1));
 CHECK(!c_connect(game,(struct sockaddr *)&address,sizeof(address)));int accepted=accept(server,NULL,NULL);CHECK(accepted>=0);
 CHECK(c_send(game,"hello",5,0)==5);CHECK(recv(accepted,bytes,sizeof(bytes),0)==5);CHECK(!memcmp(bytes,"hello",5));
 CHECK(!c_close(game));close(accepted);close(server);
 CHECK(control_at(socket_path,4,NULL,response,sizeof(response))==0);CHECK(strstr(response,"\"relaying\":false"));
}
static void roundtrip(int connected) {
 int server=sock(),game=sock();CHECK(!fcntl(game,F_SETFL,fcntl(game,F_GETFL)|O_NONBLOCK));struct sockaddr_in address=remote(32001);CHECK(bind(server,(struct sockaddr *)&address,sizeof(address))==0);
 struct echo echo={server,0};pthread_t worker;CHECK(!pthread_create(&worker,NULL,echo_once,&echo));
 if(connected)CHECK(c_connect(game,(struct sockaddr *)&address,sizeof(address))==0);
 struct iovec vectors[2]={{"he",2},{"llo",3}};struct msghdr message={.msg_iov=vectors,.msg_iovlen=2};
 if(!connected){message.msg_name=&address;message.msg_namelen=sizeof(address);}
 int alias=dup(game);CHECK(alias>=0);
 CHECK(connected?c_send(alias,"hello",5,0)==5:c_sendmsg(alias,&message,0)==5);
 void *plugin=dlopen(getenv("NOTPROTON_PLUGIN_LIBS"),RTLD_NOW|RTLD_NOLOAD);CHECK(plugin);int (*retained)(void)=dlsym(plugin,"ap_test_retained_fd");CHECK(retained);CHECK(fcntl(retained(),F_GETFD)&FD_CLOEXEC);
 CHECK(c_close(alias)==0); // Wine's temporary view closes while the real handle lives.
 struct pollfd readable={.fd=game,.events=POLLIN};CHECK(poll(&readable,1,3000)==1);
 char bytes[64]={0};struct sockaddr_in from={0};struct iovec buffer={bytes,sizeof(bytes)};
 struct msghdr receive={.msg_name=&from,.msg_namelen=sizeof(from),.msg_iov=&buffer,.msg_iovlen=1};
 CHECK(c_recvmsg(game,&receive,MSG_PEEK)==5);CHECK(!memcmp(bytes,"hello",5));
 CHECK(from.sin_addr.s_addr==address.sin_addr.s_addr&&from.sin_port==address.sin_port);
 size_t page=(size_t)getpagesize();char *guard=mmap(NULL,page*2,PROT_READ|PROT_WRITE,MAP_ANON|MAP_PRIVATE,-1,0);CHECK(guard!=MAP_FAILED);CHECK(!mprotect(guard+page,page,PROT_NONE));
 struct msghdr tiny=receive;tiny.msg_name=guard+page-1;tiny.msg_namelen=1;
 CHECK(c_recvmsg(game,&tiny,MSG_PEEK)==5);CHECK(tiny.msg_namelen==sizeof(from));munmap(guard,page*2);
 receive.msg_namelen=sizeof(from);CHECK(c_recvmsg(game,&receive,0)==5);
 struct sockaddr_in peer;socklen_t peer_size=sizeof(peer);int result=c_peer(game,(struct sockaddr *)&peer,&peer_size);
 if(connected)CHECK(result==0&&peer.sin_port==address.sin_port&&peer.sin_addr.s_addr==address.sin_addr.s_addr);
 else CHECK(result==-1&&errno==ENOTCONN);
 struct sockaddr_in local;socklen_t local_size=sizeof(local);CHECK(c_local(game,(struct sockaddr *)&local,&local_size)==0);
 if(!connected)CHECK(local.sin_addr.s_addr==INADDR_ANY);
 pthread_join(worker,NULL);close(server);
 // Once selected, another destination cannot broaden the listener's scope.
 struct sockaddr_in changed=remote(32002);struct msghdr retarget=message;retarget.msg_name=&changed;retarget.msg_namelen=sizeof(changed);
 CHECK(c_sendmsg(game,&retarget,0)==-1&&errno==ECONNRESET);
 CHECK(control(2,NULL)==0);
 errno=0;CHECK(c_sendmsg(game,&message,0)==-1&&errno==ECONNRESET);
 CHECK(c_close(game)==0);
}
static void preconnected_local_socket(void) {
 struct ifaddrs *interfaces=NULL;CHECK(!getifaddrs(&interfaces));struct in_addr local={0};
 for(struct ifaddrs *p=interfaces;p;p=p->ifa_next) {
  if(!p->ifa_addr||p->ifa_addr->sa_family!=AF_INET||!(p->ifa_flags&IFF_UP)||(p->ifa_flags&IFF_LOOPBACK))continue;
  struct in_addr candidate=((struct sockaddr_in *)p->ifa_addr)->sin_addr;
  if((ntohl(candidate.s_addr)>>24)==127||(ntohl(candidate.s_addr)>>24)==169)continue;
  local=candidate;break;
 }
 freeifaddrs(interfaces);
 if(!local.s_addr){puts("Preconnected non-loopback test skipped: no local IPv4 interface");return;}
 int server=sock(),game=sock();CHECK(!fcntl(game,F_SETFL,fcntl(game,F_GETFL)|O_NONBLOCK));
 struct sockaddr_in address={.sin_len=sizeof(address),.sin_family=AF_INET,.sin_port=htons(32001),.sin_addr=local};
 CHECK(!bind(server,(struct sockaddr *)&address,sizeof(address)));
 // Connect while capture is stopped, as the real game does before Start.
 CHECK(!c_connect(game,(struct sockaddr *)&address,sizeof(address)));
 struct sockaddr_in original;socklen_t length=sizeof(original);CHECK(!getsockname(game,(struct sockaddr *)&original,&length));
 CHECK(original.sin_addr.s_addr==local.s_addr);
 CHECK(control(1,NULL)==0);
 struct echo echo={server,-(int)ntohs(original.sin_port)};pthread_t worker;CHECK(!pthread_create(&worker,NULL,echo_once,&echo));
 struct iovec outgoing={"hello",5};struct msghdr outgoing_message={.msg_iov=&outgoing,.msg_iovlen=1};
 CHECK(c_sendmsg(game,&outgoing_message,0)==5);
 char status[4096];CHECK(control_at(socket_path,4,NULL,status,sizeof(status))==0);CHECK(strstr(status,"\"relaying\":true"));
 CHECK(strstr(status,"\"summary\":\"0 Kibos received.\""));
 struct pollfd readable={.fd=game,.events=POLLIN};CHECK(poll(&readable,1,3000)==1);
 char data[16]={0};struct sockaddr_in from;struct iovec buffer={data,sizeof(data)};
 struct msghdr message={.msg_name=&from,.msg_namelen=sizeof(from),.msg_iov=&buffer,.msg_iovlen=1};
 CHECK(c_recvmsg(game,&message,0)==5);CHECK(!memcmp(data,"hello",5));
 CHECK(from.sin_addr.s_addr==local.s_addr&&from.sin_port==htons(32001));
 struct sockaddr_in visible;length=sizeof(visible);CHECK(!c_local(game,(struct sockaddr *)&visible,&length));
 CHECK(visible.sin_addr.s_addr==original.sin_addr.s_addr&&visible.sin_port==original.sin_port);
 pthread_join(worker,NULL);close(server);CHECK(!control(2,NULL));CHECK(!c_close(game));
 puts("Preconnected game UDP socket on a local interface relays correctly and preserves addressing");
}
int main(int argc,char **argv) {
 if(argc==3&&!strcmp(argv[1],"--unauthorized")){char out[1024];CHECK(control_at(argv[2],4,NULL,out,sizeof(out))==-1);return 0;}
 CHECK(argc>=4);
 void *image=dlopen(argv[1],RTLD_NOW|RTLD_GLOBAL);CHECK(image);
 #define LOAD(name,symbol) do{name=dlsym(image,symbol);CHECK(name);}while(0)
 LOAD(c_connect,"fixture_connect");LOAD(c_sendmsg,"fixture_sendmsg");LOAD(c_recvmsg,"fixture_recvmsg");LOAD(c_send,"fixture_send");LOAD(c_peer,"fixture_peer");LOAD(c_close,"fixture_close");LOAD(c_local,"fixture_local");
 setenv("NOTPROTON_PLUGIN_LIBS",argv[2],1);
 void *loader=dlopen(argv[3],RTLD_NOW|RTLD_LOCAL);CHECK(loader);int (*load)(void)=dlsym(loader,"__wine_unix_lib_init");CHECK(load&&load()==0);
 c_close(-1); // A Wine-shaped call lets the library verify the Windows image.
 audit_token_t token;mach_msg_type_number_t count=TASK_AUDIT_TOKEN_COUNT;CHECK(task_info(mach_task_self(),TASK_AUDIT_TOKEN,(task_info_t)&token,&count)==KERN_SUCCESS);
 char temp[PATH_MAX];CHECK(confstr(_CS_DARWIN_USER_TEMP_DIR,temp,sizeof(temp))>0);
 CHECK(snprintf(socket_path,sizeof(socket_path),"%sap-capture-%u/%d-%u.sock",temp,(unsigned)getuid(),getpid(),token.val[7])<(int)sizeof(socket_path));
 if(argc>4&&!strcmp(argv[4],"--bootstrap")) {
  CHECK(access(socket_path,F_OK)!=0); // No readable TEB yet: no controller or capture may arm.
  unsetenv("AP_FIXTURE_UNREADY");c_close(-1);
  char response[4096];CHECK(control_at(socket_path,4,NULL,response,sizeof(response))==0);
  CHECK(strstr(response,"\"enabled\":false"));
  puts("Uninitialized Wine thread stays inactive, then activates safely when ready");
  unlink(socket_path);return 0;
 }
 if(argc>4&&!strcmp(argv[4],"--automatic")) {
  CHECK(control(1,NULL)==0);
  char response[4096];CHECK(control_at(socket_path,4,NULL,response,sizeof(response))==0);
  CHECK(strstr(response,"\"appId\":424242"));
  CHECK(strstr(response,"\"enabled\":true"));CHECK(strstr(response,"\"relaying\":false"));
  unselected_traffic();roundtrip(0);
  CHECK(control(3,NULL)==1);
  puts("One-button Start discovers only the game UDP32001 connection; unrelated traffic remains direct");
  unlink(socket_path);return 0;
 }
 if(argc>4&&!strcmp(argv[4],"--preconnected")) {
  preconnected_local_socket();unlink(socket_path);return 0;
 }
 if(argc>4&&!strcmp(argv[4],"--serve")){printf("READY %d\n",getpid());fflush(stdout);getchar();unlink(socket_path);return 0;}
 if(argc>4&&!strcmp(argv[4],"--inert")){CHECK(access(socket_path,F_OK)!=0);puts("Wrong appId/prefix remains inert");return 0;}
 char response[4096];CHECK(control_at(socket_path,4,NULL,response,sizeof(response))==0);CHECK(strstr(response,"\"enabled\":false"));
 CHECK(control(1,"0.0.0.0")==1);CHECK(control(1,"127.0.0.1\n127.0.0.1")==1);
 CHECK(control(1,"127.0.0.1")==0);
 if(argc>4&&strcmp(argv[4],"--inert")) {
  pid_t child=fork();CHECK(child>=0);
  if(!child){execl(argv[4],argv[4],"--unauthorized",socket_path,(char *)0);_exit(99);}
  int status;CHECK(waitpid(child,&status,0)==child);CHECK(WIFEXITED(status)&&WEXITSTATUS(status)==0);
 }
 unselected_traffic();stop_with_unrelated_blocking_send();
 roundtrip(0);CHECK(control(1,"127.0.0.1")==0);roundtrip(1);
 CHECK(control(3,NULL)==1); // Closed session cannot export stale inventory.
 puts("dlopen rebinding, scatter/gather UDP, peer identity, MSG_PEEK, connected send, Stop and FD lifecycle passed");
 unlink(socket_path);return 0;
}
