#include "../policy.h"
#include <assert.h>
#include <stdio.h>
int main(void) {
    assert(ap_scope_ok(AP_APPID,NULL,AP_PREFIX,AP_GAME_IMAGE));
    assert(!ap_scope_ok("0",NULL,AP_PREFIX,AP_GAME_IMAGE));
    assert(!ap_scope_ok("424241",NULL,AP_PREFIX,AP_GAME_IMAGE));
    assert(!ap_scope_ok(AP_APPID,"1",AP_PREFIX,AP_GAME_IMAGE));
    assert(!ap_scope_ok(AP_APPID,NULL,"/other/pfx",AP_GAME_IMAGE));
    assert(!ap_scope_ok(AP_APPID,NULL,AP_PREFIX,"Z:\\other\\AzurPromiliaJP.exe"));
    assert(!ap_scope_ok(AP_APPID,NULL,AP_PREFIX,"Z:\\Games\\AzurPromiliaLauncher\\AZUPRO_JP_Gamelauncher.exe"));
    assert(!ap_scope_ok(NULL,NULL,AP_PREFIX,AP_GAME_IMAGE));
    assert(!ap_scope_ok("18446744073709551616",NULL,AP_PREFIX,AP_GAME_IMAGE));
    assert(ap_effective_app("0",NULL,"1822105549144064"));
    assert(ap_effective_app("0",AP_APPID,NULL));
    assert(!ap_effective_app("0",NULL,NULL));
    assert(!ap_effective_app("424241",AP_APPID,"1822105549144064"));
    assert(!ap_effective_app(AP_APPID,"1",NULL));
    assert(!ap_effective_app("invalid",AP_APPID,NULL));
    char encoded[32]; snprintf(encoded,sizeof(encoded),"%llu",(unsigned long long)((AP_APPID_ID<<32)|0x02000000));
    assert(ap_scope_ok(AP_APPID,encoded,AP_PREFIX,AP_GAME_IMAGE));
    assert(ap_ipv4_ok(inet_addr("192.0.2.9")));
    assert(!ap_ipv4_ok(inet_addr("127.0.0.1")));
    assert(!ap_ipv4_ok(inet_addr("0.0.0.0")));
    assert(!ap_ipv4_ok(inet_addr("224.0.0.1")));
    assert(!ap_ipv4_ok(inet_addr("169.254.1.2")));
    puts("Local appId, exact game/prefix and endpoint policy passed");
}
