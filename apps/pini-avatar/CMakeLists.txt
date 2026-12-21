cmake_minimum_required(VERSION 3.24)
project(PiniAvatar LANGUAGES CXX)
if(NOT APPLE)
    message(FATAL_ERROR "当前 Metal 渲染器仅支持 macOS")
endif()
enable_language(OBJCXX)
set(CMAKE_CXX_STANDARD 20)
set(CMAKE_OBJCXX_STANDARD 20)
find_package(Qt6 6.5 REQUIRED COMPONENTS Core Gui)
find_package(Python3 3.9 REQUIRED COMPONENTS Interpreter)
# GLB 只在构建阶段转换，运行时无需安装 Python 或 Blender。
set(scene "${CMAKE_CURRENT_BINARY_DIR}/Pini.mesh")
add_custom_command(OUTPUT "${scene}" "${CMAKE_CURRENT_BINARY_DIR}/model.h"
    COMMAND Python3::Interpreter "${CMAKE_CURRENT_SOURCE_DIR}/pack_model.py"
        "${CMAKE_CURRENT_SOURCE_DIR}/scene/Pini.glb" "${CMAKE_CURRENT_BINARY_DIR}"
    DEPENDS pack_model.py scene/Pini.glb VERBATIM)
set_source_files_properties("${scene}" PROPERTIES MACOSX_PACKAGE_LOCATION Resources)
add_library(avatar_motion STATIC behavior.cpp blend.cpp gaze.cpp motion.cpp skeleton.cpp "${CMAKE_CURRENT_BINARY_DIR}/model.h")
target_include_directories(avatar_motion PUBLIC "${CMAKE_CURRENT_BINARY_DIR}")
target_link_libraries(avatar_motion PUBLIC Qt6::Gui)
add_executable(PiniAvatar MACOSX_BUNDLE main.cpp interaction.cpp picking.cpp controls.cpp "${scene}" metal_renderer.mm)
target_compile_options(PiniAvatar PRIVATE "$<$<COMPILE_LANGUAGE:OBJCXX>:-fobjc-arc>")
target_link_libraries(PiniAvatar PRIVATE avatar_motion Qt6::Gui Qt6::Core
    "-framework AppKit" "-framework Metal" "-framework QuartzCore")
set_target_properties(PiniAvatar PROPERTIES MACOSX_BUNDLE_GUI_IDENTIFIER com.exbusiness.piniavatar
    MACOSX_BUNDLE_BUNDLE_NAME "Pini Avatar")
qt_add_resources(PiniAvatar scene PREFIX "/" FILES scene/actor.metal)
install(TARGETS PiniAvatar BUNDLE DESTINATION .)
