# common target definitions
# this file will also load platform specific macros

# Refresh git-derived build version header at build time using an always-run
# custom command with Ninja restat semantics: if the header contents do not
# change, Ninja prunes downstream rebuilds; if git HEAD/dirty changes, only
# main.cpp and confighttp.cpp recompile in the very same build invocation.
set(MIZAR_BUILD_VERSION_SENTINEL "${CMAKE_BINARY_DIR}/generated/.mizar_build_version.always")
add_custom_command(
        OUTPUT "${MIZAR_BUILD_VERSION_SENTINEL}"
        COMMAND "${CMAKE_COMMAND}" -E true
        VERBATIM)
set_source_files_properties("${MIZAR_BUILD_VERSION_SENTINEL}" PROPERTIES SYMBOLIC TRUE)

add_custom_command(
        OUTPUT "${MIZAR_BUILD_VERSION_HEADER}"
        DEPENDS "${MIZAR_BUILD_VERSION_SENTINEL}"
        COMMAND "${CMAKE_COMMAND}"
            "-DSOURCE_DIR=${CMAKE_SOURCE_DIR}"
            "-DOUTPUT_FILE=${MIZAR_BUILD_VERSION_HEADER}"
            "-DBASE_VERSION=${MIZAR_BASE_VERSION}"
            "-DBRANCH_OVERRIDE=${GITHUB_BRANCH}"
            "-DBUILD_VERSION_OVERRIDE=${BUILD_VERSION}"
            "-DCOMMIT_OVERRIDE=${GITHUB_COMMIT}"
            "-DGIT_EXECUTABLE=${GIT_EXECUTABLE}"
            -P "${MIZAR_BUILD_VERSION_SCRIPT}"
        COMMENT "Checking build version metadata"
        VERBATIM)

add_executable(sunshine ${SUNSHINE_TARGET_FILES})
target_include_directories(sunshine PRIVATE "${MIZAR_GENERATED_INCLUDE_DIR}")
foreach(dep ${SUNSHINE_TARGET_DEPENDENCIES})
    add_dependencies(sunshine ${dep})  # compile these before sunshine
endforeach()

# platform specific target definitions
if(UNIX)
    if(APPLE)
        include(${CMAKE_MODULE_PATH}/targets/macos.cmake)
    endif()
endif()

# todo - is this necessary? ... for anything except linux?
if(NOT DEFINED CMAKE_CUDA_STANDARD)
    set(CMAKE_CUDA_STANDARD 17)
    set(CMAKE_CUDA_STANDARD_REQUIRED ON)
endif()

target_link_libraries(sunshine ${SUNSHINE_EXTERNAL_LIBRARIES} ${EXTRA_LIBS})
target_compile_definitions(sunshine PUBLIC ${SUNSHINE_DEFINITIONS})
set_target_properties(sunshine PROPERTIES CXX_STANDARD 23
        OUTPUT_NAME "mizar-core")

# CLion complains about unknown flags after running cmake, and cannot add symbols to the index for cuda files
if(CUDA_INHERIT_COMPILE_OPTIONS)
    foreach(flag IN LISTS SUNSHINE_COMPILE_OPTIONS)
        list(APPEND SUNSHINE_COMPILE_OPTIONS_CUDA "$<$<COMPILE_LANGUAGE:CUDA>:--compiler-options=${flag}>")
    endforeach()
endif()

target_compile_options(sunshine PRIVATE $<$<COMPILE_LANGUAGE:CXX>:${SUNSHINE_COMPILE_OPTIONS}>;$<$<COMPILE_LANGUAGE:CUDA>:${SUNSHINE_COMPILE_OPTIONS_CUDA};-std=c++17>)  # cmake-lint: disable=C0301

# Homebrew build fails the vite build if we set these environment variables
if(${SUNSHINE_BUILD_HOMEBREW})
    set(NPM_SOURCE_ASSETS_DIR "")
    set(NPM_ASSETS_DIR "")
    set(NPM_BUILD_HOMEBREW "true")
