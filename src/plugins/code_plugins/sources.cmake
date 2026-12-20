# 内置插件自行维护源码贡献；宿主保留 QML 类型注册以兼容既有 URI。
list(APPEND EX_BUILTIN_PLUGIN_SOURCES
    "${CMAKE_CURRENT_LIST_DIR}/git_acquisition.h"
    "${CMAKE_CURRENT_LIST_DIR}/git_acquisition.cpp"
    "${CMAKE_CURRENT_LIST_DIR}/acquisition.h"
    "${CMAKE_CURRENT_LIST_DIR}/acquisition.cpp"
    "${CMAKE_CURRENT_LIST_DIR}/package.h"
    "${CMAKE_CURRENT_LIST_DIR}/package.cpp"
    "${CMAKE_CURRENT_LIST_DIR}/worker_session.h"
    "${CMAKE_CURRENT_LIST_DIR}/worker_session.cpp"
    "${CMAKE_CURRENT_LIST_DIR}/ui_session.h"
    "${CMAKE_CURRENT_LIST_DIR}/ui_session.cpp"
    "${CMAKE_CURRENT_LIST_DIR}/resource_budget.cpp"
    "${CMAKE_CURRENT_LIST_DIR}/runtime.h"
    "${CMAKE_CURRENT_LIST_DIR}/runtime.cpp"
)
