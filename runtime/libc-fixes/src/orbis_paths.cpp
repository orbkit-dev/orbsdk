// Copyright © 2026 Mikołaj Mikołajczyk
// SPDX-License-Identifier: MIT
// The path functions. The kernel refuses a relative path and a change of the working directory, so the directory is kept
// here: chdir() sets it, getcwd() gives it, and the others put it in front of a relative path. They go to libkernel's sceKernel* functions, because the POSIX names
// are the ones defined here. doc-6.
#include "orbis_paths.h"

#include <orbis_log.h>
#include <orbis_system.h>

#include <fcntl.h>
#include <sys/stat.h>
#include <sys/time.h>
#include <time.h>
#include <unistd.h>

#include <atomic>
#include <cerrno>
#include <cstdarg>
#include <cstdint>
#include <cstdlib>
#include <cstring>
#include <string>

extern "C" {
int32_t sceKernelOpen(const char*, int32_t, uint16_t);
int32_t sceKernelUnlink(const char*);
int32_t sceKernelRename(const char*, const char*);
int32_t sceKernelMkdir(const char*, uint16_t);
int32_t sceKernelRmdir(const char*);
int32_t sceKernelStat(const char*, struct stat*);
int32_t sceKernelChmod(const char*, uint16_t);
int32_t sceKernelUtimes(const char*, const struct timeval*);
int32_t sceKernelTruncate(const char*, off_t);
}

namespace {

constexpr size_t MaxPath = 1024;

char              rootOverride[MaxPath] = {};
std::atomic<bool> rootDecided{false};

// Where chdir() went, with a slash at the end. Null before the first one. Never freed: another thread can be reading it.
std::atomic<const std::string*> working{nullptr};

// "/data/<title id>/", or nothing when the console gives no usable id. The id becomes a directory's name, so it must
// be letters and digits only.
std::string titleRoot() {
  SceKernelAppInfo info = {};
  if(sceKernelGetAppInfo(getpid(),&info)!=0)
    return {};
  const size_t n = strnlen(info.title_id,sizeof(info.title_id));
  if(n==0 || n>9)
    return {};
  for(size_t i=0; i<n; ++i) {
    const char c = info.title_id[i];
    if(!((c>='A' && c<='Z') || (c>='a' && c<='z') || (c>='0' && c<='9')))
      return {};
    }
  return "/data/"+std::string(info.title_id,n)+"/";
  }

std::string decideRoot() {
  rootDecided = true;
  std::string root = rootOverride;
  if(root.empty())
    root = titleRoot();
  if(root.empty())
    root = "/data/orbsdk/";
  if(sceKernelMkdir(root.substr(0,root.size()-1).c_str(),0777)==0)
    orbis_log("paths: created %s",root.c_str());
  orbis_log("paths: relative paths are under %s",root.c_str());
  return root;
  }

// `path` itself when it is absolute, else the same path under the root, in `buf`. Null, with errno, when it is too
// long. An empty path stays empty, and the kernel answers it.
__attribute__((noinline)) const char* anchorPath(const char* path, char (&buf)[MaxPath]) {
  if(path==nullptr) {
    errno = EFAULT;
    return nullptr;
    }
  if(path[0]=='/' || path[0]=='\0')
    return path;
  const std::string& root = orbis::anchorRoot();
  const size_t       n    = std::strlen(path);
  if(root.size()+n+1>sizeof(buf)) {
    errno = ENAMETOOLONG;
    return nullptr;
    }
  std::memcpy(buf,root.data(),root.size());
  std::memcpy(buf+root.size(),path,n+1);
  return buf;
  }

// The sceKernel* functions return 0x80020000 | errno.
int result(int32_t rc) {
  if(rc>=0)
    return rc;
  errno = (uint32_t(rc)>>16)==0x8002 ? (rc & 0xFFFF) : EIO;
  return -1;
  }

template<class F>
int onPath(const char* path, F call) {
  char        buf[MaxPath];
  const char* p = anchorPath(path,buf);
  return p!=nullptr ? result(call(p)) : -1;
  }

// The kernel has no function that takes a directory's descriptor, and no call that acts on a link itself.
bool atIsPossible(int fd, const char* path, int flag) {
  if((fd==AT_FDCWD || (path!=nullptr && path[0]=='/')) && (flag & AT_SYMLINK_NOFOLLOW)==0)
    return true;
  errno = ENOTSUP;
  return false;
  }

}

// Never destroyed: a destructor that runs at exit can still open a file.
const std::string& orbis::anchorRoot() {
  if(const std::string* w = working)
    return *w;
  static const std::string& root = *new std::string(decideRoot());
  return root;
  }

// The kernel looks at no "." or "..", so they are taken out here.
extern "C" int chdir(const char* path) {
  char        buf[MaxPath];
  const char* p = anchorPath(path,buf);
  if(p==nullptr)
    return -1;
  std::string at = p[0]!='\0' ? "/" : "";
  while(*p!='\0') {
    const size_t n = std::strcspn(p,"/");
    if(n==2 && p[0]=='.' && p[1]=='.') {
      if(at.size()>1)
        at.erase(at.rfind('/',at.size()-2)+1);
      }
    else if(n>0 && !(n==1 && p[0]=='.'))
      at.append(p,n) += '/';
    p += n+(p[n]=='/' ? 1 : 0);
    }
  struct stat st;
  if(stat((at.size()>1 ? at.substr(0,at.size()-1) : at).c_str(),&st)!=0)
    return -1;
  if(!S_ISDIR(st.st_mode)) {
    errno = ENOTDIR;
    return -1;
    }
  if(at.size()+1>MaxPath) {
    errno = ENAMETOOLONG;
    return -1;
    }
  rootDecided = true;
  const std::string* old = working;
  if(old==nullptr || *old!=at)
    working = new std::string(at);
  return 0;
  }