else()
    set(NPM_SOURCE_ASSETS_DIR ${SUNSHINE_SOURCE_ASSETS_DIR})
    set(NPM_ASSETS_DIR ${CMAKE_BINARY_DIR})
    set(NPM_BUILD_HOMEBREW "")
endif()

#WebUI build
find_program(NPM npm REQUIRED)

set(NPM_INSTALL_SUBCOMMAND "install")
if(EXISTS "${CMAKE_SOURCE_DIR}/package-lock.json")
    set(NPM_INSTALL_SUBCOMMAND "ci")
endif()

set(NPM_INSTALL_FLAGS "--ignore-scripts")
if (NPM_OFFLINE)
    list(APPEND NPM_INSTALL_FLAGS "--offline")
endif()

add_custom_target(web-ui ALL
        WORKING_DIRECTORY "${CMAKE_SOURCE_DIR}"
        COMMENT "Installing NPM Dependencies and Building the Web UI"
        COMMAND "$<$<BOOL:${WIN32}>:cmd;/C>" "${NPM}" ${NPM_INSTALL_SUBCOMMAND} ${NPM_INSTALL_FLAGS}
        COMMAND "${CMAKE_COMMAND}" -E env "SUNSHINE_BUILD_HOMEBREW=${NPM_BUILD_HOMEBREW}" "SUNSHINE_SOURCE_ASSETS_DIR=${NPM_SOURCE_ASSETS_DIR}" "SUNSHINE_ASSETS_DIR=${NPM_ASSETS_DIR}" "$<$<BOOL:${WIN32}>:cmd;/C>" "${NPM}" run build  # cmake-lint: disable=C0301
        COMMAND_EXPAND_LISTS
        VERBATIM)

# tests
if(BUILD_TESTS)
    add_subdirectory(tests)
endif()

# custom compile flags, must be after adding tests

set(SUNSHINE_SOURCE_PROP_DIRS "${CMAKE_SOURCE_DIR}")
if (BUILD_TESTS)
    list(APPEND SUNSHINE_SOURCE_PROP_DIRS "${CMAKE_SOURCE_DIR}/tests")
endif()

# Only translation units that include mizar_build_version.h depend on the generated header
set_source_files_properties(
        "${CMAKE_SOURCE_DIR}/src/main.cpp"
        "${CMAKE_SOURCE_DIR}/src/confighttp.cpp"
        DIRECTORY ${SUNSHINE_SOURCE_PROP_DIRS}
        PROPERTIES OBJECT_DEPENDS "${MIZAR_BUILD_VERSION_HEADER}")

# src/upnp
set_source_files_properties("${CMAKE_SOURCE_DIR}/src/upnp.cpp"
        DIRECTORY ${SUNSHINE_SOURCE_PROP_DIRS}
        PROPERTIES COMPILE_FLAGS -Wno-pedantic)

# third-party/nanors
set_source_files_properties("${CMAKE_SOURCE_DIR}/src/rswrapper.c"
        DIRECTORY ${SUNSHINE_SOURCE_PROP_DIRS}
        PROPERTIES COMPILE_FLAGS "-ftree-vectorize -funroll-loops")

# release optimization flags
string(TOUPPER "x${CMAKE_BUILD_TYPE}" BUILD_TYPE)
if("${BUILD_TYPE}" STREQUAL "XDEBUG")
    if(WIN32)
        if (NOT BUILD_TESTS)
            set_source_files_properties("${CMAKE_SOURCE_DIR}/src/nvhttp.cpp"
                    DIRECTORY "${CMAKE_SOURCE_DIR}"
                    PROPERTIES COMPILE_FLAGS -O2)
        else()
            set_source_files_properties("${CMAKE_SOURCE_DIR}/src/nvhttp.cpp"
                    DIRECTORY "${CMAKE_SOURCE_DIR}" "${CMAKE_SOURCE_DIR}/tests"
                    PROPERTIES COMPILE_FLAGS -O2)
        endif()
    endif()
else()
    add_definitions(-DNDEBUG)
endif()
