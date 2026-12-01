cmake_minimum_required(VERSION 3.21)
project(SpoofModule)

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)

add_compile_options(-Os -flto -ffunction-sections -fdata-sections)
# Nothing is exported except what zygisk.hpp marks visibility("default"): the two entry
# points. Fewer symbols in .dynsym is less to read for whoever opens the library, and
# --icf=all folds identical code. Deliberately NOT here: -z norelro (hardening).
add_compile_options(-fvisibility=hidden -fvisibility-inlines-hidden)
# No exceptions and no RTTI: nothing in the module throws any more (std::sto* went away with
# the JSON header), and this is where .eh_frame/.gcc_except_table (~60 KB) come from.
add_compile_options(-fno-exceptions -fno-rtti -fno-unwind-tables -fno-asynchronous-unwind-tables)
add_link_options(-flto -Wl,--gc-sections -Wl,--icf=all)


if(NOT DEBUG)
    add_compile_options(-g0 -DNDEBUG)
    add_link_options(-s)
endif()

set(ZYGISK_SOURCES
    spoof_module.cpp
    prop_virtualizer.cpp
    atexit.cpp
)

add_library(spoof SHARED ${ZYGISK_SOURCES})

find_library(log-lib log)

include_directories(${CMAKE_SOURCE_DIR})

target_link_libraries(spoof ${log-lib})

set_target_properties(spoof PROPERTIES
    LINK_FLAGS "-Wl,--exclude-libs,ALL"
)

# RKP component: a separate Zygisk module, staged next to the TOPG module sources so that it
# is packaged under tee/rkp-module/ and installed on demand by tee_rkp_module.sh.
add_library(rkp SHARED rkp_module.cpp atexit.cpp)

target_link_libraries(rkp ${log-lib})

set_target_properties(rkp PROPERTIES
    LINK_FLAGS "-Wl,--exclude-libs,ALL"
)

set(RKP_STAGE "${CMAKE_SOURCE_DIR}/../module/tee/rkp-module/zygisk")
add_custom_command(TARGET rkp POST_BUILD
    COMMAND ${CMAKE_COMMAND} -E make_directory "${RKP_STAGE}"
    COMMAND ${CMAKE_COMMAND} -E copy "$<TARGET_FILE:rkp>" "${RKP_STAGE}/${ANDROID_ABI}.so"
)
