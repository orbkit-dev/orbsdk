// Copyright (c) 2026 Mikołaj Mikołajczyk
// SPDX-License-Identifier: MIT
//
// What a desktop's shell does for OpenGothic: it names the game's folder on the command line. A title starts with
// no arguments and no working directory, so this runs before the game's own main(), which is upstream's. The link
// sends main here with --wrap=main.
//
// OPENGOTHIC_ARGS in /data/orbis-env.txt adds arguments, separated by spaces.
#include <cstdarg>
#include <cstdio>
#include <dirent.h>
#include <fstream>
#include <sstream>
#include <string>
#include <strings.h>
#include <sys/stat.h>
#include <vector>

#include <orbis_env.h>
#include <orbis_log.h>

#include <orbis_paths.h>

#include "pad.h"

#define ORBKIT "/data/orbkit"   // every program of ours keeps its files there, each in its own directory
#define GAME_DIR ORBKIT "/opengothic/"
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

// The game's folder: beside the saves on the console's disk, on a USB drive, or in the title's own folder.
static std::string findGame() {
  std::vector<std::string> dirs = {GAME_DIR};
  for(int i=0; i<8; ++i)
    dirs.push_back("/mnt/usb"+std::to_string(i)+"/orbkit/opengothic/");
  dirs.push_back("/app0/");
  for(const std::string& dir:dirs)
    if(hasEntry(dir,"Data") && hasEntry(dir,"_work"))
      return dir;
  orbis_log("no Gothic II in %s, on a USB drive or in /app0: a folder with Data and _work is needed",GAME_DIR);
  return {};
  }

extern "C" int __wrap_main(int argc, const char** argv) {
  orbis_set_log(logLine);
  // The game writes its saves, its settings and log.txt with relative paths.
  mkdir(ORBKIT,0777);
  orbis_set_anchor_root(GAME_DIR);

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
