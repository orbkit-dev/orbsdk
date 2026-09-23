// Copyright © 2026 Mikołaj Mikołajczyk
// SPDX-License-Identifier: MIT
#include "orbis_paths.h"

#include <orbis_log.h>

#include <orbis/libkernel.h>

#include <sys/stat.h>
#include <sys/time.h>   // ORB-82: utimes and struct timeval, what utimensat falls back on
#include <fcntl.h>
#include <time.h>
#include <unistd.h>

#include <cerrno>
#include <cstdarg>
#include <cstring>
#include <cstdint>


namespace {

bool s_rootDecided = false;
std::string s_rootOverride;

// ⚠ VALIDATED, NOT TRUSTED. This becomes a directory name under /data, so a field of garbage
// would create a directory of garbage - or, with a '/' in it, somewhere else entirely. A real
// title id is nine characters of A-Z0-9; anything else is treated as "the call did not answer".
bool titleIdLooksReal(const char* id) {
  size_t n = 0;
  for(; id[n]!='\0'; ++n) {
    if(n>=9)
      return false;
    const char c = id[n];
    if(!((c>='A'&&c<='Z') || (c>='a'&&c<='z') || (c>='0'&&c<='9')))
      return false;
    }
  return n>0;
  }

// The console's own answer to "which title am I".
//
// ⚠ TitleId IS A FIXED 10-BYTE FIELD AND IS NOT PROMISED TO BE TERMINATED, so it is copied bounded
// and terminated here rather than handed to a string function as it stands.
std::string titleIdRoot() {
  OrbisAppInfo  info = {};
  const int32_t rc   = sceKernelGetAppInfo(getpid(), &info);
  char          id[10] = {};
  std::memcpy(id, info.TitleId, sizeof(info.TitleId) - 1);

  if(rc!=0) {
    orbis_log("paths: sceKernelGetAppInfo returned 0x%08x - no title id, so the anchor cannot be "
            "named after this title",unsigned(rc));
    return std::string();
    }
  if(!titleIdLooksReal(id)) {
    orbis_log("paths: sceKernelGetAppInfo succeeded but the title id is not nine characters of "
            "A-Z0-9 - ignored rather than made into a directory name");
    return std::string();
    }
  orbis_log("paths: title id is '%s'",id);
  return std::string("/data/") + id + "/";
  }

}

extern "C" void orbis_set_anchor_root(const char* path) {
  if(path==nullptr || path[0]!='/') {
    orbis_log("paths: orbis_set_anchor_root('%s') ignored - the anchor must be an absolute path",
            path==nullptr ? "(null)" : path);
    return;
    }
  if(s_rootDecided) {
    // Not applied, and not silent. Whatever has already been anchored went somewhere else, so a
    // quiet late override would leave a process using two roots and no record of it.
    orbis_log("paths: orbis_set_anchor_root('%s') arrived AFTER the anchor was already decided as "
            "'%s' and is ignored. Call it before anything opens a file",path,
            orbis::anchorRoot().c_str());
    return;
    }
  s_rootOverride = path;
  if(s_rootOverride.back()!='/')
    s_rootOverride += '/';
  }

