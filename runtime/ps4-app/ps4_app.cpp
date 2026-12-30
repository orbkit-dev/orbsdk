#include "ps4_app.h"

#include <orbis_log.h>

// Defined below, beside the rest of the logging; declared here because ps4_app_init registers it.
static void ps4_vlog(const char* fmt, va_list ap);
static void ps4_vlog_fatal(const char* fmt, va_list ap);

#include <orbis/libkernel.h>
#include <orbis_env.h>

#include <fcntl.h>
#include <unistd.h>

#include <cstdarg>
#include <cstdio>
#include <cstring>

namespace {

const char* s_app = "ps4";

// ---------------------------------------------------------------- the run config
//
// See ps4_app.h. One optional file, read once, no runtime detection of anything.
// The path is /app0 because that is the only directory a title can count on: on the
// console it is the installed package root, and unemups4 union-mounts the loaded
// executable's own directory there (app/unemups4/src/main.rs, "Also union-mount the
// loaded title's own directory onto /app0"), so the harness only has to drop the
// file next to the ELF it is about to launch.
const char* const RunCfgPath = "/app0/ps4-run.cfg";

int s_autoexit  = 0;
int s_frameKlog = 0;
// What the read actually found, so ps4_app_init can say it on both channels once
// the log file is open. A capture-sized buffer would be pointless: this is a handful
// of key=value lines.
char s_runCfgNote[128] = "run-cfg: not read yet";

// Trailing spaces, CR and any inline comment removed; the result is compared whole.
void trim(char* s) {
  char* hash = s;
  while(*hash!='\0' && *hash!='#')
    ++hash;
  *hash = '\0';
  size_t n = strlen(s);
  while(n>0 && (s[n-1]==' ' || s[n-1]=='\t' || s[n-1]=='\r'))
    --n;
  s[n] = '\0';
  }

// key=value against one line, tolerant of leading blanks and of a value that is
// "1"/"0". Anything else leaves the option alone - a config this file cannot read is
// not a reason to change what the title does.
void applyOption(char* line) {
  while(*line==' ' || *line=='\t')
    ++line;
  trim(line);
  if(line[0]=='\0')
    return;
  char* eq = strchr(line,'=');
  if(eq==nullptr)
    return;
  *eq = '\0';
  const char* key = line;
  const char* val = eq+1;
  const int   on  = (strcmp(val,"1")==0);
  if(strcmp(key,"autoexit")==0)
    s_autoexit = on;
  else if(strcmp(key,"frame-klog")==0)
    s_frameKlog = on;
  }

// O_RDONLY. <fcntl.h> is not part of the orbis/ headers this file already includes
// and the value is fixed by the ABI, so it is spelled out rather than dragged in.
const int OpenReadOnly = 0;

void readRunConfig() {
  const int32_t fd = sceKernelOpen(RunCfgPath,OpenReadOnly,0);
  if(fd<0) {
    // The ordinary case on a console: a .pkg contains eboot.bin, param.sfo, the two
    // PRXs and whatever EXTRA_FILES asked for, and nothing puts this file there.
    snprintf(s_runCfgNote,sizeof(s_runCfgNote),
             "run-cfg: no %s (0x%08x) - console defaults, autoexit=0 frame-klog=0",
             RunCfgPath,int(fd));
    return;
    }

  char         buf[512] = {};
  const size_t got      = sceKernelRead(fd,buf,sizeof(buf)-1);
  sceKernelClose(fd);
  // sceKernelRead returns a size_t; a negative errno arrives as a huge value, and a
  // huge value is not a config file either way.
  const size_t len = (got<sizeof(buf)) ? got : 0u;
  buf[len] = '\0';

  char* p = buf;
  while(*p!='\0') {
    char* nl = strchr(p,'\n');
    if(nl!=nullptr)
      *nl = '\0';
    applyOption(p);
    if(nl==nullptr)
      break;
    p = nl+1;
    }

  snprintf(s_runCfgNote,sizeof(s_runCfgNote),
           "run-cfg: %s read (%zu B) - autoexit=%d frame-klog=%d",
           RunCfgPath,len,s_autoexit,s_frameKlog);
  }

// ---------------------------------------------------------------- the file sink
//
// ⚠ THE PATH IS NOT A PRODUCT NAME, for the reason src/orbis_abort_report.c gives about
// /data/orbis-abort.log next door: this file is shared by every title that links it, and a name
// baked in here belongs to whichever title was written first. (The deleted netlog defaulted its
// socket name to NETLOG_TAG "tempest", which is exactly that mistake.) So the default is built from
// the `app` name ps4_app_init() was handed - /data/orbis-retroarch.log, /data/orbis-opengothic.log -
// and a title that wants somewhere else sets ORBIS_APP_LOG in /data/orbis-env.txt, read through
// orbis_env_get so it works on a console with no rebuild.
//
// ⚠ AND IT IS A BOUND FILE, BECAUSE ONE WRITE PER LINE ONTO A CONSOLE'S HDD WITH NO CAP FILLS
// /data. Two numbers, both here rather than implied:
//
//   PS4_LOG_CAP_BYTES  8 MiB   one file
//   one rotation       x.log -> x.log.1, so at most 16 MiB per title, ever
//
// 8 MiB is roughly 100k lines at the ~80 bytes an [INFO] line of this port measures; the 2026-08-30
// klog capture was 14252 lines for a 137 s run, so one file holds about ten runs of an ordinary
// session and a core would have to be pathological to rotate twice in one.
//
// ONE ROTATION RATHER THAN TRUNCATE-WHEN-FULL because the two things a reader wants are at opposite
// ends: the boot banner and the run-cfg note are in the first kilobyte, the crash is in the last,
// and a cap that discarded either end would discard the half that run was captured for.
//
// The file is TRUNCATED at ps4_app_init, not appended to - the same argument RetroArch's
// frontend_orbis_capture_stderr makes for /data/retroarch-stderr.log: this answers "what did the
// thing that just died say", and a file that grows across boots answers it worse. (The dying-process
// report in src/orbis_abort_report.c appends, and that is not an inconsistency: a core can abort
// twice in one run and the first message usually explains the second.)
const unsigned PS4_LOG_CAP_BYTES = 8u*1024u*1024u;

// ⚠ `_open` AND NOT `open`, WHICH IS THE WHOLE REASON THIS IS THREE FUNCTIONS AND NOT fopen.
// src/orbis_paths.cpp interposes open() to anchor relative paths, and that interposer CALLS
// orbis_log() - so a sink reaching it could be re-entered from inside itself. `_open` is the
// libkernel import the interposer delegates to, so it is the same descriptor with none of the
// cycle, and it takes the flag values the sysroot's <fcntl.h> spells (which is what orbis_paths.cpp
// already hands it, and what RetroArch's frontend_orbis_capture_stderr opened a /data file with on
// hardware; they were the SDK's musl values when this was written, and FreeBSD's agree on the
// bits used here). write() is the C library's and is interposed by nobody. Rotation uses
// sceKernelRename directly:
// rename() is interposed too, and both ends here are absolute anyway.
extern "C" int     _open(const char* path, int flags, int mode);
extern "C" int32_t sceKernelRename(const char* from, const char* to);

char     s_logPath[256];
char     s_logPath1[260];
int      s_logFd    = -1;
// ⚠ NOT SYNCHRONISED, AND NEITHER WAS THE DATAGRAM COUNT THAT WAS NOT KEPT. ps4_log() is reached
// from any thread the overlay's interposers run on, and nothing here takes a lock; the worst a race
// can do is rotate once more than necessary or once a few kilobytes late, which is a bound being
// approximate rather than a log being wrong. A lock per log line is a cost every line pays for an
// event that happens twice a run at most.
unsigned s_logBytes = 0;

// O_TRUNC unconditionally: every caller wants a fresh file, and an append arm nothing reaches would
// be a second behaviour nobody has ever run.
int openLogFile(const char* path) {
  return _open(path,O_WRONLY|O_CREAT|O_TRUNC,0666);
  }

// The line is already formatted and newline-terminated by tagLine/formatLine.
void fileLine(const char* line) {
  if(s_logFd<0)
    return;

  size_t n = strlen(line);
  if(n==0)
    return;

  // Rotate BEFORE the write that would cross the cap, so a line is never split across the two files.
  //
  // ⚠ THE OLD DESCRIPTOR IS NOT CLOSED UNTIL THE NEW FILE IS OPEN, AND THAT ORDER IS THE WHOLE
  // POINT. Closing first and reopening after leaves s_logFd at -1 when the open fails - /data full,
  // or the rename refused - and fileReady() then returns 0, which makes klogWanted() true for every
  // line after it. A sink that quietly fails over to klog costs 8.3-14.9 ms of blocked calling
  // thread per line, measured on the 2026-08-30 captures, in a render loop whose whole frame is
  // 16.7 ms. That is the cost this file exists to avoid, arriving exactly when the disk is already
  // in trouble. Keeping the old descriptor means a log slightly over its cap, which is the outcome
  // the comment here promised before the code did.
  if(s_logBytes+n > PS4_LOG_CAP_BYTES) {
    sceKernelRename(s_logPath,s_logPath1);
    const int next = openLogFile(s_logPath);
    if(next>=0) {
      ::close(s_logFd);
      s_logFd    = next;
      s_logBytes = 0;
      }
    // else: keep writing to the descriptor we already hold. The rename may have moved the file out
    // from under it, in which case the writes land in what is now the .log.1 inode - still readable,
    // still this run's output, and still not klog.
    }

  // ⚠ COUNT WHAT WAS WRITTEN, NOT WHAT WAS OFFERED. On a full /data every write fails and returns
  // -1; advancing the counter anyway walks s_logBytes up to the cap on bytes that were never stored,
  // and the rotation above then overwrites .log.1 - the only surviving copy - with an empty file.
  // A short write is not an error either: the remainder is dropped, which loses the tail of one line
  // rather than pretending it was stored.
  const ssize_t wrote = ::write(s_logFd,line,n);
  if(wrote>0)
    s_logBytes += unsigned(wrote);
  }

int fileReady(void) {
  return s_logFd>=0;
  }

// ---------------------------------------------------------------- klog is a FALLBACK now
//
// MEASURED on the console, fourteen 512-line samples across a 137 s run: `sceKernelDebugOutText`
// costs 8.3-14.9 ms PER LINE and `sceNetSendto` costs 13-22 microseconds. Three orders of magnitude.
// The independent control is the log's own timestamps - 5591 inter-line gaps, median 8.0 ms, summing
// to 50.2 s of the 136.8 s run: 37% of a run was inside that one syscall.
//
// So the two channels are no longer both written. The one question that decides it is whether
// ANYTHING ELSE is carrying the line:
//
//   * the log file could not be opened - nothing else is. klog is the only evidence the title is
//     alive and it is worth any price, which is the reason it was here first (see ps4_app_init
//     below). This arm used to read "netlog is down"; a file on /data fails far less often than a
//     link to a dev host did, which is most of why the transport changed.
//   * the host asked for it - the EMULATOR leg. `frame-klog=1` in /app0/ps4-run.cfg says exactly
//     this, is written by the harness on that leg only, and is absent on every console launch.
//     Under emulation there is no console to pull a file off afterwards, so klog is the only
//     channel the harness can read while the run happens.
//
// ONE FUNCTION AND NOT A PER-CALLER FLAG, deliberately: conventions.md's rule is that a knob every
// deliberate target has to set is a knob some target will forget, and the one that forgets is the one
// that breaks. Nothing outside this file decides this.
// ⚠ THE DEFAULT CHANNEL IS klog AGAIN SINCE 2026-09-20 EVENING, AND THE FILE IS THE OPTION.
//
// The file became the primary channel that morning and the same day's debugging showed what that
// costs in practice: part of a run's output reaches klog whatever this file decides - the SDK's own
// messages, Mesa's, the crash reporter's - so a console session was being read in two places, and
// the file held the smaller half. A log split across two channels is worse than either channel
// alone, because the line that explains the failure is reliably in the one you are not reading.
//
// So: ORBIS_LOG_CHANNEL in /data/orbis-env.txt, read once, no rebuild to change it.
//
//   klog   (default)  bounded lines go to the debug channel, where everything else already is
//   file              bounded lines go to /data/orbis-<app>.log only
//   both              both, for a run somebody wants to keep and watch at the same time
//
// ⚠ AND THE PER-FRAME PATH IS NOT PART OF THIS CHOICE. sceKernelDebugOutText costs 8.3-14.9 ms of
// blocked calling thread per line, measured over fourteen 512-line samples, against a 16.7 ms frame;
// the log's own timestamps put 50.2 s of a 136.8 s run inside that syscall. A per-frame line on klog
// is a lost frame, every frame. ps4_log_frame() therefore reaches klog only when the harness asked
// for it (`frame-klog=1`, the emulator leg) or when the file could not be opened at all. Setting
// this knob to `klog` does not change that, which is the whole reason the two are separate
// functions.
enum LogChannel { ChKlog = 0, ChFile = 1, ChBoth = 2 };
static LogChannel s_channel = ChKlog;

static void readLogChannel() {
  const char* v = orbis_env_get("ORBIS_LOG_CHANNEL");
  if(v==nullptr || *v=='\0')
    return;
  if(strcmp(v,"file")==0)
    s_channel = ChFile;
  else if(strcmp(v,"both")==0)
    s_channel = ChBoth;
  else
    s_channel = ChKlog;
  }

// For the BOUNDED lines only - ps4_log() and ps4_log_line(). Never consulted by ps4_log_frame().
bool klogWanted() {
  return s_channel!=ChFile || fileReady()==0;
  }

// The file half of the same choice. A run that asked for klog alone still gets the file when klog
// is the thing that failed - there is no arm here for "neither", because a line nobody can read is
// the one outcome no setting should be able to ask for.
static bool fileWanted() {
  return s_channel!=ChKlog || fileReady()==0;
  }

// ⚠ PER-FRAME, AND DELIBERATELY NOT klogWanted(). See the note above: the knob cannot put a
// per-frame line on klog, only the harness can, and only on the leg that has no file to fetch.
static bool frameKlogWanted() {
  return s_frameKlog || fileReady()==0;
  }

void formatLine(char* buf, size_t sz, const char* fmt, va_list ap) {
  const int n = vsnprintf(buf,sz-2,fmt,ap);
  size_t len = (n<0) ? 0u : size_t(n);
  if(len>sz-3)   // vsnprintf cut it: sz-3 characters and a zero
    len = sz-3;
  if(len==0 || buf[len-1]!='\n') {
    buf[len] = '\n';
    ++len;
    }
  buf[len] = '\0';
  }

void tagLine(char* buf, size_t sz, const char* fmt, va_list ap) {
  const int head = snprintf(buf,sz,"[%s] ",s_app);
  const size_t off = (head<0 || size_t(head)>=sz-2) ? 0u : size_t(head);
  formatLine(buf+off,sz-off,fmt,ap);
  }

}

