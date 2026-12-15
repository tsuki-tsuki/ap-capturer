#ifndef AP_NP_API_H
#define AP_NP_API_H
// ABI declarations for NotProton plugin-host version 1. Implementations remain
// in NotProton; this library only consumes its documented in-process interface.
#include <mach-o/loader.h>
#include <stdint.h>
#include <stddef.h>
struct ap_np_api {
 unsigned version;
 void (*log)(const char *,const char *,...);
 int (*on_first_image)(const char *,const char *,void (*)(const struct mach_header_64 *,intptr_t,const char *));
 uintptr_t (*symbol)(const struct mach_header_64 *,intptr_t,const char *);
 const char *(*symbol_name)(const struct mach_header_64 *,intptr_t,uintptr_t);
 int (*count_pointers)(const struct mach_header_64 *,intptr_t,uintptr_t,uintptr_t **);
 int (*swap_pointer)(uintptr_t *,uintptr_t,uintptr_t);
 int (*bundle_short_version)(const char *,char *,size_t);
 int (*patch)(const char *,const char *);
 int (*redirect)(const struct mach_header_64 *,intptr_t,const char *,uintptr_t,uintptr_t *);
};
#endif
