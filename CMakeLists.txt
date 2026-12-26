cmake_minimum_required(VERSION 3.21)
# `CMAKE_CUDA_ARCHITECTURES` requires 3.18
# `set_source_files_properties` requires 3.18
# `cmake_path(CONVERT ... TO_NATIVE_PATH_LIST ...)` requires 3.20
# vendored libdatachannel/libsrtp2 requires >= 3.21
# todo - set this conditionally

file(READ "${CMAKE_SOURCE_DIR}/VERSION.txt" MIZAR_BASE_VERSION)
string(STRIP "${MIZAR_BASE_VERSION}" MIZAR_BASE_VERSION)

if(APPLE AND NOT CMAKE_OSX_DEPLOYMENT_TARGET)
    if(DEFINED ENV{MACOSX_DEPLOYMENT_TARGET} AND NOT "$ENV{MACOSX_DEPLOYMENT_TARGET}" STREQUAL "")
        set(CMAKE_OSX_DEPLOYMENT_TARGET "$ENV{MACOSX_DEPLOYMENT_TARGET}" CACHE STRING "Minimum macOS deployment version" FORCE)
    else()
        set(CMAKE_OSX_DEPLOYMENT_TARGET "15.0" CACHE STRING "Minimum macOS deployment version" FORCE)
    endif()
endif()

project(Mizar VERSION ${MIZAR_BASE_VERSION}
        DESCRIPTION "Self-hosted low-latency streaming host for macOS"
        HOMEPAGE_URL "https://github.com/trimbit/mizar")

set(PROJECT_LICENSE "GPL-3.0-only")

set(PROJECT_FQDN "io.github.trimbit.mizar")

set(PROJECT_BRIEF_DESCRIPTION "Streaming host for macOS")  # must be <= 35 characters

set(PROJECT_LONG_DESCRIPTION "Offering low latency, self-hosted streaming capabilities on Apple Silicon macOS with \
hardware VideoToolbox encoding, HDR virtual displays, native system audio capture, and a built-in WebRTC client. You \
can connect to Mizar from Moonlight clients or a web browser.")

if(NOT CMAKE_BUILD_TYPE AND NOT CMAKE_CONFIGURATION_TYPES)
    message(STATUS "Setting build type to 'Release' as none was specified.")
    set(CMAKE_BUILD_TYPE "Release" CACHE STRING "Choose the type of build." FORCE)
endif()

# set the module path, used for includes
set(CMAKE_MODULE_PATH "${CMAKE_SOURCE_DIR}/cmake")

# export compile_commands.json
set(CMAKE_EXPORT_COMPILE_COMMANDS ON)

# set version info for this build
include(${CMAKE_MODULE_PATH}/prep/build_version.cmake)

# cmake build flags
include(${CMAKE_MODULE_PATH}/prep/options.cmake)

# initial prep
include(${CMAKE_MODULE_PATH}/prep/init.cmake)

# configure special package files, such as sunshine.desktop, Flatpak manifest, Portfile , etc.
include(${CMAKE_MODULE_PATH}/prep/special_package_configuration.cmake)

# Exit early if END_BUILD is ON, i.e. when only generating package manifests
if(${END_BUILD})
    return()
endif()

# project constants
include(${CMAKE_MODULE_PATH}/prep/constants.cmake)

# load macros
include(${CMAKE_MODULE_PATH}/macros/common.cmake)

# load dependencies
include(${CMAKE_MODULE_PATH}/dependencies/common.cmake)

# setup compile definitions
include(${CMAKE_MODULE_PATH}/compile_definitions/common.cmake)

# enable CTest at the top level so `ctest --test-dir build` discovers tests
if(BUILD_TESTS)
    enable_testing()
endif()

# target definitions
option(MIZAR_DEV_PROBES "Collect development-only frame timings" OFF)
if(MIZAR_DEV_PROBES)
    add_compile_definitions(MIZAR_DEV_PROBES)
endif()

include(${CMAKE_MODULE_PATH}/targets/common.cmake)

# packaging
include(${CMAKE_MODULE_PATH}/packaging/common.cmake)