namespace orbis {

const std::string& anchorRoot() {
  static std::string root = [](){
    const char* how = "set by the application";
    std::string r   = s_rootOverride;
    if(r.empty()) {
      r   = titleIdRoot();
      how = "this title's id";
      }
    if(r.empty()) {
      // ⚠ NOT ANOTHER TITLE'S NAME. This used to be '/data/OpenGothic/' unconditionally, which
      // meant every other consumer of this overlay wrote into a directory belonging to a game it
      // has nothing to do with.
      r   = "/data/orbis-compat/";
      how = "the fallback - the application named no anchor and the title id was not available";
      }
    s_rootDecided = true;

    std::string dir = r.substr(0,r.size()-1);
    // 0777 rather than something tighter: this is a homebrew title's own directory on a dev
    // console and a umask nobody here controls decides the rest anyway.
    if(mkdir(dir.c_str(),0777)==0)
      orbis_log("paths: anchor '%s' created (%s)",r.c_str(),how);
    else if(errno==EEXIST)
      orbis_log("paths: anchor '%s' (%s)",r.c_str(),how);
    else
      // Not fatal and not silent. If this failed, every anchored path below will fail too and
      // the errno here is the one that explains all of them.
      orbis_log("paths: anchor '%s' (%s) could not be created, errno %d - every relative path will "
              "fail, and this is why",r.c_str(),how,errno);
    return r;
    }();
  return root;
  }

void anchorSayOnce(const char* original, const char* rewritten) {
  static bool said = false;
  if(said)
    return;
  said = true;
  orbis_log("paths: relative paths are anchored - '%s' -> '%s'. This process has NO working "
          "directory (getcwd = ENOSYS) and a relative open returns EINVAL, so without this "
          "nothing relative can be opened at all",original,rewritten);
  }

const char* anchorPath(const char* path, char* buf, size_t bufSize) {
  if(path==nullptr || path[0]=='/' || path[0]=='\0')
    return path;

  const std::string& root = anchorRoot();
  const size_t       n    = std::strlen(path);
  if(root.size()+n+1 > bufSize) {
    // Longer than the caller's buffer. Returned unchanged rather than truncated: an EINVAL
    // from an unanchored path is a failure that names itself, and a rewrite to a DIFFERENT
    // file is the kind of wrong answer this project refuses to produce quietly.
    orbis_log("paths: '%s' is too long to anchor into %zu B - passed through unchanged, so it "
            "will fail with EINVAL",path,bufSize);
    return path;
    }
  std::memcpy(buf,root.data(),root.size());
  std::memcpy(buf+root.size(),path,n+1);
  anchorSayOnce(path,buf);
  return buf;
  }

}

// ---------------------------------------------------------------- the open interposer
//
// The C library is statically linked and reaches the kernel through one path for a path-based
// open, so replacing that one name anchors every relative path a program can open -
//
//   Tempest RFile/WFile -> fopen -> open -> _open
//
// ⚠ AND IT IS -Wl,-u THAT PUTS THIS DEFINITION FIRST, NOT TRANSLATION-UNIT ORDER. The original
// argument was that a strong definition in a TU the linker takes first leaves nothing undefined for
// libc's open.lo to resolve, which was true when this lived in the program's own objects. It is an
// archive member now, so the forcing is -Wl,-u,open in orbis-exe.cfg and orbis-module.cfg
// (scripts/build-sysroot.sh's OVERRIDE list, decision-20), which puts the name in the undefined set
// before any archive is read and so extracts this member first. Either way this IS the program's
// open.
// ⚠ sceKernelOpen, NOT `_open`, AND THAT IS NOW FORCED. `_open` used to be a separate libkernel
// import and this function delegated to it, which kept the errno contract exact. It is a jump to
// `open` since ORB-59 — 23 members of FreeBSD's libc call the underscore spelling internally, fopen
// among them, so an anchored `open` that they did not go through left fopen failing with EINVAL on
// every relative path while stat on the same path succeeded (measured with sonic3air and OpenGothic,
// 2026-09-22). Delegating to `_open` from here would now be a jump back into this function.
//
// So the call goes to libkernel's SCE entry point, and the SCE status is decoded into errno by
// sceFailure below, exactly as unlink, rename and stat already do.
extern "C" int32_t sceKernelOpen(const char* path, int32_t flags, uint16_t mode);
static int sceFailure(int32_t rc);

