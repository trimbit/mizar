#
# Loads FFmpeg pre-compiled binaries from pinned GitHub releases or a user-specified path
#
include_guard(GLOBAL)

# ffmpeg pre-compiled binaries
if(NOT DEFINED FFMPEG_PREPARED_BINARIES)
    # Determine download location
    set(FFMPEG_DOWNLOAD_DIR "${CMAKE_BINARY_DIR}/_deps")

    # Pinned GitHub release tag and verified SHA256 checksums
    set(FFMPEG_GITHUB_REPO "LizardByte/build-deps")
    set(FFMPEG_RELEASE_TAG "v2026.1207.15500")
    set(FFMPEG_RELEASE_URL "https://github.com/${FFMPEG_GITHUB_REPO}/releases/download/${FFMPEG_RELEASE_TAG}")
    set(FFMPEG_VERSION_DIR "${FFMPEG_DOWNLOAD_DIR}/ffmpeg-${FFMPEG_RELEASE_TAG}")
    set(FFMPEG_ARCHIVE_NAME "${CMAKE_SYSTEM_NAME}-${CMAKE_SYSTEM_PROCESSOR}-ffmpeg.tar.gz")
    message(STATUS "Using pinned FFmpeg from ${FFMPEG_GITHUB_REPO} tag: ${FFMPEG_RELEASE_TAG}")

    # Set extraction directory isolated by both release tag and archive name
    string(REGEX REPLACE "\\.tar\\.gz$" "" FFMPEG_ARCHIVE_STEM "${FFMPEG_ARCHIVE_NAME}")
    set(FFMPEG_EXTRACT_DIR "${FFMPEG_VERSION_DIR}/${FFMPEG_ARCHIVE_STEM}")
    set(FFMPEG_PREPARED_BINARIES "${FFMPEG_EXTRACT_DIR}/ffmpeg")
    set(FFMPEG_STAMP_FILE "${FFMPEG_EXTRACT_DIR}/.ffmpeg-extracted.stamp")

    # Set the archive filename based on architecture
    set(FFMPEG_ARCHIVE_PATH "${FFMPEG_VERSION_DIR}/${FFMPEG_ARCHIVE_NAME}")
    set(FFMPEG_DOWNLOAD_URL "${FFMPEG_RELEASE_URL}/${FFMPEG_ARCHIVE_NAME}")

    if(FFMPEG_ARCHIVE_NAME STREQUAL "Darwin-arm64-ffmpeg.tar.gz")
        set(FFMPEG_EXPECTED_SHA256 "b0f936d78f0dc3b1436d1269d1d111a317d1998a7e037b86f86b4421d3b6d413")
    elseif(FFMPEG_ARCHIVE_NAME STREQUAL "Darwin-x86_64-ffmpeg.tar.gz")
        set(FFMPEG_EXPECTED_SHA256 "eaea446013ab6e03ae5956589b51684f1273ae35ad927a07c7cbc84f59e07a57")
    else()
        message(FATAL_ERROR "No pinned SHA256 configured for FFmpeg archive '${FFMPEG_ARCHIVE_NAME}' (tag ${FFMPEG_RELEASE_TAG}). Provide -DFFMPEG_PREPARED_BINARIES=<path> or pin its SHA256.")
    endif()

    set(_FFMPEG_EXPECTED_STAMP "${FFMPEG_RELEASE_TAG}:${FFMPEG_ARCHIVE_NAME}:${FFMPEG_EXPECTED_SHA256}")
    set(_FFMPEG_CACHE_VALID FALSE)
    if(EXISTS "${FFMPEG_PREPARED_BINARIES}/lib/libavcodec.a" AND EXISTS "${FFMPEG_STAMP_FILE}")
        file(READ "${FFMPEG_STAMP_FILE}" _FFMPEG_ACTUAL_STAMP)
        string(STRIP "${_FFMPEG_ACTUAL_STAMP}" _FFMPEG_ACTUAL_STAMP)
        if(_FFMPEG_ACTUAL_STAMP STREQUAL "${_FFMPEG_EXPECTED_STAMP}")
            set(_FFMPEG_CACHE_VALID TRUE)
        else()
            message(STATUS "Extracted FFmpeg stamp mismatch at ${FFMPEG_EXTRACT_DIR}; re-extracting.")
        endif()
    endif()

    # Check if already downloaded and extracted for this exact release tag, archive, and digest
    if(NOT _FFMPEG_CACHE_VALID)
        set(_FFMPEG_NEED_DOWNLOAD TRUE)
        if(EXISTS "${FFMPEG_ARCHIVE_PATH}")
            file(SHA256 "${FFMPEG_ARCHIVE_PATH}" _FFMPEG_CACHED_SHA256)
            if(_FFMPEG_CACHED_SHA256 STREQUAL "${FFMPEG_EXPECTED_SHA256}")
                message(STATUS "Using verified cached FFmpeg archive at ${FFMPEG_ARCHIVE_PATH}")
                set(_FFMPEG_NEED_DOWNLOAD FALSE)
            else()
                message(WARNING "Cached FFmpeg archive SHA256 mismatch at ${FFMPEG_ARCHIVE_PATH}; re-downloading.")
                file(REMOVE "${FFMPEG_ARCHIVE_PATH}")
            endif()
        endif()

        if(_FFMPEG_NEED_DOWNLOAD)
            message(STATUS "Downloading FFmpeg binaries from ${FFMPEG_DOWNLOAD_URL}")

            # Download the archive with SHA256 integrity verification
            file(DOWNLOAD
                "${FFMPEG_DOWNLOAD_URL}"
                "${FFMPEG_ARCHIVE_PATH}"
                EXPECTED_HASH "SHA256=${FFMPEG_EXPECTED_SHA256}"
                SHOW_PROGRESS
                STATUS FFMPEG_DOWNLOAD_STATUS
                TIMEOUT 300
            )

            # Check download status
            list(GET FFMPEG_DOWNLOAD_STATUS 0 FFMPEG_DOWNLOAD_STATUS_CODE)
            list(GET FFMPEG_DOWNLOAD_STATUS 1 FFMPEG_DOWNLOAD_STATUS_MESSAGE)

            if(NOT FFMPEG_DOWNLOAD_STATUS_CODE EQUAL 0)
                file(REMOVE "${FFMPEG_ARCHIVE_PATH}")
                message(FATAL_ERROR "Failed to download or verify FFmpeg binaries: ${FFMPEG_DOWNLOAD_STATUS_MESSAGE}")
            endif()
        endif()

        # Extract the archive into a clean version+archive isolated directory
        file(REMOVE_RECURSE "${FFMPEG_EXTRACT_DIR}")
        file(MAKE_DIRECTORY "${FFMPEG_EXTRACT_DIR}")
        message(STATUS "Extracting FFmpeg binaries to ${FFMPEG_EXTRACT_DIR}")
        file(ARCHIVE_EXTRACT  # cmake-lint: disable=E1126
            INPUT "${FFMPEG_ARCHIVE_PATH}"
            DESTINATION "${FFMPEG_EXTRACT_DIR}"
        )

        # Verify extraction
        if(NOT EXISTS "${FFMPEG_PREPARED_BINARIES}/lib/libavcodec.a")
            file(REMOVE_RECURSE "${FFMPEG_EXTRACT_DIR}")
            message(FATAL_ERROR "FFmpeg extraction failed or unexpected directory structure")
        endif()

        file(WRITE "${FFMPEG_STAMP_FILE}" "${_FFMPEG_EXPECTED_STAMP}\n")
        message(STATUS "FFmpeg binaries successfully downloaded, verified, and extracted")
    else()
        message(STATUS "Using existing FFmpeg binaries at ${FFMPEG_PREPARED_BINARIES}")
    endif()

    # Set FFmpeg libraries
    if(EXISTS "${FFMPEG_PREPARED_BINARIES}/lib/libhdr10plus.a")
        set(HDR10_PLUS_LIBRARY "${FFMPEG_PREPARED_BINARIES}/lib/libhdr10plus.a")
    endif()
    if(EXISTS "${FFMPEG_PREPARED_BINARIES}/lib/libswresample.a")
        set(SWRESAMPLE_LIBRARY "${FFMPEG_PREPARED_BINARIES}/lib/libswresample.a")
    endif()
    if(EXISTS "${FFMPEG_PREPARED_BINARIES}/lib/libdav1d.a")
        set(DAV1D_LIBRARY "${FFMPEG_PREPARED_BINARIES}/lib/libdav1d.a")
    endif()

    set(FFMPEG_LIBRARIES
        "${FFMPEG_PREPARED_BINARIES}/lib/libavcodec.a"
        ${SWRESAMPLE_LIBRARY}
        "${FFMPEG_PREPARED_BINARIES}/lib/libswscale.a"
        "${FFMPEG_PREPARED_BINARIES}/lib/libavutil.a"
        "${FFMPEG_PREPARED_BINARIES}/lib/libcbs.a"
        ${DAV1D_LIBRARY}
        "${FFMPEG_PREPARED_BINARIES}/lib/libSvtAv1Enc.a"
        "${FFMPEG_PREPARED_BINARIES}/lib/libx264.a"
        "${FFMPEG_PREPARED_BINARIES}/lib/libx265.a"
        ${HDR10_PLUS_LIBRARY}
    )
