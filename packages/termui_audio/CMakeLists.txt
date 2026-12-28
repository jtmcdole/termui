cmake_minimum_required(VERSION 3.16)
project(termui_audio VERSION 0.1.0 LANGUAGES CXX C)

if(APPLE AND CMAKE_OSX_ARCHITECTURES AND NOT CMAKE_OSX_ARCHITECTURES MATCHES ";")
    set(CMAKE_SYSTEM_PROCESSOR "${CMAKE_OSX_ARCHITECTURES}")
endif()

set(PLUGIN_NAME "termui_soloud")
set(SRC_DIR "${CMAKE_CURRENT_SOURCE_DIR}/src")

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)

# Force all sub-targets (Xiph codecs and any internal SoLoud targets) to build
# strictly as position-independent static libraries with hidden visibility so
# libtermui_soloud never ships or re-exports colliding codec shared libraries.
set(BUILD_SHARED_LIBS OFF CACHE BOOL "" FORCE)
set(CMAKE_POSITION_INDEPENDENT_CODE ON CACHE BOOL "" FORCE)
set(CMAKE_C_VISIBILITY_PRESET hidden CACHE STRING "" FORCE)
set(CMAKE_CXX_VISIBILITY_PRESET hidden CACHE STRING "" FORCE)
set(CMAKE_VISIBILITY_INLINES_HIDDEN ON CACHE BOOL "" FORCE)

set(SOLOUD_DYNAMIC OFF CACHE BOOL "" FORCE)
set(SOLOUD_STATIC ON CACHE BOOL "" FORCE)

if(UNIX AND NOT APPLE)
    add_compile_options(-ffunction-sections -fdata-sections)
endif()

include(${SRC_DIR}/CMakeLists.txt)

# --- Static Xiph codec dependencies (ogg, vorbis/vorbisfile, opus, FLAC) ---
include(FetchContent)

# Keep pre-3.5 Xiph CMakeLists working on CMake 4.0+ and force CMP0063=NEW
# on both CMake 3.x and 4.x so static Xiph targets honor C_VISIBILITY_PRESET=hidden
# (critical on macOS Mach-O where -Wl,--exclude-libs,ALL does not exist).
set(CMAKE_POLICY_VERSION_MINIMUM 3.5)
set(CMAKE_POLICY_DEFAULT_CMP0063 NEW)
set(CMAKE_POLICY_DEFAULT_CMP0077 NEW)

if(CMAKE_VERSION VERSION_GREATER_EQUAL "3.24")
    set(_TERMUI_FETCH_TIMESTAMP DOWNLOAD_EXTRACT_TIMESTAMP TRUE)
else()
    set(_TERMUI_FETCH_TIMESTAMP "")
endif()

set(BUILD_TESTING OFF CACHE BOOL "" FORCE)
set(BUILD_FRAMEWORK OFF CACHE BOOL "" FORCE)
set(INSTALL_DOCS OFF CACHE BOOL "" FORCE)
set(INSTALL_PKG_CONFIG_MODULE OFF CACHE BOOL "" FORCE)
set(INSTALL_CMAKE_PACKAGE_MODULE OFF CACHE BOOL "" FORCE)

FetchContent_Declare(
    ogg
    URL https://github.com/xiph/ogg/archive/db5c7a49ce7ebda47b15b78471e78fb7f2483e22.tar.gz
    URL_HASH SHA256=d34fdd3b0d06d7ab3222299f517472c29e0367e220e182c69906e05e53f7e4ea
    ${_TERMUI_FETCH_TIMESTAMP}
)
FetchContent_MakeAvailable(ogg)

FetchContent_Declare(
    vorbis
    URL https://github.com/xiph/vorbis/archive/84c023699cdf023a32fa4ded32019f194afcdad0.tar.gz
    URL_HASH SHA256=97cfed8b9acb13bf7ec7410b6f303b69c312fc17a009298e9b8a7356cfe8ce7f
    ${_TERMUI_FETCH_TIMESTAMP}
)
FetchContent_MakeAvailable(vorbis)

set(OPUS_BUILD_SHARED_LIBRARY OFF CACHE BOOL "" FORCE)
set(OPUS_BUILD_TESTING OFF CACHE BOOL "" FORCE)
set(OPUS_BUILD_PROGRAMS OFF CACHE BOOL "" FORCE)
set(OPUS_BUILD_FRAMEWORK OFF CACHE BOOL "" FORCE)
set(OPUS_CUSTOM_MODES ON CACHE BOOL "" FORCE)
set(OPUS_INSTALL_PKG_CONFIG_MODULE OFF CACHE BOOL "" FORCE)
set(OPUS_INSTALL_CMAKE_CONFIG_MODULE OFF CACHE BOOL "" FORCE)
set(OPUS_STACK_PROTECTOR OFF CACHE BOOL "" FORCE)

