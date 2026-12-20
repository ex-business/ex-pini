# 完整宿主负责工作台存储及历史插件，核心不链接该目标。
add_library(pini_runtime STATIC desktop/server.cpp entry.cpp entry.h pini_runtime.cpp pini_runtime.h)
target_link_libraries(pini_runtime PUBLIC ex_agent_chat PRIVATE ex_git_worktree)
target_compile_options(pini_runtime PRIVATE -Wall -Wextra -Wpedantic)
add_executable(pini-workbench-host EXCLUDE_FROM_ALL main.cpp)
target_link_libraries(pini-workbench-host PRIVATE pini_runtime)
if(APPLE)
    target_link_options(pini-workbench-host PRIVATE -Wl,-dead_strip,-dead_strip_dylibs)
endif()

# JS 只在单独的插件进程内解释，能力授权和预算仍由调用方控制。
add_executable(pini-plugin-host plugin_main.cpp ../plugins/code_plugins/script_worker.cpp
    ../plugins/code_plugins/script_worker.h)
target_link_libraries(pini-plugin-host PRIVATE ex_agent_ipc Qt6::Qml)
qt_add_resources(pini-plugin-host plugin_sdk PREFIX "/pini/sdk" BASE sdk FILES sdk/ex-sdk.js)
install(FILES sdk/ex-sdk.d.ts DESTINATION share/pini/sdk COMPONENT PiniRuntime EXCLUDE_FROM_ALL)
add_executable(pini-image-probe image_main.cpp)
target_link_libraries(pini-image-probe PRIVATE Qt6::Gui)
add_dependencies(pini-runtime pini-workbench-host pini-plugin-host pini-image-probe pini)
install(TARGETS pini-workbench-host pini-plugin-host pini-image-probe pini
        RUNTIME DESTINATION bin COMPONENT PiniRuntime EXCLUDE_FROM_ALL)
if(APPLE)
    foreach(helper pini-workbench-host pini-runtime pini-plugin-host pini-image-probe)
        set_target_properties(${helper} PROPERTIES BUILD_RPATH "@executable_path/../Frameworks" INSTALL_RPATH "@executable_path/../Frameworks")
    endforeach()
endif()
