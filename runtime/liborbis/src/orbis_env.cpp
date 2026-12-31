// Copyright © 2026 Mikołaj Mikołajczyk
// SPDX-License-Identifier: MIT
#include <orbis_env.h>

#include <pthread.h>

#include <cstdio>
#include <cstdlib>
#include <cstring>

namespace {

struct Entry {
  char key[64];
  char value[256];
  };

Entry          entries[64];
int            count = 0;
pthread_once_t once  = PTHREAD_ONCE_INIT;

char* trim(char* s) {
  s += std::strspn(s," \t\r\n");
  char* end = s+std::strlen(s);
  while(end>s && std::strchr(" \t\r\n",end[-1])!=nullptr)
    *--end = '\0';
  return s;
  }

void load() {
  FILE* f = std::fopen("/data/orbis-env.txt","r");
  if(f==nullptr)
    return;
  char line[512];
  while(count<int(sizeof(entries)/sizeof(entries[0])) && std::fgets(line,sizeof(line),f)!=nullptr) {
    char* key = trim(line);
    char* eq  = std::strchr(key,'=');
    if(*key=='#' || eq==nullptr)
      continue;
    *eq = '\0';
    Entry& e = entries[count++];
    std::snprintf(e.key,sizeof(e.key),"%s",trim(key));
    std::snprintf(e.value,sizeof(e.value),"%s",trim(eq+1));
    }
  std::fclose(f);
  }

}

extern "C" const char* orbis_env_get(const char* name) {
  if(name==nullptr || *name=='\0')
    return nullptr;
  if(const char* v = std::getenv(name))
    if(*v!='\0')
      return v;
  pthread_once(&once,load);
  for(int i=count; i-->0;)              // the last line with the name wins
    if(std::strcmp(entries[i].key,name)==0)
      return entries[i].value;
  return nullptr;
  }