FetchContent_Declare(
    opus
    URL https://github.com/xiph/opus/archive/c79a9bd1dd2898cd57bb793e037d58c937555c2c.tar.gz
    URL_HASH SHA256=841f496a7021f2d6eddca4dd85ddd8fd47e1507c7c55dd8c145e4611f36dc101
    ${_TERMUI_FETCH_TIMESTAMP}
)
FetchContent_MakeAvailable(opus)

# Prevent Opus from marking symbols visibility("default") in static builds
# (matters especially on Mach-O where --exclude-libs is unavailable).
target_compile_definitions(opus PRIVATE "OPUS_EXPORT=")

set(BUILD_CXXLIBS OFF CACHE BOOL "" FORCE)
set(BUILD_PROGRAMS OFF CACHE BOOL "" FORCE)
set(BUILD_EXAMPLES OFF CACHE BOOL "" FORCE)
set(BUILD_DOCS OFF CACHE BOOL "" FORCE)
set(INSTALL_MANPAGES OFF CACHE BOOL "" FORCE)
set(INSTALL_PKGCONFIG_MODULES OFF CACHE BOOL "" FORCE)
set(INSTALL_CMAKE_CONFIG_MODULE OFF CACHE BOOL "" FORCE)
set(WITH_OGG ON CACHE BOOL "" FORCE)

FetchContent_Declare(
    flac
    URL https://github.com/xiph/flac/archive/9547dbc2ddfca06a70ea937dbb605bbe78ea5f90.tar.gz
    URL_HASH SHA256=fd6dcb11eee19c3833625818b7af70d391066814e7a50a8cd6df68998e2eb190
    ${_TERMUI_FETCH_TIMESTAMP}
)
FetchContent_MakeAvailable(flac)

# Ensure FLAC itself and all consumers compile with FLAC__NO_DLL so FLAC_API
# never expands to visibility("default") or __declspec(dllimport/dllexport).
target_compile_definitions(FLAC PUBLIC FLAC__NO_DLL)

foreach(_xiph_target ogg vorbis vorbisfile opus FLAC)
    if(TARGET ${_xiph_target})
        set_target_properties(${_xiph_target} PROPERTIES
            POSITION_INDEPENDENT_CODE ON
            C_VISIBILITY_PRESET hidden
            CXX_VISIBILITY_PRESET hidden
            VISIBILITY_INLINES_HIDDEN ON
        )
    endif()
endforeach()

# Stage Opus public headers under xiph_include/opus/ so `#include <opus/opus.h>`
# resolves identically across all platforms without relying on symlinks.
set(_TERMUI_OPUS_INCLUDE_STAGE "${CMAKE_CURRENT_BINARY_DIR}/xiph_include/opus")
file(MAKE_DIRECTORY "${_TERMUI_OPUS_INCLUDE_STAGE}")
file(GLOB _TERMUI_OPUS_HEADERS "${opus_SOURCE_DIR}/include/*.h")
file(COPY ${_TERMUI_OPUS_HEADERS} DESTINATION "${_TERMUI_OPUS_INCLUDE_STAGE}")

# --- Single shared library exporting only termui_audio's C ABI ---
add_library(${PLUGIN_NAME} SHARED ${PLUGIN_SOURCES})

target_compile_definitions(${PLUGIN_NAME} PRIVATE
    WITH_MINIAUDIO
    MA_NO_PULSEAUDIO
    NOMINMAX
    FLAC__NO_DLL
    "OPUS_EXPORT="
)

target_include_directories(${PLUGIN_NAME} PRIVATE
    "${SRC_DIR}"
    "${SRC_DIR}/soloud/include"
    "${SRC_DIR}/soloud/src"
    "${SRC_DIR}/pffft"
    "${CMAKE_CURRENT_BINARY_DIR}/xiph_include"
)

target_link_libraries(${PLUGIN_NAME} PRIVATE
    Vorbis::vorbisfile
    Vorbis::vorbis
    FLAC::FLAC
    Opus::opus
    Ogg::ogg
    ${LINK_LIBRARIES}
)

set_target_properties(${PLUGIN_NAME} PROPERTIES
    C_VISIBILITY_PRESET hidden
    CXX_VISIBILITY_PRESET hidden
    VISIBILITY_INLINES_HIDDEN ON
    WINDOWS_EXPORT_ALL_SYMBOLS OFF
)

if(UNIX AND NOT APPLE)
    target_link_options(${PLUGIN_NAME} PRIVATE
        -Wl,--exclude-libs,ALL
        -Wl,--gc-sections
    )
    set_target_properties(${PLUGIN_NAME} PROPERTIES
        BUILD_RPATH "$ORIGIN"
        INSTALL_RPATH "$ORIGIN"
    )
elseif(APPLE)
    target_link_options(${PLUGIN_NAME} PRIVATE
        -Wl,-dead_strip
    )
endif()