extern "C" char* getcwd(char* out, size_t size) {
  const std::string& root = orbis::anchorRoot();
  const size_t       n    = root.size()>1 ? root.size()-1 : 1;
  if(out!=nullptr && size<=n) {
    errno = size==0 ? EINVAL : ERANGE;
    return nullptr;
    }
  if(out==nullptr && (out = static_cast<char*>(std::malloc(size>n ? size : n+1)))==nullptr)
    return nullptr;
  std::memcpy(out,root.data(),n);
  out[n] = '\0';
  return out;
  }

extern "C" void orbis_set_anchor_root(const char* path) {
  const size_t n = path!=nullptr ? std::strlen(path) : 0;
  if(n==0 || path[0]!='/' || n+2>sizeof(rootOverride) || rootDecided) {
    orbis_log("paths: orbis_set_anchor_root(%s) is ignored: %s",path!=nullptr ? path : "null",
              rootDecided ? "a relative path was already used" : "not an absolute path, or too long");
    return;
    }
  std::memcpy(rootOverride,path,n+1);
  if(path[n-1]!='/')
    std::memcpy(rootOverride+n,"/",2);
  }

extern "C" int open(const char* path, int flags, ...) {
  int mode = 0;
  if((flags & O_CREAT)!=0) {
    va_list ap;
    va_start(ap,flags);
    mode = va_arg(ap,int);
    va_end(ap);
    }
  return onPath(path,[&](const char* p) { return sceKernelOpen(p,flags,uint16_t(mode)); });
  }

extern "C" int unlink(const char* path) { return onPath(path,sceKernelUnlink); }
extern "C" int rmdir (const char* path) { return onPath(path,sceKernelRmdir);  }

extern "C" int rename(const char* from, const char* to) {
  char        buf[MaxPath];
  const char* target = anchorPath(to,buf);
  if(target==nullptr)
    return -1;
  return onPath(from,[&](const char* p) { return sceKernelRename(p,target); });
  }

extern "C" int mkdir(const char* path, mode_t mode) {
  return onPath(path,[&](const char* p) { return sceKernelMkdir(p,mode); });
  }

extern "C" int chmod(const char* path, mode_t mode) {
  return onPath(path,[&](const char* p) { return sceKernelChmod(p,mode); });
  }

extern "C" int truncate(const char* path, off_t size) {
  return onPath(path,[&](const char* p) { return sceKernelTruncate(p,size); });
  }

extern "C" int utimes(const char* path, const struct timeval* times) {
  return onPath(path,[&](const char* p) { return sceKernelUtimes(p,times); });
  }

extern "C" int stat(const char* path, struct stat* out) {
  if(out==nullptr) {
    errno = EFAULT;
    return -1;
    }
  return onPath(path,[&](const char* p) { return sceKernelStat(p,out); });
  }

// libkernel's lstat answers EPERM, and there are no symbolic links.
extern "C" int lstat(const char* path, struct stat* out) { return stat(path,out); }

// libkernel has this function under this name only, so it is built from the others. Opening the file is what tells
// that it is on a read-only filesystem.
extern "C" int access(const char* path, int mode) {
  struct stat st;
  if(stat(path,&st)!=0)
    return -1;
  if((mode & W_OK)!=0 && S_ISREG(st.st_mode)) {
    const int fd = open(path,O_WRONLY);
    if(fd<0)
      return -1;
    close(fd);
    }
  if(((mode & R_OK)!=0 && (st.st_mode & 0444)==0) || ((mode & W_OK)!=0 && (st.st_mode & 0222)==0) ||
     ((mode & X_OK)!=0 && (st.st_mode & 0111)==0)) {
    errno = EACCES;
    return -1;
    }
  return 0;
  }

// std::filesystem's permissions() and last_write_time() call the next two, always with AT_FDCWD.
extern "C" int fchmodat(int fd, const char* path, mode_t mode, int flag) {
  return atIsPossible(fd,path,flag) ? chmod(path,mode) : -1;
  }

extern "C" int utimensat(int fd, const char* path, const struct timespec times[2], int flag) {
  if(!atIsPossible(fd,path,flag))
    return -1;
  if(times==nullptr)
    return utimes(path,nullptr);
  // utimes() can neither leave a time alone nor take "now", so both are filled in. Nanoseconds are lost.
  struct timespec ts[2] = {times[0],times[1]};
  struct stat     st    = {};
  if((ts[0].tv_nsec==UTIME_OMIT || ts[1].tv_nsec==UTIME_OMIT) && stat(path,&st)!=0)
    return -1;
  const struct timespec old[2] = {st.st_atim,st.st_mtim};
  struct timeval        tv[2];
  for(int i=0; i<2; ++i) {
    if(ts[i].tv_nsec==UTIME_OMIT)
      ts[i] = old[i];
    else if(ts[i].tv_nsec==UTIME_NOW)
      clock_gettime(CLOCK_REALTIME,&ts[i]);
    tv[i] = {ts[i].tv_sec,suseconds_t(ts[i].tv_nsec/1000)};
    }
  return utimes(path,tv);
  }
