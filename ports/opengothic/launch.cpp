// Copyright (c) 2026 Mikołaj Mikołajczyk
// SPDX-License-Identifier: MIT
//
// What a desktop's shell does for OpenGothic: it names the game's folder on the command line. A title starts with
// no arguments and no working directory, so this runs before the game's own main(), which is upstream's. The link
// sends main here with --wrap=main.
//
// OPENGOTHIC_ARGS in /data/orbis-env.txt adds arguments, separated by spaces. On the PlayStation 5 they are in
// opengothic-args.txt in the title's folder.
#include <cstdarg>
#include <cstdio>
#include <dirent.h>
#include <fstream>
#include <sstream>
#include <string>
#include <strings.h>
#include <vector>

#include <orbis_env.h>
#include <orbis_log.h>

#include <orbis_paths.h>

#include "pad.h"

extern "C" int __real_main(int argc, const char** argv);

static void logLine(const char* fmt, va_list ap) {
  vprintf(fmt,ap);
  printf("\n");
  fflush(stdout);
  }

// The game's own settings go over those in the game data, so the controller's keys are written only once.
static void writePadKeys() {
  std::ifstream     in("Gothic.ini");
  std::stringstream text;
  text << in.rdbuf();
  if(text.str().find("[KEYS]")!=std::string::npos)
    return;
  std::ofstream("Gothic.ini",std::ios::app) << "\n" << Pad::iniKeys;
  }

static bool hasEntry(const std::string& dir, const char* name) {
  DIR* d = opendir(dir.c_str());
  if(d==nullptr)
    return false;
  bool found = false;
  while(const dirent* e = readdir(d))
    found |= strcasecmp(e->d_name,name)==0;
  closedir(d);
  return found;
  }

// The game's folder is named freely, on the console's disk, on a USB drive, or in the title's own folder.
static std::string findGame() {
  std::vector<std::string> bases = {"/data"};
  for(int i=0; i<8; ++i)
    bases.push_back("/mnt/usb"+std::to_string(i));
  bases.push_back("/app0");
  for(const std::string& base:bases)
    for(const char* name:{"OpenGothic","opengothic","Gothic2","gothic2","GothicII","Gothic II",""}) {
      const std::string dir = base+"/"+name+(*name!='\0' ? "/" : "");
      if(hasEntry(dir,"Data") && hasEntry(dir,"_work"))
        return dir;
      }
  orbis_log("no Gothic II in /data, on a USB drive or in /app0: a folder with Data and _work is needed");
  return {};
  }

extern "C" int __wrap_main(int argc, const char** argv) {
  orbis_set_log(logLine);
  // The game writes its saves, its settings and log.txt with relative paths. On the PlayStation 4 those go to the
  // title's own folder under /data. A PlayStation 5 title is a folder that its program can write to; see doc-29.
#if defined(__PROSPERO__)
  orbis_set_anchor_root("/app0/OpenGothic/");
#endif

  writePadKeys();
  Pad::start();

  const std::string game = findGame();
  std::vector<std::string> args = {argc>0 && argv[0]!=nullptr ? argv[0] : "opengothic"};
  if(!game.empty()) {
    args.push_back("-g");
    args.push_back(game);
    }
  if(const char* extra = orbis_env_get("OPENGOTHIC_ARGS")) {
    std::istringstream words(extra);
    for(std::string w; words>>w;)
      args.push_back(w);
    }
#if defined(__PROSPERO__)
  // A PlayStation 5 title does not see /data.
  std::ifstream file("/app0/opengothic-args.txt");
  for(std::string w; file>>w;)
    args.push_back(w);
#endif

  std::vector<const char*> list;
  for(const std::string& a:args) {
    orbis_log("argument: %s",a.c_str());
    list.push_back(a.c_str());
    }
  list.push_back(nullptr);
  const int rc = __real_main(int(args.size()),list.data());
  orbis_log("the game returned %d",rc);
  return rc;
  }
