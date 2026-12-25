#ifndef AP_PLUGIN_POLICY_H
#define AP_PLUGIN_POLICY_H
#include "local_target.h"
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>
#include <arpa/inet.h>

static inline int ap_decimal(const char *text, uint64_t *value) {
    if (!text || !*text) return 0;
    uint64_t n=0;
    for (const unsigned char *p=(const unsigned char *)text;*p;p++) {
        if (*p<'0'||*p>'9'||n>(UINT64_MAX-(*p-'0'))/10) return 0;
        n=n*10+(*p-'0');
    }
    *value=n; return 1;
}
static inline const char *ap_effective_app(const char *compat,const char *steam,const char *game) {
    uint64_t a=0,b=0,g=0;int found=0;
    if(compat&&*compat){if(!ap_decimal(compat,&a))return NULL;if(a){if(a!=AP_APPID_ID)return NULL;found=1;}}
    if(steam&&*steam){if(!ap_decimal(steam,&b))return NULL;if(b){if(b!=AP_APPID_ID)return NULL;found=1;}}
    if(game&&*game){
        if(!ap_decimal(game,&g))return NULL;
        if(g!=AP_APPID_ID&&g!=((AP_APPID_ID<<32)|UINT64_C(0x02000000)))return NULL;
        found=1;
    }
    return found?AP_APPID:NULL;
}
static inline int ap_path_equal(const char *a,const char *b) {
    if (!a||!b) return 0;
    for (;*a&&*b;a++,b++) {
        unsigned char x=*a,y=*b;
        if(x=='/')x='\\'; if(y=='/')y='\\';
        if(x>='A'&&x<='Z')x+='a'-'A'; if(y>='A'&&y<='Z')y+='a'-'A';
        if(x!=y)return 0;
    }
    return !*a&&!*b;
}
static inline int ap_scope_ok(const char *app,const char *gameid,const char *prefix,const char *image) {
    uint64_t id=0,g=0;
    if (!ap_decimal(app,&id)||id!=AP_APPID_ID||!prefix||strcmp(prefix,AP_PREFIX)||!ap_path_equal(image,AP_GAME_IMAGE))return 0;
    if(gameid&&*gameid) {
        if(!ap_decimal(gameid,&g))return 0;
        if(g!=id&&g!=((id<<32)|UINT64_C(0x02000000)))return 0;
    }
    return 1;
}
static inline int ap_ipv4_ok(uint32_t network) {
    uint32_t n=ntohl(network); unsigned a=n>>24,b=(n>>16)&255;
#ifdef AP_CAPTURE_TESTING
    if(n==0x7f000001)return 1;
#endif
    return a!=0&&a!=127&&a<224&&!(a==169&&b==254);
}
#endif
