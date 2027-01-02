// Copyright (c) 2026 Mikołaj Mikołajczyk
// SPDX-License-Identifier: MIT
//
// What a desktop gives the game before it starts: the directory with the game's data. The link sends main() here.
#include <stdio.h>
#include <sys/stat.h>
#include <unistd.h>

#define ORBKIT "/data/orbkit"   // every program of ours keeps its files there, each in its own directory
#define DIR ORBKIT "/augustus"
extern int __real_main(int argc, char **argv);

// Upstream's handler hides a crash from the console's own report.
void system_setup_crash_handler(void) {}
// The windows in which a desktop asks for the game's directory. The console always gives it, so they never open.
int tinyfd_messageBox(const char *title, const char *text, const char *type, const char *icon, int button)
{
  (void)title; (void)text; (void)type; (void)icon; (void)button;
  return 0;
}
const char *tinyfd_selectFolderDialog(const char *title)
{
  (void)title;
  return NULL;
}

int __wrap_main(int argc, char **argv)
{
  char *args[] = {"/app0/eboot.bin", DIR, NULL};
  (void)argc; (void)argv;
  dup2(1, 2);
  umask(0);
  mkdir(ORBKIT, 0777);
  mkdir(DIR, 0777);
  chdir(DIR);
  if(access(DIR "/augustus.ini", F_OK) != 0) {
    FILE *f = fopen(DIR "/augustus.ini", "w");
    if(f) {
      fputs("screen_display_scale=150\n", f);   // for a television; the player changes it in the game
      fclose(f);
      }
    }
  int rc = __real_main(2, args);
  printf("augustus returned %d\n", rc);
  return rc;
}
