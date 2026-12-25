#include <dlfcn.h>
#include <stdlib.h>
// Minimal late-load fixture for the same Unix-library entrypoint used by FEX.
int __wine_unix_lib_init(void) {
 const char *path=getenv("NOTPROTON_PLUGIN_LIBS");
 return path&&dlopen(path,RTLD_NOW|RTLD_LOCAL)?0:1;
}
