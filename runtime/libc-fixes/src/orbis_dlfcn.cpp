// Copyright (c) 2026 Mikołaj Mikołajczyk
// SPDX-License-Identifier: MIT
//
// dlopen and its family over the console's module functions. libkernel's dlopen refuses a title. doc-15.
#include "orbis_paths.h"

#include <dlfcn.h>

#include <cstdarg>
#include <cstddef>
#include <cstdint>
#include <cstdio>
#include <cstring>
#include <mutex>
#include <string>

extern "C" {
int32_t sceKernelLoadStartModule(const char*, size_t, const void*, uint32_t, const void*, int32_t*);
int32_t sceKernelStopUnloadModule(int32_t, size_t, const void*, uint32_t, const void*, int32_t*);
int32_t sceKernelDlsym(int32_t, const char*, void**);
int32_t sceKernelGetModuleList(int32_t*, size_t, size_t*);
int32_t sceKernelGetModuleInfo(int32_t, void*);
}

namespace {

struct Module {
  std::string path;
  int32_t     id   = 0;
  unsigned    uses = 0;
  Module*     next = nullptr;
};

struct Segment {
  uintptr_t address;
  uint32_t  size;
  int32_t   protection;
};

struct ModuleInfo {
  size_t   size;
  char     name[256];
  Segment  segments[4];
  uint32_t count;
  uint8_t  fingerprint[20];
};
static_assert(sizeof(ModuleInfo)==0x160);

constexpr size_t MaxModules = 256;

Module  program{"/app0/eboot.bin"};   // the console gives the program the id 0
Module* opened = nullptr;
char    message[512];
bool    failed = false;

// A module's constructor can open another module.
std::recursive_mutex& lock() {
  static std::recursive_mutex& m = *new std::recursive_mutex;
  return m;
  }

__attribute__((format(printf,1,2))) std::nullptr_t fail(const char* format, ...) {
  va_list ap;
  va_start(ap,format);
  vsnprintf(message,sizeof(message),format,ap);
  va_end(ap);
  failed = true;
  return nullptr;
  }

Module* find(void* handle) {
  if(handle==&program)
    return &program;
  for(Module* m=opened; m!=nullptr; m=m->next)
    if(m==handle)
      return m;
  return nullptr;
  }

size_t loaded(int32_t (&ids)[MaxModules]) {
  size_t n = 0;
  return sceKernelGetModuleList(ids,MaxModules,&n)==0 ? n : 0;
  }

}

extern "C" void* dlopen(const char* path, int mode) {
  const std::lock_guard<std::recursive_mutex> guard(lock());
  if(path==nullptr)
    return &program;
  const std::string full = path[0]=='/' ? path : orbis::anchorRoot()+path;
  for(Module* m=opened; m!=nullptr; m=m->next)
    if(m->path==full) {
      ++m->uses;
      return m;
      }
  if((mode & RTLD_NOLOAD)!=0)
    return fail("%s: not loaded",full.c_str());
  const int32_t id = sceKernelLoadStartModule(full.c_str(),0,nullptr,0,nullptr,nullptr);
  if(id<0)
    return fail("%s: the console does not load it, error 0x%08x",full.c_str(),uint32_t(id));
  return opened = new Module{full,id,1,opened};
  }

extern "C" int dlclose(void* handle) {
  const std::lock_guard<std::recursive_mutex> guard(lock());
  Module* m = find(handle);
  if(m==nullptr) {
    fail("dlclose: not a handle of dlopen");
    return -1;
    }
  if(m==&program || --m->uses>0)
    return 0;
  for(Module** at=&opened; *at!=nullptr; at=&(*at)->next)
    if(*at==m) {
      *at = m->next;
      break;
      }
  int32_t       result = 0;
  const int32_t rc     = sceKernelStopUnloadModule(m->id,0,nullptr,0,nullptr,&result);
  if(rc<0)
    fail("%s: the console does not unload it, error 0x%08x",m->path.c_str(),uint32_t(rc));
  delete m;
  return rc<0 ? -1 : 0;
  }

extern "C" void* dlsym(void* __restrict handle, const char* __restrict name) {
  const std::lock_guard<std::recursive_mutex> guard(lock());
  void* address = nullptr;
  if(handle==nullptr || handle==RTLD_DEFAULT) {
    int32_t      ids[MaxModules];
    const size_t n = loaded(ids);
    for(size_t i=0; i<n; ++i)
      if(sceKernelDlsym(ids[i],name,&address)==0 && address!=nullptr)
        return address;
    return fail("%s: no module exports it",name);
    }
  if(handle==RTLD_NEXT || handle==RTLD_SELF)
    return fail("%s: RTLD_NEXT and RTLD_SELF are not supported",name);
  const Module* m = find(handle);
  if(m==nullptr)
    return fail("%s: not a handle of dlopen",name);
  if(sceKernelDlsym(m->id,name,&address)!=0 || address==nullptr)
    return fail("%s: %s does not export it",name,m->path.c_str());
  return address;
  }

extern "C" char* dlerror(void) {
  const std::lock_guard<std::recursive_mutex> guard(lock());
  char* result = failed ? message : nullptr;
  failed = false;
  return result;
  }

// The module of an address. The console keeps no names of a program's own functions, so there is never a symbol.
extern "C" int dladdr(const void* __restrict address, Dl_info* __restrict info) {
  static char  name[256];
  const std::lock_guard<std::recursive_mutex> guard(lock());
  int32_t      ids[MaxModules];
  const size_t n = loaded(ids);
  for(size_t i=0; i<n; ++i) {
    ModuleInfo module = {};
    module.size = sizeof(module);
    if(sceKernelGetModuleInfo(ids[i],&module)!=0)
      continue;
    for(uint32_t s=0; s<module.count && s<4; ++s) {
      if(uintptr_t(address)-module.segments[s].address>=module.segments[s].size)
        continue;
      *info = {};
      info->dli_fbase = reinterpret_cast<void*>(module.segments[0].address);
      if(ids[i]==program.id) {
        info->dli_fname = program.path.c_str();
        return 1;
        }
      for(const Module* m=opened; m!=nullptr; m=m->next)
        if(m->id==ids[i]) {
          info->dli_fname = m->path.c_str();
          return 1;
          }
      strlcpy(name,module.name,sizeof(name));
      info->dli_fname = name;
      return 1;
      }
    }
  return 0;
  }
