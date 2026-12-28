cmake_minimum_required(VERSION 3.16)
project(remaster_cdi LANGUAGES CXX)

set(CMAKE_CXX_STANDARD 20)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_CXX_EXTENSIONS OFF)

add_executable(remaster_cdi
    src/main.cpp
)

if(MSVC)
    target_compile_options(remaster_cdi PRIVATE /O2 /W4 /utf-8 /fp:fast)
    target_compile_definitions(remaster_cdi PRIVATE _USE_MATH_DEFINES NOMINMAX)
else()
    target_compile_options(remaster_cdi PRIVATE -O3 -Wall -Wextra -pthread)
    target_link_libraries(remaster_cdi PRIVATE pthread)
endif()
