// Copyright (c) 2026 Mikołaj Mikołajczyk
// SPDX-License-Identifier: MIT
//
// What a desktop gives the game before it starts: a directory for its settings and saves. The link sends main() here.
#include <stdio.h>
#include <stdlib.h>
#include <sys/stat.h>
#include <unistd.h>

#define ORBKIT "/data/orbkit"   // every program of ours keeps its files there, each in its own directory
#define DIR ORBKIT "/opentyrian"
extern int __real_main(int argc, char **argv);

#ifdef __PROSPERO__
#define PAD "PS5 Controller"
#else
#define PAD "PS4 Controller"
#endif

// The game's own defaults put its menu and its pause on L1 and R1.
static const char settings[] =
  "section video\n"
  "\titem fullscreen 0\n"
  "\titem scaler '4x'\n"
  "\titem scaling_mode 'Fit 4:3'\n"
  "\n"
  "section joystick '" PAD "'\n"
  "\tlist up 'AX 2-'\n"
  "\tlist up 'H 1Y-'\n"
  "\tlist right 'AX 1+'\n"
  "\tlist right 'H 1X+'\n"
  "\tlist down 'AX 2+'\n"
  "\tlist down 'H 1Y+'\n"
  "\tlist left 'AX 1-'\n"
  "\tlist left 'H 1X-'\n"
  "\tlist fire 'BTN 1'\n"
  "\tlist 'change fire' 'BTN 2'\n"
  "\tlist 'left sidekick' 'BTN 3'\n"
  "\tlist 'left sidekick' 'BTN 5'\n"
  "\tlist 'right sidekick' 'BTN 4'\n"
  "\tlist 'right sidekick' 'BTN 6'\n"
  "\tlist menu 'BTN 9'\n"
  "\tlist pause 'BTN 10'\n";

int __wrap_main(int argc, char **argv)
{
  char *args[] = {"/app0/eboot.bin", NULL};
  (void)argc; (void)argv;
  dup2(1, 2);
  umask(0);
  mkdir(ORBKIT, 0777);
  if(access(DIR, F_OK) != 0)
    rename("/data/opentyrian", DIR);   // where 01.00 had it
  mkdir(DIR, 0777);
  setenv("XDG_CONFIG_HOME", ORBKIT, 1);   // the game adds /opentyrian
  if(access(DIR "/opentyrian.cfg", F_OK) != 0) {
    FILE *f = fopen(DIR "/opentyrian.cfg", "w");
    if(f) {
      fputs(settings, f);
      fclose(f);
      }
    }
  int rc = __real_main(1, args);
  printf("opentyrian returned %d\n", rc);
  return rc;
}
