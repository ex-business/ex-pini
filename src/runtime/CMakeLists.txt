# 独立宿主与桌面共享实例、命令和工作进程装配，不把桌面 QML 模块带进独立目标。
add_library(pini_runtime STATIC entry.cpp entry.h pini_runtime.cpp pini_runtime.h)
target_link_libraries(pini_runtime PUBLIC ex_agent_chat PRIVATE ex_git_worktree ex_agent_worker)
target_compile_options(pini_runtime PRIVATE -Wall -Wextra -Wpedantic)

# 单独构建和安装，避免桌面包再携带一份静态链接的业务实现。
add_executable(pini-runtime EXCLUDE_FROM_ALL main.cpp)
target_link_libraries(pini-runtime PRIVATE pini_runtime)
if(APPLE)
    target_link_options(pini-runtime PRIVATE -Wl,-dead_strip,-dead_strip_dylibs)
endif()
add_dependencies(pini-runtime pini)
install(TARGETS pini-runtime pini RUNTIME DESTINATION bin COMPONENT PiniRuntime EXCLUDE_FROM_ALL)
