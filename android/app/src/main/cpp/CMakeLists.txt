cmake_minimum_required(VERSION 3.22.1)
project("pokevault_native" LANGUAGES C CXX)

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)

add_library(
    pokevault_native
    SHARED
    pokevault_native.cpp
)

target_include_directories(
    pokevault_native
    PRIVATE
    ${CMAKE_CURRENT_SOURCE_DIR}
)

find_library(log-lib log)
find_library(android-lib android)
find_library(jnigraphics-lib jnigraphics)
find_library(dl-lib dl)
find_library(opensles-lib OpenSLES)

target_link_libraries(
    pokevault_native
    ${log-lib}
    ${android-lib}
    ${jnigraphics-lib}
    ${dl-lib}
    ${opensles-lib}
)
