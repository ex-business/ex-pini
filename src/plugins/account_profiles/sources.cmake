# 内置插件自行维护源码贡献；宿主保留 QML 类型注册以兼容既有 URI。
list(APPEND EX_BUILTIN_PLUGIN_SOURCES
    "${CMAKE_CURRENT_LIST_DIR}/account_profiles.cpp"
    "${CMAKE_CURRENT_LIST_DIR}/account_profiles.h"
    "${CMAKE_CURRENT_LIST_DIR}/session_accounts.cpp"
    "${CMAKE_CURRENT_LIST_DIR}/model_relay.cpp"
    "${CMAKE_CURRENT_LIST_DIR}/account_commands.cpp"
    "${CMAKE_CURRENT_LIST_DIR}/account_commands.h"
)
