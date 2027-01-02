// Copyright (c) 2026 Mikołaj Mikołajczyk
// SPDX-License-Identifier: MIT
//
// The game takes its working directory for its base directory: id1 is there, and what it writes. The link sends main()
// here.
#include <stdio.h>
#include <sys/stat.h>
#include <unistd.h>

#define ORBKIT "/data/orbkit"   // every program of ours keeps its files there, each in its own directory
#define DIR ORBKIT "/vkquake"
extern int __real_main(int argc, char **argv);

int __wrap_main(int argc, char **argv)
{
  char *args[] = {"/app0/eboot.bin", "-fullscreen", "-width", "1920", "-height", "1080", NULL};
  (void)argc; (void)argv;
  dup2(1, 2);
  setvbuf(stdout, NULL, _IOLBF, 0);
  umask(0);
  mkdir(ORBKIT, 0777);
  mkdir(DIR, 0777);
  if(chdir(DIR) != 0)
    perror(DIR);
  return __real_main(sizeof(args) / sizeof(args[0]) - 1, args);
}
