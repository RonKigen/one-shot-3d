cmake_minimum_required(VERSION 3.22)
project(scanner VERSION 1.0.0 LANGUAGES CXX)

# C++17 required for std::filesystem, constexpr if
set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_CXX_EXTENSIONS OFF)

# Platform detection
if(ANDROID)
    set(PLATFORM_ANDROID TRUE)
elseif(IOS)
    set(PLATFORM_IOS TRUE)
endif()

# ============================================================================
# Compiler Flags: Production Optimization
# ============================================================================

if(CMAKE_BUILD_TYPE STREQUAL "Release" OR CMAKE_BUILD_TYPE STREQUAL "")
    if(PLATFORM_ANDROID)
        # Android: Aggressive optimization for ARM
        set(CMAKE_CXX_FLAGS "${CMAKE_CXX_FLAGS} -O3 -ffast-math -ftree-vectorize")
        set(CMAKE_CXX_FLAGS "${CMAKE_CXX_FLAGS} -fomit-frame-pointer -fno-exceptions")
        
        # Enable NEON if available
        if(ANDROID_ABI MATCHES "armeabi-v7a" OR ANDROID_ABI MATCHES "arm64-v8a")
            set(CMAKE_CXX_FLAGS "${CMAKE_CXX_FLAGS} -mfpu=neon")
        endif()
        
        # OpenMP for parallel processing
        find_package(OpenMP)
        if(OpenMP_CXX_FOUND)
            set(CMAKE_CXX_FLAGS "${CMAKE_CXX_FLAGS} -fopenmp")
        endif()
        
    elseif(PLATFORM_IOS)
        # iOS: Optimize for Apple Silicon + Intel
        set(CMAKE_CXX_FLAGS "${CMAKE_CXX_FLAGS} -O3 -ffast-math")
        set(CMAKE_CXX_FLAGS "${CMAKE_CXX_FLAGS} -fno-exceptions -stdlib=libc++")
        
        # iOS doesn't support OpenMP; use GCD instead
        add_definitions(-DUSE_GCD=1)
        
    else()
        # Desktop/Windows: Generic optimizations
        set(CMAKE_CXX_FLAGS "${CMAKE_CXX_FLAGS} -O3 -ffast-math")
    endif()
endif()

# ============================================================================
# Source Files
# ============================================================================

set(SCANNER_SOURCES
    ${CMAKE_CURRENT_SOURCE_DIR}/src/scanner.cpp
)

set(SCANNER_HEADERS
    ${CMAKE_CURRENT_SOURCE_DIR}/include/scanner.h
)

# ============================================================================
# Library Target
# ============================================================================

add_library(scanner SHARED
    ${SCANNER_SOURCES}
    ${SCANNER_HEADERS}
)

target_include_directories(scanner
    PUBLIC
        ${CMAKE_CURRENT_SOURCE_DIR}/include
    PRIVATE
        ${CMAKE_CURRENT_SOURCE_DIR}/src
)

# ============================================================================
# Platform-Specific Configuration
# ============================================================================

if(PLATFORM_ANDROID)
    # Android: Static libc++ to avoid ABI issues across devices
    target_link_libraries(scanner PRIVATE
        -static-libstdc++
        log  # Android logging
    )
    
    # Strip symbols in release
    if(CMAKE_BUILD_TYPE STREQUAL "Release")
        set_target_properties(scanner PROPERTIES
            LINK_FLAGS "-s"  # Strip symbols
        )
    endif()
    
    # Reduce binary size
    set(CMAKE_SHARED_LINKER_FLAGS "${CMAKE_SHARED_LINKER_FLAGS} -Wl,--gc-sections")
    
elseif(PLATFORM_IOS)
    # iOS: Framework settings
    set_target_properties(scanner PROPERTIES
        FRAMEWORK TRUE
        FRAMEWORK_VERSION A
        MACOSX_FRAMEWORK_IDENTIFIER com.oneshot3d.scanner
        VERSION ${PROJECT_VERSION}
        SOVERSION 1
        PUBLIC_HEADER "${SCANNER_HEADERS}"
        XCODE_ATTRIBUTE_CODE_SIGN_IDENTITY "iPhone Developer"
        XCODE_ATTRIBUTE_INSTALL_PATH "@rpath"
        XCODE_ATTRIBUTE_SKIP_INSTALL "NO"
        XCODE_ATTRIBUTE_DYLIB_INSTALL_NAME_BASE "@rpath"
    )
    
    # iOS deployment target
    set_target_properties(scanner PROPERTIES
        XCODE_ATTRIBUTE_IPHONEOS_DEPLOYMENT_TARGET "12.0"
    )
    
endif()

# ============================================================================
# Installation
# ============================================================================

if(PLATFORM_ANDROID)
    # Android: Install to jniLibs
    install(TARGETS scanner
        LIBRARY DESTINATION ${CMAKE_INSTALL_PREFIX}/lib/${ANDROID_ABI}
    )
    
elseif(PLATFORM_IOS)
    # iOS: Install as framework
    install(TARGETS scanner
        FRAMEWORK DESTINATION ${CMAKE_INSTALL_PREFIX}
        PUBLIC_HEADER DESTINATION ${CMAKE_INSTALL_PREFIX}/Headers
    )
    
endif()

# ============================================================================
# Build Information
# ============================================================================

message(STATUS "==============================================")
message(STATUS "One-Shot 3D Scanner - Native Build Config")
message(STATUS "==============================================")
message(STATUS "Platform: ${CMAKE_SYSTEM_NAME}")
message(STATUS "Build Type: ${CMAKE_BUILD_TYPE}")
message(STATUS "C++ Standard: ${CMAKE_CXX_STANDARD}")

if(PLATFORM_ANDROID)
    message(STATUS "Android ABI: ${ANDROID_ABI}")
    message(STATUS "Android Platform: ${ANDROID_PLATFORM}")
    if(OpenMP_CXX_FOUND)
        message(STATUS "OpenMP: Enabled")
    else()
        message(STATUS "OpenMP: Disabled")
    endif()
elseif(PLATFORM_IOS)
    message(STATUS "iOS Deployment Target: 12.0+")
endif()

message(STATUS "==============================================")
