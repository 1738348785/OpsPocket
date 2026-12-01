cmake_minimum_required(VERSION 3.16)
project(opspocket_ssh LANGUAGES C CXX)

set(CMAKE_POSITION_INDEPENDENT_CODE ON)
set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)

# Prebuilt OpenSSL 3.5 LTS static crypto library per HarmonyOS ABI
set(OPENSSL_PREBUILT_ROOT "${CMAKE_CURRENT_SOURCE_DIR}/third_party/openssl/${OHOS_ARCH}")
if(NOT EXISTS "${OPENSSL_PREBUILT_ROOT}/lib/libcrypto.a")
    message(FATAL_ERROR "Missing prebuilt OpenSSL static library for OHOS_ARCH=${OHOS_ARCH}: ${OPENSSL_PREBUILT_ROOT}")
endif()

set(OPENSSL_ROOT_DIR "${OPENSSL_PREBUILT_ROOT}" CACHE PATH "" FORCE)
set(OPENSSL_USE_STATIC_LIBS TRUE CACHE BOOL "" FORCE)
set(OPENSSL_INCLUDE_DIR "${OPENSSL_PREBUILT_ROOT}/include" CACHE PATH "" FORCE)
set(OPENSSL_CRYPTO_LIBRARY "${OPENSSL_PREBUILT_ROOT}/lib/libcrypto.a" CACHE FILEPATH "" FORCE)
# Prevent host pkg-config (e.g. Strawberry Perl on Windows) from polluting OHOS cross-compile
set(PKG_CONFIG_EXECUTABLE "${CMAKE_CURRENT_BINARY_DIR}/_disabled_pkg_config" CACHE FILEPATH "" FORCE)
set(ENV{PKG_CONFIG_LIBDIR} "${CMAKE_CURRENT_BINARY_DIR}/_empty_pkgconfig")
set(ENV{PKG_CONFIG_PATH} "")
list(APPEND CMAKE_FIND_ROOT_PATH "${OPENSSL_PREBUILT_ROOT}")
find_package(OpenSSL REQUIRED)

# libssh2 1.11.1 static build backed by OpenSSL 3.5 (enables Ed25519 / Curve25519 / AES-GCM / ChaCha20)
set(CRYPTO_BACKEND "OpenSSL" CACHE STRING "" FORCE)
set(BUILD_SHARED_LIBS OFF CACHE BOOL "" FORCE)
set(BUILD_STATIC_LIBS ON CACHE BOOL "" FORCE)
set(BUILD_EXAMPLES OFF CACHE BOOL "" FORCE)
set(BUILD_TESTING OFF CACHE BOOL "" FORCE)
set(ENABLE_ZLIB_COMPRESSION ON CACHE BOOL "" FORCE)
set(LIBSSH2_DISABLE_INSTALL ON CACHE BOOL "" FORCE)
add_subdirectory(third_party/libssh2)

add_library(opspocket_ssh SHARED
    ssh_native.cpp
    local_tools_native.cpp
)

target_include_directories(opspocket_ssh PRIVATE
    "${CMAKE_CURRENT_SOURCE_DIR}"
    "${CMAKE_CURRENT_SOURCE_DIR}/third_party/libssh2/include"
    "${OPENSSL_INCLUDE_DIR}"
)

target_link_options(opspocket_ssh PRIVATE
    -Wl,--gc-sections
)

target_link_libraries(opspocket_ssh PUBLIC
    libssh2_static
    OpenSSL::Crypto
    libace_napi.z.so
    libhilog_ndk.z.so
    z
)
