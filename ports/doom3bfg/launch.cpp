// Copyright (c) 2026 Mikołaj Mikołajczyk
// SPDX-License-Identifier: MIT
//
// The game's directory and the settings that a console needs. The link sends main() here.
#include <cstdio>
#include <sys/stat.h>
#include <unistd.h>

#define ORBKIT "/data/orbkit"   // every program of ours keeps its files there, each in its own directory
#define DIR ORBKIT "/doom3bfg"
extern "C" int __real_main(int argc, const char** argv);

extern "C" int __wrap_main(int argc, const char** argv)
{
    (void)argc;
    (void)argv;
    // The engine writes what it computes from the game's data beside that data, so both paths are the same directory.
    const char* args[] = { "/app0/eboot.bin", "+set", "fs_basepath", DIR, "+set", "fs_savepath", DIR, "+set", "in_tty", "0",
        "+set", "r_fullscreen", "1", "+set", "in_useJoystick", "1", nullptr };
    dup2(1, 2);
    setvbuf(stdout, nullptr, _IOLBF, 0);
    umask(0);
    mkdir(ORBKIT, 0777);
    mkdir(DIR, 0777);
    if (chdir(DIR) != 0)
        perror(DIR);
    return __real_main(sizeof(args) / sizeof(args[0]) - 1, args);
}
