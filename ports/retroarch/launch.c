// Copyright (c) 2026 Mikołaj Mikołajczyk
// SPDX-License-Identifier: MIT
//
// What a desktop gives RetroArch before it starts: a home directory and the first settings. The link sends main() here.
#include <stdio.h>
#include <stdlib.h>
#include <sys/stat.h>
#include <unistd.h>
#define ORBKIT "/data/orbkit"   // every program of ours keeps its files there, each in its own directory
#define DIR ORBKIT "/retroarch"
extern int __real_main(int argc, char **argv);
static const char settings[] =
	"libretro_info_path = \"" DIR "/info\"\n"
	"rgui_browser_directory = \"" DIR "/roms\"\n"
	"video_driver = \"vulkan\"\n"
	"menu_driver = \"ozone\"\n"
	"video_fullscreen = \"true\"\n"
	"audio_driver = \"sdl2\"\n"
	"input_driver = \"sdl2\"\n"
	"input_joypad_driver = \"sdl2\"\n"
	"input_menu_toggle_gamepad_combo = \"4\"\n" /* Options and the touchpad open the menu in a game */
	"quit_press_twice = \"false\"\n";
// What a person copies files to or from. RetroArch makes its directories so that FTP cannot open them.
static const char *const directories[] = {ORBKIT, DIR, DIR "/roms", DIR "/cores", DIR "/info", DIR "/system", DIR "/saves", DIR "/states"};
int __wrap_main(int argc, char **argv)
{
	char *args[] = {"retroarch", "-v", NULL};
	(void)argc; (void)argv;
	dup2(1, 2); /* the log goes to descriptor 2, which the console does not show */
	setvbuf(stderr, NULL, _IOLBF, 0);
	umask(0);
	for (size_t i = 0; i < sizeof directories / sizeof *directories; i++)
		mkdir(directories[i], 0777);
	if (chdir(DIR))
		perror(DIR);
	setenv("HOME", ORBKIT, 1);
	setenv("XDG_CONFIG_HOME", ORBKIT, 1); /* RetroArch adds its name */
	setenv("XDG_CACHE_HOME", DIR "/.cache", 1);
	if (access(DIR "/retroarch.cfg", F_OK)) {
		FILE *f = fopen(DIR "/retroarch.cfg", "w");
		if (f) { fputs(settings, f); fclose(f); }
	}
	int rc = __real_main(2, args);
	printf("retroarch returned %d\n", rc);
	return rc;
}
