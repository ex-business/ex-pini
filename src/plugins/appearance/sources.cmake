# 内置插件自行维护源码贡献；宿主保留 QML 类型注册以兼容既有 URI。
list(APPEND EX_BUILTIN_PLUGIN_SOURCES
    "${CMAKE_CURRENT_LIST_DIR}/appearance_registry.h"
    "${CMAKE_CURRENT_LIST_DIR}/theme_engine.h"
    "${CMAKE_CURRENT_LIST_DIR}/theme_engine.cpp"
    "${CMAKE_CURRENT_LIST_DIR}/wallpaper_store.h" "${CMAKE_CURRENT_LIST_DIR}/wallpaper_store.cpp"
    "${CMAKE_CURRENT_LIST_DIR}/svg_background.h" "${CMAKE_CURRENT_LIST_DIR}/svg_background.cpp"
    "${CMAKE_CURRENT_LIST_DIR}/theme_catalog.h"
    "${CMAKE_CURRENT_LIST_DIR}/theme_catalog.cpp"
)
