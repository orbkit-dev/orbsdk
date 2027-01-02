// Copyright (c) 2026 Mikołaj Mikołajczyk
// SPDX-License-Identifier: MIT
//
// What a desktop gives the game before it starts: its directories, and the settings that upstream's launcher makes from
// the player's Morrowind.ini. The link sends main() here.
#include <cstdio>
#include <cstdlib>
#include <exception>
#include <filesystem>
#include <fstream>
#include <string>
#include <sys/stat.h>
#include <unistd.h>

#include <apps/mwiniimporter/importer.hpp>
#include <components/toutf8/toutf8.hpp>

namespace fs = std::filesystem;
extern "C" int __real_main(int argc, char** argv);
extern "C" int sceSystemServiceLoadExec(const char* path, char* const argv[]);

namespace
{
    // Every program of ours keeps its files there, each in its own directory.
    const fs::path sOrbkit = "/data/orbkit", sDir = sOrbkit / "openmw";

    void importSettings()
    {
        const fs::path data = sDir / "Data Files";
        MwIniImporter importer;
        importer.setInputEncoding(ToUTF8::calculateEncoding("win1252"));
        MwIniImporter::multistrmap ini, cfg;
        if (fs::exists(sDir / "Morrowind.ini"))
            ini = importer.loadIniFile(sDir / "Morrowind.ini");
        for (const char* font : { "Fonts:Font 0", "Fonts:Font 1", "Fonts:Font 2" })
            ini.erase(font);
        // An installed game that has never been started may not name its files.
        const bool noFiles = !ini.contains("Game Files:GameFile0"), noArchives = !ini.contains("Archives:Archive 0");
        int files = 0, archives = 0;
        for (const std::string game : { "Morrowind", "Tribunal", "Bloodmoon" })
        {
            if (noFiles && fs::exists(data / (game + ".esm")))
                ini["Game Files:GameFile" + std::to_string(files++)] = { game + ".esm" };
            if (noArchives && game != "Morrowind" && fs::exists(data / (game + ".bsa")))
                ini["Archives:Archive " + std::to_string(archives++)] = { game + ".bsa" };
        }
        cfg["encoding"] = { "win1252" };
        importer.merge(cfg, ini);
        importer.mergeFallback(cfg, ini);
        importer.importGameFiles(cfg, ini, sDir / "Morrowind.ini");
        importer.importArchives(cfg, ini);
        cfg["data"] = { '"' + data.string() + '"' };
        std::ofstream out(sDir / "openmw.cfg");
        MwIniImporter::writeToFile(out, cfg);
    }
}

extern "C" int __wrap_main(int argc, char** argv)
{
    (void)argc;
    (void)argv;
    dup2(1, 2);
    umask(0);
    mkdir(sOrbkit.c_str(), 0777);
    mkdir(sDir.c_str(), 0777);
    for (const char* name : { "XDG_CONFIG_HOME", "XDG_DATA_HOME", "XDG_CACHE_HOME" })
        setenv(name, sOrbkit.c_str(), 1);
    setenv("HOME", sOrbkit.c_str(), 1);
    // A console has no /tmp.
    mkdir((sDir / "tmp").c_str(), 0777);
    setenv("TMPDIR", (sDir / "tmp").c_str(), 1);
    // The game looks for its own settings in the working directory.
    if (chdir("/app0") != 0)
        perror("chdir /app0");
    try
    {
        if (!fs::exists(sDir / "openmw.cfg") && fs::exists(sDir / "Data Files" / "Morrowind.esm"))
            importSettings();
        if (!fs::exists(sDir / "settings.cfg"))
            std::ofstream(sDir / "settings.cfg") << "[Video]\nresolution x = 1920\nresolution y = 1080\nwindow mode = 0\n"
                                                    "vsync mode = 1\n\n[GUI]\nscaling factor = 1.5\n"
                                                    // Without these, a message that waits for an answer cannot be closed
                                                    // with the controller.
                                                    "controller menus = true\n";
    }
    catch (const std::exception& e)
    {
        printf("openmw: the first settings: %s\n", e.what());
    }
    char name[] = "/app0/eboot.bin";
    char* args[] = { name, nullptr };
    const int rc = __real_main(1, args);
    printf("openmw returned %d\n", rc);
    // The game has saved and closed everything. The static destructors of OpenSceneGraph would now use each other's freed
    // objects, so the program ends as exit() does after them (doc-38).
    fflush(nullptr);
    if (rc == 0)
        sceSystemServiceLoadExec("exit", nullptr);
    _exit(rc);
}