extern "C" int open(const char* path, int flags, ...) {
  // The mode argument is read only when the flags say one was pushed - which is what musl did and
  // what FreeBSD's open() does too. Mirrored rather than always-read: va_arg on an argument the
  // caller did not pass is undefined.
  int  mode      = 0;
  bool wantsMode = (flags & O_CREAT)!=0;
#ifdef O_TMPFILE
  wantsMode = wantsMode || (flags & O_TMPFILE)==O_TMPFILE;
#endif
  if(wantsMode) {
    va_list ap;
    va_start(ap,flags);
    mode = va_arg(ap,int);
    va_end(ap);
    }

  char          buf[512] = {};
  const int32_t rc = sceKernelOpen(orbis::anchorPath(path,buf,sizeof(buf)),int32_t(flags),
                                   uint16_t(mode));
  if(rc<0)
    return sceFailure(rc);
  const int fd = int(rc);

#ifdef O_CLOEXEC
  // Set explicitly rather than left to the open call, because sceKernelOpen is not documented to
  // honour O_CLOEXEC and nothing here has measured whether it does. musl's open.lo did the same
  // fcntl after its syscall, so this is the behaviour the binary had before; it is cheap insurance
  // against being a subtly different open() from the one the program expects.
  if(fd>=0 && (flags & O_CLOEXEC)!=0)
    ::fcntl(fd,F_SETFD,FD_CLOEXEC);
#endif
  return fd;
  }

// ⚠ THE HAZARD THIS WAS WRITTEN AGAINST NO LONGER EXISTS. Under musl, `open64` was a weak alias
// inside open.lo, so leaving it undefined pulled that member in and its strong `open` collided with
// the one above. FreeBSD's libc defines no open64 at all (ORB-64), so nothing would be pulled. The
// alias is kept because -Wl,-u,open64 is still in the OVERRIDE list and because a port written
// against glibc's LFS names still calls it; both are cheap. ORB-19 decides whether either stays.
extern "C" int open64(const char* path, int flags, ...) __attribute__((alias("open")));

// ---------------------------------------------------------------- unlink and rename
//
// FOUND BY A FILE THAT SHOULD NOT HAVE EXISTED. probeSavePaths() creates a probe file, checks it
// and unlinks it - and `/data/OpenGothic/save_slot_probe.sav` was still there when the console's
// filesystem was listed over FTP. The create had been anchored and the unlink had not, so it was
// asked to delete a relative path and got EINVAL, silently, exactly as every relative call does
// on this platform.
//
// That is the whole argument for interposing these two as well: an anchor that covers only the
// calls somebody remembered leaves the rest failing invisibly, and here the evidence was a
// leftover file rather than a log line. A title that overwrites a save slot, deletes one, or
// writes to a temporary and renames it would each hit this.
//
// These delegate to sceKernelUnlink / sceKernelRename rather than to a `_unlink` import, because
// musl reaches those through a raw syscall and there is no lower symbol to hand off to. The SCE
// calls report 0x8002_0000 | errno instead of setting errno, so errno is decoded from that.
//
// ⚠ IT WAS EIO FOR EVERY FAILURE, AND THE ERRNO IS WHAT A CALLER BRANCHES ON. musl's remove()
// is unlink, then rmdir only if errno is EISDIR - so with EIO no directory could ever be removed,
// and libc++'s remove_all threw "I/O error" on an empty SaveData directory (Panda3DS formatting
// a save archive).
extern "C" int32_t sceKernelUnlink(const char*);
extern "C" int32_t sceKernelRename(const char* from, const char* to);
extern "C" int32_t sceKernelRmdir(const char*);

static int sceFailure(int32_t rc) {
  errno = (static_cast<uint32_t>(rc)>>16)==0x8002 ? (rc & 0xFFFF) : EIO;
  return -1;
  }

extern "C" int unlink(const char* path) {
  char        buf[512] = {};
  const int32_t rc = sceKernelUnlink(orbis::anchorPath(path,buf,sizeof(buf)));
  return rc!=0 ? sceFailure(rc) : 0;
  }

extern "C" int rename(const char* from, const char* to) {
  char        fbuf[512] = {};
  char        tbuf[512] = {};
  // Both ends anchored, and both from the same root: a rename with one relative and one absolute
  // end would cross filesystems on a platform where that is not a rename at all.
  const char* f = orbis::anchorPath(from,fbuf,sizeof(fbuf));
  const char* t = orbis::anchorPath(to,tbuf,sizeof(tbuf));
  const int32_t rc = sceKernelRename(f,t);
  return rc!=0 ? sceFailure(rc) : 0;
  }

