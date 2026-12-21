# 内置插件自行维护源码贡献；宿主保留 QML 类型注册以兼容既有 URI。
list(APPEND EX_BUILTIN_PLUGIN_SOURCES
    "${CMAKE_CURRENT_LIST_DIR}/control_host.h"
    "${CMAKE_CURRENT_LIST_DIR}/control_host.cpp"
    "${CMAKE_CURRENT_LIST_DIR}/core_commands.cpp"
    "${CMAKE_CURRENT_LIST_DIR}/design_sync.cpp"
    "${CMAKE_CURRENT_LIST_DIR}/skill_commands.cpp"
    "${CMAKE_CURRENT_LIST_DIR}/automation_service.h"
    "${CMAKE_CURRENT_LIST_DIR}/automation_service.cpp"
)