else()
    # User provided FFMPEG_PREPARED_BINARIES path
    message(STATUS "Using user-specified FFmpeg binaries at ${FFMPEG_PREPARED_BINARIES}")
    if(NOT EXISTS "${FFMPEG_PREPARED_BINARIES}/lib/libavcodec.a")
        message(FATAL_ERROR "User-specified FFMPEG_PREPARED_BINARIES is missing lib/libavcodec.a: ${FFMPEG_PREPARED_BINARIES}")
    endif()

    # Set base FFmpeg libraries (always required)
    set(FFMPEG_LIBRARIES
        "${FFMPEG_PREPARED_BINARIES}/lib/libavcodec.a"
        "${FFMPEG_PREPARED_BINARIES}/lib/libswscale.a"
        "${FFMPEG_PREPARED_BINARIES}/lib/libavutil.a"
        "${FFMPEG_PREPARED_BINARIES}/lib/libcbs.a"
    )

    # Add optional libraries if they exist (e.g., from prebuilt packages)
    if(EXISTS "${FFMPEG_PREPARED_BINARIES}/lib/libswresample.a")
        list(APPEND FFMPEG_LIBRARIES "${FFMPEG_PREPARED_BINARIES}/lib/libswresample.a")
    endif()
    if(EXISTS "${FFMPEG_PREPARED_BINARIES}/lib/libdav1d.a")
        list(APPEND FFMPEG_LIBRARIES "${FFMPEG_PREPARED_BINARIES}/lib/libdav1d.a")
    endif()
    if(EXISTS "${FFMPEG_PREPARED_BINARIES}/lib/libSvtAv1Enc.a")
        list(APPEND FFMPEG_LIBRARIES "${FFMPEG_PREPARED_BINARIES}/lib/libSvtAv1Enc.a")
    endif()
    if(EXISTS "${FFMPEG_PREPARED_BINARIES}/lib/libx264.a")
        list(APPEND FFMPEG_LIBRARIES "${FFMPEG_PREPARED_BINARIES}/lib/libx264.a")
    endif()
    if(EXISTS "${FFMPEG_PREPARED_BINARIES}/lib/libx265.a")
        list(APPEND FFMPEG_LIBRARIES "${FFMPEG_PREPARED_BINARIES}/lib/libx265.a")
    endif()
    if(EXISTS "${FFMPEG_PREPARED_BINARIES}/lib/libhdr10plus.a")
        list(APPEND FFMPEG_LIBRARIES "${FFMPEG_PREPARED_BINARIES}/lib/libhdr10plus.a")
    endif()
endif()

set(FFMPEG_INCLUDE_DIRS "${FFMPEG_PREPARED_BINARIES}/include")