int ps4_run_autoexit(void) {
  return s_autoexit;
  }

int ps4_run_frame_klog(void) {
  return s_frameKlog;
  }

void ps4_app_init(const char* app, const char* stamp) {
  // Before anything else can have something to report: orbis-compat's corrections are no-ops until
  // a logger is registered, and they run beneath everything here.
  orbis_set_log(ps4_vlog);

  // The second channel and the policy that follows it. orbis-compat carries the crash handlers now
  // (it is what supplies backtrace(3)), but it deliberately does not decide what a dying process
  // should do - on this console that choice is visible to the user, because returning from main()
  // is reported as CE-34878-0 and reads exactly like a crash.
  orbis_set_log_fatal(ps4_vlog_fatal);
  orbis_set_fatal_action(ps4_idle_forever);

  s_app = app;

  char buf[256] = {};
  snprintf(buf,sizeof(buf),"[%s] alive - main() entered, built %s\n",app,stamp);

  // klog first and unconditionally: if sceNet never comes up this is the only
  // evidence that the title reached main() at all.
  sceKernelDebugOutText(0,buf);

  // Before the file is opened, because frame-klog decides which channel the per-frame lines take
  // and a title that read its config late would have logged the first frames the other way. Both
  // channels then get to say what was found - the answer is the only thing that now differs between
  // the two legs of the harness, so it is not allowed to be implicit.
  readRunConfig();
  readLogChannel();

  // ⚠ orbis_env_get, NOT getenv: setenv() in this image is invisible to every .prx it loads, so
  // the file on /data is the only channel an operator has - src/orbis_env.cpp carries the
  // measurement. Read here rather than cached anywhere, because this runs once per process.
  const char* want = orbis_env_get("ORBIS_APP_LOG");
  if(want!=nullptr && *want!='\0')
    snprintf(s_logPath,sizeof(s_logPath),"%s",want);
  else
    snprintf(s_logPath,sizeof(s_logPath),"/data/orbis-%s.log",app);
  snprintf(s_logPath1,sizeof(s_logPath1),"%s.1",s_logPath);

  s_logFd    = openLogFile(s_logPath);
  s_logBytes = 0;

  fileLine(buf);
  // Said on both channels, once, because a run whose log cannot be found afterwards is a run that
  // did not happen. The cap is named here rather than only in a comment: an operator looking at a
  // file that stops mid-run needs to know whether it was rotated or the title died.
  if(s_logFd>=0)
    ps4_log("log: channel=%s, file %s (cap %u KiB, one rotation to %s)",
            s_channel==ChKlog ? "klog" : (s_channel==ChFile ? "file" : "both"),
            s_logPath,PS4_LOG_CAP_BYTES/1024u,s_logPath1);
  else
    ps4_log("log: could not open %s - klog is the only channel this run",s_logPath);
  ps4_log("%s",s_runCfgNote);
  }

