# Copyright (c) 2026 Mikołaj Mikołajczyk
# SPDX-License-Identifier: MIT
#
# What a console needs from OpenMW's build, added from outside: CMake includes this file at the game's project() call,
# through CMAKE_PROJECT_OpenMW_INCLUDE. The game's own CMake files are upstream's.
orbsdk_verify()

set(OMW_CONSOLE_DIR "${CMAKE_CURRENT_LIST_DIR}")
function(omw_console_package)
  # The program is made here, because upstream's is in a directory that an included file cannot add to. The importer of
  # Morrowind.ini is another program of upstream's; launch.cpp calls it before the first start.
  add_executable(openmw-console "${CMAKE_SOURCE_DIR}/apps/openmw/main.cpp" "${OMW_CONSOLE_DIR}/launch.cpp"
    "${CMAKE_SOURCE_DIR}/apps/mwiniimporter/importer.cpp")
  target_link_libraries(openmw-console openmw-lib)
  target_link_options(openmw-console PRIVATE -Wl,--wrap=main)
  set_target_properties(openmw-console PROPERTIES SUFFIX ".elf" RUNTIME_OUTPUT_DIRECTORY "${CMAKE_BINARY_DIR}/console")
  orbis_create_app(openmw-console TITLE_ID "${OMW_TITLE_ID}" TITLE "${OMW_TITLE}" CONTENT_LABEL OPENMW
    ICON "${OMW_CONSOLE_DIR}/icon0.png" DATA "${CMAKE_BINARY_DIR}/resources"
    EXTRA_FILES "${CMAKE_BINARY_DIR}/openmw.cfg:openmw.cfg" "${CMAKE_BINARY_DIR}/defaults.bin:defaults.bin")
endfunction()
cmake_language(DEFER CALL omw_console_package)
