// Copyright (c) 2026 Mikołaj Mikołajczyk
// SPDX-License-Identifier: MIT
//
// What a desktop gives the game before it starts: a directory for its settings and saves. The link sends main() here.
#include <stdio.h>
#include <stdlib.h>
#include <sys/stat.h>
#include <unistd.h>

#define ORBKIT "/data/orbkit"   // every program of ours keeps its files there, each in its own directory
#define DIR ORBKIT "/fheroes2"
extern int __real_main(int argc, char **argv);

// The game draws its own cursor, which the controller moves. Upstream's speed of 10 needs 4 seconds from one edge to the
// other in this resolution, and 9 in the largest one.
static const char settings[] =
  "fullscreen = on\n"
  "videomode = 960x540:1920x1080\n"
  "cursor soft rendering = on\n"
  "controller pointer speed = 20\n";

int __wrap_main(int argc, char **argv)
{
  char *args[] = {"/app0/eboot.bin", NULL};
  (void)argc; (void)argv;
  dup2(1, 2);
  umask(0);
  mkdir(ORBKIT, 0777);
  mkdir(DIR, 0777);
  if(chdir(DIR) != 0)
    perror(DIR);
  // The game takes $APPDATA/fheroes2 when there is no HOME.
  unsetenv("HOME");
  setenv("APPDATA", ORBKIT, 1);
  if(access(DIR "/fheroes2.cfg", F_OK) != 0) {
    FILE *f = fopen(DIR "/fheroes2.cfg", "w");
    if(f) {
      fputs(settings, f);
      fclose(f);
      }
    }
  int rc = __real_main(1, args);
  printf("fheroes2 returned %d\n", rc);
  return rc;
}