void ps4_app_set_tag(const char* app) {
  if(app!=nullptr)
    s_app = app;
  }

// ⚠ SPLIT SO orbis-compat CAN BORROW IT. The overlay's interposers - stat(), operator new, the mmap
// translation - used to call ps4_log directly, which tied files that are corrections to THIS SDK to
// an engine header, and made them impossible to move into the overlay where they belong. The overlay
// declares a hook instead (orbis_log.h) and this is what gets registered into it, in ps4_app_init.
static void ps4_vlog(const char* fmt, va_list ap) {
  char buf[512] = {};
  tagLine(buf,sizeof(buf),fmt,ap);

  // The file first: a write to /data cannot stall a render loop the way an undrained debug buffer
  // can, and it is now usually the ONLY write - see klogWanted(). These are 279 of the 5667 lines an
  // OpenGothic run emits, so this call site is 5% of the saving and the same one-line policy;
  // leaving it unguarded is how the expensive path stayed hidden for three sessions.
  if(fileWanted())
    fileLine(buf);
  if(klogWanted())
    sceKernelDebugOutText(0,buf);
  }

void ps4_log(const char* fmt, ...) {
  va_list ap;
  va_start(ap,fmt);
  ps4_vlog(fmt,ap);
  va_end(ap);
  }

void ps4_log_frame(const char* fmt, ...) {
  char    buf[512] = {};
  va_list ap;
  va_start(ap,fmt);
  tagLine(buf,sizeof(buf),fmt,ap);
  va_end(ap);

  fileLine(buf);
  if(frameKlogWanted()) {
    // The host asked for it, or nothing else is carrying the line: an emulator run is read while it
    // happens and has no console to fetch a file from afterwards, so klog is the only channel the
    // harness reads there, and an emulated klog has none of the back-pressure that bans this call
    // from a console render loop. `s_frameKlog` used to be read here directly; klogWanted() adds the
    // no-file arm, which this call site wanted all along - a per-frame line with nothing carrying it
    // went nowhere at all.
    sceKernelDebugOutText(0,buf);
    }
  }

