// Copyright (c) 2026 Mikołaj Mikołajczyk
// SPDX-License-Identifier: MIT
//
// What a desktop gives the game before it starts: a home directory. The link sends main() here.
#include <stdio.h>
#include <stdlib.h>
#include <sys/stat.h>
#include <unistd.h>

#define ORBKIT "/data/orbkit"   // every program of ours keeps its files there, each in its own directory
#define DIR ORBKIT "/sonic3air"
extern int __real_main(int argc, char **argv);

static void first(const char *path, const char *text)
{
  if(access(path, F_OK) == 0)
    return;
  FILE *f = fopen(path, "w");
  if(f) {
    fputs(text, f);
    fclose(f);
    }
}

int __wrap_main(int argc, char **argv)
{
  // The game goes to the directory of its program, where its data is.
  char *args[] = {"/app0/eboot.bin", NULL};
  (void)argc; (void)argv;
  dup2(1, 2);
  umask(0);
  mkdir(ORBKIT, 0777);
  if(access(DIR, F_OK) != 0)
    rename("/data/sonic3air", DIR);   // where 01.00 had it
  mkdir(DIR, 0777);
  mkdir(DIR "/savedata", 0777);
  mkdir(DIR "/.home", 0777);
  mkdir(DIR "/.home/Sonic3AIR", 0777);
  setenv("HOME", DIR, 1);
  setenv("XDG_DATA_HOME", DIR "/.home", 1);
  // The game adds its own name to that, and follows this file to the directory that people see.
  unlink(DIR "/.home/Sonic3AIR/redirect.json");   // that of 01.00 names the old directory
  first(DIR "/.home/Sonic3AIR/redirect.json", "{ \"Redirect\": \"" DIR "/savedata\" }\n");
  first(DIR "/savedata/settings.json", "{ \"Fullscreen\": 1 }\n");
  int rc = __real_main(1, args);
  printf("sonic3air returned %d\n", rc);
  return rc;
}