// ⚠ DECIDED BY stat, NOT BY unlink's errno, AND THE ORIGINAL REASON IS SPENT. musl's remove() asked
// for EISDIR, which is Linux's answer to unlink(directory); this kernel answers EPERM, so even a
// correct errno never reached rmdir. FreeBSD's remove() does not make that mistake - it lstat()s
// first and calls rmdir or unlink accordingly (lib/libc/stdio/remove.c).
//
// What keeps this override load-bearing is the OTHER half, which the comment never said: `rmdir` is
// NOT interposed, so FreeBSD's remove() would hand it a relative path the kernel refuses (doc-6).
// Anchoring the rmdir leg is the job; being decided by stat is how, not why. ORB-19.
extern "C" int remove(const char* path) {
  struct stat st;
  if(stat(path,&st)!=0)
    return -1;
  if(!S_ISDIR(st.st_mode))
    return unlink(path);
  char          buf[512] = {};
  const int32_t rc       = sceKernelRmdir(orbis::anchorPath(path,buf,sizeof(buf)));
  return rc!=0 ? sceFailure(rc) : 0;
  }

// ---------------------------------------------------------------- stat and lstat
//
// Two separate defects, both measured with tests/g1-smoke on 2026-09-22 against FreeBSD's libc:
//
//   stat("relative/name")   EINVAL, like every relative path on this kernel — the same anchoring
//                           question the open interposer above answers
//   lstat("/data/file")     EPERM, from libkernel's own lstat export, on a path stat() answers for
//
// So both go through sceKernelStat, which writes the kernel's struct stat — the same layout the
// sysroot's headers describe since ORB-18, so nothing is translated here. lstat IS stat: this
// filesystem has no symbolic links to distinguish them, and the alternative is an lstat that fails.
// The predecessor's orbis_stat_paths.cpp did exactly this; it died with the musl libc, and these two
// come back here, where the anchoring already lives. ORB-58, ORB-19, doc-6.
extern "C" int32_t sceKernelStat(const char* path, struct stat* out);

extern "C" int stat(const char* path, struct stat* out) {
  if(path==nullptr || out==nullptr) { errno = EFAULT; return -1; }
  char          buf[512] = {};
  const int32_t rc = sceKernelStat(orbis::anchorPath(path,buf,sizeof(buf)),out);
  return rc!=0 ? sceFailure(rc) : 0;
  }

extern "C" int lstat(const char* path, struct stat* out) { return stat(path,out); }

// ------------------------------------------------- fchmodat and utimensat, restricted to AT_FDCWD
//
// ORB-82. libc++'s std::filesystem reaches four *at calls that this console cannot answer. Two of
// them, openat and unlinkat, are gone because scripts/build-runtimes.sh builds libc++ with
// -DREMOVE_ALL_USE_DIRECTORY_ITERATOR, which selects the remove_all that does not use them. These
// two remain, because libc++ selects them from macros a build line cannot unset: fchmodat from
// AT_SYMLINK_NOFOLLOW and AT_FDCWD, utimensat from UTIME_OMIT, and this sysroot defines all three.
// Both entries are `enosys` in runtime/libc/sys/syscalls.tab, so permissions() and
// last_write_time(p, t) fail by construction rather than because the console refused.
//
// ⚠ THE RESTRICTION IS WHAT MAKES THIS POSSIBLE, AND IT IS THE ONE ORB-67 REJECTED FOR fstatat.
// There is no working directory-fd primitive on this console: openat returns EPERM for a relative
// AND an absolute path through a real dirfd (measured 2026-09-23). So a general *at cannot be built.
// What makes these two different is that libc++ only ever passes AT_FDCWD to them
// (operations.cpp:766, time_utils.h:316), and POSIX says an absolute path ignores the descriptor
// entirely. So the honest implementation is: answer the cases that need no descriptor, and refuse
// the rest with ENOTSUP rather than pretending a dirfd was honoured.
//
// MEASURED 2026-09-23, and both work: tests/g1-smoke's `fs perms` set a file to 0400 and read the
// mode back with stat, and `fs time` set a timestamp 10^9 seconds from the epoch and read it back
// with a delta of 0 s (g1smoke-ORBS00007-fs82-2154-20260923). That was the open question, because
// openat is an export too and refuses every path — an export is not a working call on this console,
// and these two are. The paths are anchored here because these go to libkernel directly, and this
// kernel refuses a relative path (doc-6) — the same reason open, unlink and stat above anchor.

