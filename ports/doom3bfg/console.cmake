# Copyright (c) 2026 Mikołaj Mikołajczyk
# SPDX-License-Identifier: MIT
#
# What a console needs from the engine's build, added from outside: CMake includes this file at the game's project() call,
# through CMAKE_PROJECT_RBDoom3BFG_INCLUDE. The game's own CMake files are upstream's.
orbsdk_verify()

# There is no Vulkan loader: that name is the driver with its entry points (doc-12).
add_subdirectory("${ORBSDK_ROOT}/runtime/vkloader" ps4-vkloader)
# The engine's own headers of Vulkan, because Mesa has no vulkan.hpp; before all others, so that the two never mix.
set(Vulkan_INCLUDE_DIR "${CMAKE_SOURCE_DIR}/extern/nvrhi/thirdparty/Vulkan-Headers/include" CACHE PATH "" FORCE)
include_directories(BEFORE "${Vulkan_INCLUDE_DIR}")
set(Vulkan_LIBRARY ps4-vkloader CACHE STRING "" FORCE)

set(D3_CONSOLE_DIR "${CMAKE_CURRENT_LIST_DIR}")
set(D3_TITLE_ID "ORBS10009" CACHE STRING "Title id")
set(D3_TITLE "RBDOOM-3-BFG" CACHE STRING "Title")
set(D3_DATA "" CACHE PATH "The directory base/ with the engine's own files and the shaders")
function(d3_console_package)
  find_package(OpenAL CONFIG REQUIRED)
  target_link_libraries(RBDoom3BFG OpenAL::OpenAL)
  # The game says <AL/al.h>, and OpenAL's package gives the directory AL itself.
  target_include_directories(RBDoom3BFG PRIVATE "${OPENAL_INCLUDE_DIR}/..")
  target_sources(RBDoom3BFG PRIVATE "${D3_CONSOLE_DIR}/launch.cpp")
  target_compile_definitions(RBDoom3BFG PRIVATE SDL_MAIN_HANDLED VULKAN_LINKED_DRIVER "PACKAGE_PATH=\"/app0\"")
  target_link_options(RBDoom3BFG PRIVATE -Wl,--wrap=main)
  set_target_properties(RBDoom3BFG PROPERTIES SUFFIX ".elf" RUNTIME_OUTPUT_DIRECTORY "${CMAKE_BINARY_DIR}/console")
  orbis_create_app(RBDoom3BFG TITLE_ID "${D3_TITLE_ID}" TITLE "${D3_TITLE}" CONTENT_LABEL RBDOOM3BFG
    ICON "${D3_CONSOLE_DIR}/icon0.png" DATA "${D3_DATA}")
endfunction()
cmake_language(DEFER CALL d3_console_package)
