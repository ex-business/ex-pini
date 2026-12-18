# 内置插件自行维护源码贡献；宿主保留 QML 类型注册以兼容既有 URI。
list(APPEND EX_BUILTIN_PLUGIN_SOURCES
    "${CMAKE_CURRENT_LIST_DIR}/remote/provider.h"
    "${CMAKE_CURRENT_LIST_DIR}/remote/provider.cpp"
    "${CMAKE_CURRENT_LIST_DIR}/remote/github_provider.cpp"
    "${CMAKE_CURRENT_LIST_DIR}/remote/linear_provider.cpp"
    "${CMAKE_CURRENT_LIST_DIR}/remote/jira_provider.cpp"
    "${CMAKE_CURRENT_LIST_DIR}/remote/task_remote.h"
    "${CMAKE_CURRENT_LIST_DIR}/remote/pr_follow.h"
    "${CMAKE_CURRENT_LIST_DIR}/remote/pr_follow.cpp"
    "${CMAKE_CURRENT_LIST_DIR}/remote/task_remote.cpp"
    "${CMAKE_CURRENT_LIST_DIR}/remote/review_draft.h"
    "${CMAKE_CURRENT_LIST_DIR}/remote/review_draft.cpp"
    "${CMAKE_CURRENT_LIST_DIR}/task_provider.cpp"
    "${CMAKE_CURRENT_LIST_DIR}/task_provider.h"
    "${CMAKE_CURRENT_LIST_DIR}/task_status.cpp"
    "${CMAKE_CURRENT_LIST_DIR}/task_status.h"
    "${CMAKE_CURRENT_LIST_DIR}/workspace_task_links.cpp"
)
