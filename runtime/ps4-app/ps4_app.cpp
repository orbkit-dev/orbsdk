// Copyright © 2026 Mikołaj Mikołajczyk
// SPDX-License-Identifier: MIT
#include "ps4_app.h"

#include <orbabi/libkernel.h>
#include <orbis_log.h>

#include <fcntl.h>
#include <pthread.h>
#include <stdio.h>
#include <unistd.h>

#include <cstdarg>
#include <cstring>

namespace {

constexpr size_t FileLimit = 8*1024*1024;

const char*     appName = "ps4";
char            filePath[256];
int             file      = -1;
size_t          fileBytes = 0;
pthread_mutex_t fileLock  = PTHREAD_MUTEX_INITIALIZER;

int openFile() { return open(filePath,O_WRONLY|O_CREAT|O_TRUNC,0666); }

void toFile(const char* line) {
  const size_t n = strlen(line);
  pthread_mutex_lock(&fileLock);
  if(file>=0 && fileBytes+n>FileLimit) {
    char old[sizeof(filePath)+2];
    snprintf(old,sizeof(old),"%s.1",filePath);
    close(file);
    rename(filePath,old);
    file      = openFile();
    fileBytes = 0;
    }
  if(file>=0 && write(file,line,n)>0)
    fileBytes += n;
  pthread_mutex_unlock(&fileLock);
  }

struct Line {
  char text[512];

  Line(const char* fmt, va_list ap) {
    int n = snprintf(text,sizeof(text),"[%s] ",appName);
    n = n<0 || n>64 ? 0 : n;
    const int m = vsnprintf(text+n,sizeof(text)-size_t(n)-1,fmt,ap);
    size_t len = strlen(text);
    if(m<0)
      len = size_t(n);
    if(len==0 || text[len-1]!='\n')
      text[len++] = '\n';
    text[len] = '\0';
    }
  };

void logMessage(const char* fmt, va_list ap) {
  sceKernelDebugOutText(0,Line(fmt,ap).text);
  }

void logFatal(const char* fmt, va_list ap) {
  const Line line(fmt,ap);
  sceKernelDebugOutText(0,line.text);
  // The lock can belong to the thread that crashed.
  if(file>=0)
    (void)!write(file,line.text,strlen(line.text));
  }

}

void ps4_app_init(const char* app, const char* stamp) {
  appName = app;
  orbis_set_log(logMessage);
  orbis_set_log_fatal(logFatal);
  orbis_set_fatal_action(ps4_idle_forever);
  snprintf(filePath,sizeof(filePath),"/data/orbis-%s.log",app);
  file = openFile();
  ps4_log("started, built %s, file %s%s",stamp,filePath,file>=0 ? "" : " cannot be opened");
  }

void ps4_log(const char* fmt, ...) {
  va_list ap;
  va_start(ap,fmt);
  logMessage(fmt,ap);
  va_end(ap);
  }

void ps4_log_frame(const char* fmt, ...) {
  va_list ap;
  va_start(ap,fmt);
  toFile(Line(fmt,ap).text);
  va_end(ap);
  }

void ps4_log_fatal(const char* fmt, ...) {
  va_list ap;
  va_start(ap,fmt);
  logFatal(fmt,ap);
  va_end(ap);
  }

void ps4_idle_forever(const char* what) {
  ps4_log("%s; close the title with the PS button",what);
  for(;;)
    sceKernelUsleep(1000*1000);
  }