// Absolute paths need no descriptor; anything else does, and there is none.
static bool dirfdIsUsable(int fd, const char* path) {
  return fd == AT_FDCWD || (path != nullptr && path[0] == '/');
  }

extern "C" int fchmodat(int fd, const char* path, mode_t mode, int flag) {
  if(path == nullptr) { errno = EFAULT; return -1; }
  if(!dirfdIsUsable(fd,path)) { errno = ENOTSUP; return -1; }
  // AT_SYMLINK_NOFOLLOW would be lchmod, which is `enosys` too, so there is nothing to fall back
  // on. Refusing is the only answer that is not a lie: following the link would change the wrong
  // file's permissions and report success.
  if((flag & AT_SYMLINK_NOFOLLOW) != 0) { errno = ENOTSUP; return -1; }
  char buf[512] = {};
  return ::chmod(orbis::anchorPath(path,buf,sizeof(buf)),mode);
  }

extern "C" int utimensat(int fd, const char* path, const struct timespec times[2], int flag) {
  if(path == nullptr) { errno = EFAULT; return -1; }
  if(!dirfdIsUsable(fd,path)) { errno = ENOTSUP; return -1; }
  if((flag & AT_SYMLINK_NOFOLLOW) != 0) { errno = ENOTSUP; return -1; }  // lutimes is enosys
  char        buf[512] = {};
  const char* p        = orbis::anchorPath(path,buf,sizeof(buf));
  // times == nullptr means "both to now", which is exactly utimes(p, nullptr).
  if(times == nullptr)
    return ::utimes(p,nullptr);
  // UTIME_OMIT means "leave this one alone" and utimes has no way to say that, so the omitted half
  // is read back from the file and written again unchanged. UTIME_NOW is filled from the clock for
  // the same reason. If both are UTIME_NOW the stat is skipped.
  struct timespec ts[2] = {times[0], times[1]};
  const bool      needStat =
      ts[0].tv_nsec == UTIME_OMIT || ts[1].tv_nsec == UTIME_OMIT;
  const bool      needNow = ts[0].tv_nsec == UTIME_NOW || ts[1].tv_nsec == UTIME_NOW;
  if(needStat) {
    struct stat st;
    if(stat(p,&st) != 0)
      return -1;
    if(ts[0].tv_nsec == UTIME_OMIT) ts[0] = st.st_atim;
    if(ts[1].tv_nsec == UTIME_OMIT) ts[1] = st.st_mtim;
    }
  if(needNow) {
    struct timespec now = {};
    if(clock_gettime(CLOCK_REALTIME,&now) != 0)
      return -1;
    if(ts[0].tv_nsec == UTIME_NOW) ts[0] = now;
    if(ts[1].tv_nsec == UTIME_NOW) ts[1] = now;
    }
  // ⚠ NANOSECONDS ARE TRUNCATED TO MICROSECONDS, because that is utimes' resolution. A caller that
  // sets a timestamp and reads it back gets a value up to 999 ns earlier. libc++'s last_write_time
  // uses file_time_type, whose resolution is nanoseconds, so its own round-trip test would see
  // this; it is a property of the fallback, not a defect here, and ORB-5's st_atime finding says
  // this filesystem's timestamps are coarser than that anyway.
  struct timeval tv[2] = {
      {ts[0].tv_sec, static_cast<suseconds_t>(ts[0].tv_nsec / 1000)},
      {ts[1].tv_sec, static_cast<suseconds_t>(ts[1].tv_nsec / 1000)},
  };
  return ::utimes(p,tv);
  }
