#include <sys/socket.h>
#include <sys/un.h>
#include <arpa/inet.h>
#include <stdio.h>
#include <stdlib.h>
#include <unistd.h>
#include <string.h>
int main(int argc,char **argv){if(argc!=3)return 2;int fd=socket(AF_UNIX,SOCK_STREAM,0);struct timeval t={.tv_sec=3};setsockopt(fd,SOL_SOCKET,SO_RCVTIMEO,&t,sizeof(t));struct sockaddr_un a={.sun_family=AF_UNIX};strlcpy(a.sun_path,argv[1],sizeof(a.sun_path));if(connect(fd,(void*)&a,sizeof(a)))return 3;unsigned h[2]={htonl(atoi(argv[2])),0};write(fd,h,8);if(read(fd,h,8)!=8)return 4;char b[4096]={0};int n=ntohl(h[1]);if(n>0&&n<4096)read(fd,b,n);printf("%u %s\n",ntohl(h[0]),b);return ntohl(h[0]);}