// A PRE-FORMATTED LINE, tag and newline already applied by the caller, and it owns the klog decision
// for those lines too - so the policy lives in the one file that read the run config, not at each
// call site.
//
// ⚠ RENAMED FROM ps4_log_net_line ON 2026-09-20, and only because the old name had become a lie
// in two directions at once: there is no `net` any more, and even before that it wrote klog as well.
// Renaming a declared API is normally not on, so this was checked rather than assumed - a grep of
// every repository in orbis-ports found the declaration and this definition and no third hit, so
// nothing named it.
//
// ⚠ ITS ORIGINAL CONSUMER IS GONE. This was written for the GNM backend's log sink, which produced
// 5388 of the 5667 lines an OpenGothic run emitted - 95% of the log, and 95% of the 37% of wall time
// klog was costing. That backend is not on this branch. Nothing calls this today; it is kept because
// any backend with its own log stream wants exactly this shape.
void ps4_log_line(const char* line) {
  if(fileWanted())
    fileLine(line);
  if(klogWanted())
    sceKernelDebugOutText(0,line);
  }

// klog FIRST and unconditionally - see ps4_app.h for why the order is the whole point.
//
// Split into a va_list form so orbis-compat can be handed the same channel: its crash handlers call
// orbis_log_fatal, and this is what that has to reach on this console.
static void ps4_vlog_fatal(const char* fmt, va_list ap) {
  char buf[512] = {};
  tagLine(buf,sizeof(buf),fmt,ap);

  sceKernelDebugOutText(0,buf);
  fileLine(buf);
  }

void ps4_log_fatal(const char* fmt, ...) {
  va_list ap;
  va_start(ap,fmt);
  ps4_vlog_fatal(fmt,ap);
  va_end(ap);
  }

void ps4_idle_forever(const char* what) {
  if(s_autoexit) {
    ps4_log("%s - returning from main (run-cfg autoexit=1)",what);
    return;
    }
  // The default, and the only behaviour a .pkg launch can reach: returning from
  // main() is what the console reports as CE-34878-0, which reads exactly like a
  // crash.
  ps4_log("%s - idle, close the title with the PS button",what);
  for(unsigned sec=5; ; sec+=5) {
    sceKernelUsleep(5*1000*1000);
    ps4_log_frame("idle %us",sec);
    }
  }
