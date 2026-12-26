
add_library(ex_agent_domain INTERFACE)
target_include_directories(ex_agent_domain INTERFACE "${CMAKE_CURRENT_SOURCE_DIR}")
target_link_libraries(ex_agent_domain INTERFACE Qt6::Core)

add_subdirectory(agent)
if(NOT PINI_CORE_ONLY)
include("${CMAKE_SOURCE_DIR}/cmake/CalendarEngine.cmake")
add_library(ex_git_worktree STATIC plugins/git_worktree/git_worktree_provider.cpp plugins/git_worktree/git_worktree_resources.cpp)
target_link_libraries(ex_git_worktree PUBLIC ex_agent_domain Qt6::Concurrent)
qt_add_resources(ex_git_worktree "worktree_setup" PREFIX "/worktree-setup"
    BASE "plugins/git_worktree" FILES plugins/git_worktree/prepare_worktree.rb plugins/git_worktree/parallel.rb)

endif()
# 通信底座只依赖Core/Network，后台模式不创建GUI或加载QML。
qt_add_library(ex_agent_ipc STATIC
    runtime/instance_profile.cpp
    domain/content/content_block.h
    domain/ipc/protocol.h
    infrastructure/ipc/rpc_channel.h infrastructure/ipc/rpc_channel.cpp
    plugins/workbench_control/control_cli.cpp plugins/workbench_control/control_cli.h
    application/services/local_service_process.h application/services/local_service_process.cpp
    application/services/content_block_store.h application/services/content_block_store.cpp
    application/services/content_block_adapters.h application/services/content_block_adapters.cpp

)
target_include_directories(ex_agent_ipc PUBLIC "${CMAKE_CURRENT_SOURCE_DIR}")
target_link_libraries(ex_agent_ipc PUBLIC Qt6::Core Qt6::Network)
target_compile_options(ex_agent_ipc PRIVATE -Wall -Wextra -Wpedantic)

qt_add_library(ex_agent_worker STATIC services/local/service_worker.h services/local/service_worker.cpp)
target_link_libraries(ex_agent_worker PUBLIC ex_agent_ipc pini_agent_engine)
include(runtime/core.cmake)
if(PINI_CORE_ONLY)
    return()
endif()

qt_add_library(ex_agent_chat STATIC)
file(GLOB calendar_vendor_licenses "${ex_libical_SOURCE_DIR}/LICENSES/*.txt")
qt_add_resources(ex_agent_chat calendar_vendor_licenses PREFIX "/automation/licenses/vendor" BASE "${ex_libical_SOURCE_DIR}/LICENSES" FILES ${calendar_vendor_licenses})

target_include_directories(ex_agent_chat PRIVATE "${ex_libical_BINARY_DIR}/src" "${ex_libical_BINARY_DIR}/src/libical" "${ex_libical_SOURCE_DIR}/src/libical")

include(plugins/automation/resources.cmake)
include(plugins/workspace_viewers/resources.cmake)
include(plugins/mobile_gateway/resources.cmake)
include(plugins/ssh_workspace/resources.cmake)
include(plugins/session_history/resources.cmake)
include(plugins/appearance/resources.cmake)
include(plugins/design_mode/resources.cmake)
include(plugins/builtin_sources.cmake)
qt_add_qml_module(ex_agent_chat
    URI ExAgent.Chat
    VERSION 1.0
    DEPENDENCIES QtWebEngine
    SOURCES
        ${EX_BUILTIN_PLUGIN_SOURCES}
        domain/project/project_catalog.h
        domain/project/project_catalog.cpp
        application/project/project_navigator.h
        application/project/project_navigator.cpp
        application/project/project_resource_manager.cpp
        application/project/workspace_location.cpp
        application/project/project_resources.cpp
        application/project/project_launch_config.cpp
        infrastructure/storage/conversation_image.h
        infrastructure/storage/conversation_image.cpp
        infrastructure/storage/conversation_attachment.h
        infrastructure/storage/conversation_attachment.cpp
        infrastructure/storage/history_migration.h
        infrastructure/storage/history_migration.cpp
        infrastructure/storage/project_repository.h
        infrastructure/storage/project_repository.cpp
        application/agent/agent_controller.h
        application/agent/agent_controller.cpp
        application/chat/conversation_transfer.h
        application/chat/conversation_transfer.cpp
        application/chat/chat_controller.h
        application/chat/chat_controller.cpp
        application/services/internal_content_task.h
        application/services/internal_content_task.cpp
        application/services/media_file_exporter.h
        application/services/media_file_exporter.cpp
        application/services/media_catalog.h
        application/services/media_catalog.cpp
        application/services/media_content_task.h
        application/services/media_content_task.cpp
        infrastructure/storage/session_repository.h
        infrastructure/storage/session_repository.cpp
        infrastructure/storage/conversation_resource_repository.h
        infrastructure/storage/conversation_resource_repository.cpp
        presentation/blocks/block_window_model.h
        presentation/blocks/block_view_registry.h
        presentation/blocks/block_view_registry.cpp
        presentation/chat/activity_group_projection.h
        presentation/chat/activity_group_projection.cpp
        presentation/chat/chat_image_drafts.h
        presentation/chat/chat_image_drafts.cpp
        presentation/chat/message_list_model.h
        presentation/chat/message_list_model.cpp
        presentation/chat/session_list_model.h
        presentation/chat/session_list_model.cpp
        presentation/code/code_line_model.h
        presentation/code/code_line_model.cpp
        presentation/code/script_preview.h
        presentation/code/script_preview.cpp
        presentation/code/syntax_highlighter.h
        presentation/code/syntax_highlighter.cpp
        presentation/text/text_selection_rules.h
        presentation/text/text_selection_rules.cpp
        presentation/text/rich_text_preparation.h
        presentation/text/rich_text_preparation.cpp
        presentation/text/presentation_publish_queue.h
        presentation/text/presentation_publish_queue.cpp
        presentation/text/markdown_formatter.h
        presentation/text/skill_import.h
        presentation/text/markdown_formatter.cpp
        presentation/text/selection_scroll_clock.h
        presentation/text/selection_scroll_clock.cpp
        presentation/text/chat_selection_tracker.h
        presentation/text/chat_selection_tracker.cpp
        presentation/text/chat_selection_document.h
        presentation/text/chat_selection_document.cpp
        presentation/text/selection_coordinator.h
        presentation/text/selection_coordinator.cpp
        presentation/workspace/workspace_controller.h
        presentation/workspace/workspace_controller.cpp
)
target_sources(ex_agent_chat PRIVATE presentation/code/code_color_span.cpp)
option(EX_AGENT_GO_AST "使用 Go 语法树和 VS Code 主题渲染代码" OFF)
if(EX_AGENT_GO_AST)
    enable_language(C)
    find_package(PkgConfig REQUIRED)
    pkg_check_modules(TreeSitter REQUIRED IMPORTED_TARGET tree-sitter>=0.22)
    include(FetchContent)
    FetchContent_Declare(ex_go_grammar
        URL https://codeload.github.com/tree-sitter/tree-sitter-go/tar.gz/refs/tags/v0.23.4
        URL_HASH SHA256=967870d7d120e9b760e538aeb8331a72f70ffcca4f1eaf1e1dea5375886d25d2
        SOURCE_SUBDIR unused)
    FetchContent_MakeAvailable(ex_go_grammar)
    add_library(ex_go_parser STATIC "${ex_go_grammar_SOURCE_DIR}/src/parser.c")
    target_sources(ex_agent_chat PRIVATE presentation/code/go_ast_highlighter.cpp presentation/code/vscode_token_theme.cpp)
    target_link_libraries(ex_agent_chat PRIVATE PkgConfig::TreeSitter ex_go_parser)
    target_compile_definitions(ex_agent_chat PRIVATE EX_AGENT_GO_AST)
    qt_add_resources(ex_agent_chat code_themes PREFIX "/code-themes" BASE presentation/code/themes
        FILES presentation/code/themes/light.json presentation/code/themes/dark.json)
endif()
option(EX_AGENT_KDE_HIGHLIGHTING "使用 KDE 语法高亮渲染 Go、C 和 Bash 代码块" OFF)
if(EX_AGENT_KDE_HIGHLIGHTING)
    find_package(KF6SyntaxHighlighting CONFIG REQUIRED)
    target_sources(ex_agent_chat PRIVATE presentation/code/kde_code_highlighter.cpp)
    target_link_libraries(ex_agent_chat PUBLIC KF6::SyntaxHighlighting)
    target_compile_definitions(ex_agent_chat PUBLIC EX_AGENT_KDE_HIGHLIGHTING)
endif()
find_package(yaml-cpp CONFIG REQUIRED)
target_link_libraries(ex_agent_chat PRIVATE pini_workflow_engine yaml-cpp::yaml-cpp pini_model_gateway pini_memory_engine)
target_link_libraries(ex_agent_chat PUBLIC ex_agent_domain ex_agent_ipc ex_agent_codex ex_agent_openai ex_agent_cli ex_agent_model_gateway ex_agent_acp Qt6::Gui Qt6::Qml Qt6::Quick Qt6::Concurrent Qt6::WebEngineQuick Qt6::Pdf Qt6::Svg)
target_include_directories(ex_agent_chat PRIVATE plugins/ui_configuration plugins/global_navigation plugins/workspace_browser plugins/design_mode)
target_include_directories(ex_agent_chat PUBLIC "${CMAKE_CURRENT_SOURCE_DIR}"
    PRIVATE "${CMAKE_CURRENT_SOURCE_DIR}/plugins/task_links/remote" "${CMAKE_CURRENT_SOURCE_DIR}/plugins/workspace_viewers/table" "${CMAKE_CURRENT_SOURCE_DIR}/plugins/workspace_viewers/notebook" "${CMAKE_CURRENT_SOURCE_DIR}/plugins/workspace_viewers/pdf" "${CMAKE_CURRENT_SOURCE_DIR}/plugins/git_changes" "${CMAKE_CURRENT_SOURCE_DIR}/plugins/workspace_viewers" "${CMAKE_CURRENT_SOURCE_DIR}/plugins/workspace_editor" "${CMAKE_CURRENT_SOURCE_DIR}/plugins/terminal_settings" "${CMAKE_CURRENT_SOURCE_DIR}/plugins/appearance" "${CMAKE_CURRENT_SOURCE_DIR}/plugins/interactive_terminal" "${CMAKE_CURRENT_SOURCE_DIR}/plugins/session_history" "${CMAKE_CURRENT_SOURCE_DIR}/application/agent" "${CMAKE_CURRENT_SOURCE_DIR}/application/chat" "${CMAKE_CURRENT_SOURCE_DIR}/presentation/chat" "${CMAKE_CURRENT_SOURCE_DIR}/presentation/code")
if(APPLE)
    find_path(VTERM_INCLUDE_DIR vterm.h REQUIRED)
    find_file(VTERM_ARCHIVE libvterm.a PATH_SUFFIXES lib REQUIRED)
    target_include_directories(ex_agent_chat PRIVATE "${VTERM_INCLUDE_DIR}")
    target_link_libraries(ex_agent_chat PRIVATE "${VTERM_ARCHIVE}")
endif()
target_compile_options(ex_agent_chat PRIVATE -Wall -Wextra -Wpedantic)
target_include_directories(ex_agent_chat PRIVATE "${CMAKE_CURRENT_SOURCE_DIR}/plugins/task_links" "${CMAKE_CURRENT_SOURCE_DIR}/presentation/text")
target_include_directories(ex_agent_chat PRIVATE "${CMAKE_CURRENT_SOURCE_DIR}/presentation/workspace")

find_package(Qt6 REQUIRED COMPONENTS CorePrivate)
qt_add_executable(ex-agent-code MACOSX_BUNDLE runtime/desktop/client.cpp app/main.cpp app/profiled_application.h app/disclosure_input_filter.h app/disclosure_input_filter.cpp app/scroll_diagnostics.h app/scroll_diagnostics.cpp app/pixel_scroll_filter.h app/pixel_scroll_filter.cpp)
# 随桌面程序分发原版可变字体和许可证，避免依赖本机安装情况。
qt_add_resources(ex-agent-code pini_ui_font PREFIX "/fonts" BASE app/fonts
    FILES app/fonts/NotoSansSC.ttf app/fonts/OFL.txt)
target_sources(ex-agent-code PRIVATE plugins/computer_use/computer_cli.cpp plugins/computer_use/cua_provider.cpp plugins/computer_use/window_action.cpp)
target_link_libraries(ex-agent-code PRIVATE Qt6::CorePrivate pini_runtime ex_agent_chatplugin Qt6::Quick Qt6::QuickControls2)
if(APPLE)
    target_sources(ex_agent_chat PRIVATE plugins/workspace_viewers/pdf/pdf_process.cpp platform/macos/word_boundaries.cpp platform/macos/activity_notifications.mm)
    set_source_files_properties(platform/macos/activity_notifications.mm plugins/workspace_viewers/pdf/pdf_export_macos.mm PROPERTIES COMPILE_OPTIONS "-fobjc-arc")
    target_link_libraries(ex_agent_chat PRIVATE "-framework UserNotifications" "-framework AppKit")
    target_link_libraries(ex_agent_chat PRIVATE "-framework CoreFoundation" "-framework ImageIO" "-framework CoreGraphics")
    add_executable(ex-pdf-worker plugins/workspace_viewers/pdf/pdf_worker.cpp plugins/workspace_viewers/pdf/pdf_export_macos.mm)
    target_link_libraries(ex-pdf-worker PRIVATE Qt6::Core Qt6::Gui "-framework AppKit" "-framework PDFKit")
    set_target_properties(ex-pdf-worker PROPERTIES RUNTIME_OUTPUT_DIRECTORY "$<TARGET_FILE_DIR:ex-agent-code>" BUILD_RPATH "@executable_path/../Frameworks" INSTALL_RPATH "@executable_path/../Frameworks")
    add_dependencies(ex-agent-code ex-pdf-worker)
    target_sources(ex-agent-code PRIVATE platform/macos/window_chrome.mm platform/macos/inactive_hover.mm platform/macos/drawable_timing.mm)
    target_link_libraries(ex-agent-code PRIVATE "-framework AppKit" "-framework QuartzCore")
endif()
set_target_properties(ex-agent-code PROPERTIES
    MACOSX_BUNDLE_BUNDLE_NAME "Pini Agent"
    MACOSX_BUNDLE_ICON_FILE "pini.icns"
    MACOSX_BUNDLE_GUI_IDENTIFIER "com.exbusiness.agentcode"
    MACOSX_BUNDLE_BUNDLE_VERSION "${PROJECT_VERSION}"
    MACOSX_BUNDLE_SHORT_VERSION_STRING "${PROJECT_VERSION}"
)
# CLI 独立运行，只连接已启动的宿主，不加载桌面和 WebEngine。
add_executable(pini plugins/workbench_control/pini.cpp)
target_link_libraries(pini PRIVATE ex_agent_ipc)
add_dependencies(ex-agent-code pini)
add_subdirectory(runtime)
# 构建目录和安装目录均以主程序旁的固定文件名定位子进程。
add_dependencies(ex-agent-code pini-runtime)
if(APPLE)
    add_custom_target(pini_desktop_helpers
        COMMAND ${CMAKE_COMMAND} -E make_directory "$<TARGET_FILE_DIR:ex-agent-code>"
        COMMAND ${CMAKE_COMMAND} -E copy_if_different "$<TARGET_FILE:pini-workbench-host>" "$<TARGET_FILE:pini-runtime>" "$<TARGET_FILE:pini-plugin-host>" "$<TARGET_FILE:pini-image-probe>" "$<TARGET_FILE_DIR:ex-agent-code>"
        DEPENDS pini-workbench-host pini-runtime pini-plugin-host pini-image-probe VERBATIM)
    add_dependencies(ex-agent-code pini_desktop_helpers)
else()
    foreach(helper pini-runtime pini-plugin-host pini-image-probe pini-workbench-host)
        set_target_properties(${helper} PROPERTIES RUNTIME_OUTPUT_DIRECTORY "${CMAKE_CURRENT_BINARY_DIR}")
    endforeach()
    install(TARGETS pini-workbench-host pini-runtime pini-plugin-host pini-image-probe RUNTIME DESTINATION bin)
endif()
if(APPLE)
    set_target_properties(pini PROPERTIES RUNTIME_OUTPUT_DIRECTORY "$<TARGET_FILE_DIR:ex-agent-code>" BUILD_RPATH "@executable_path/../Frameworks" INSTALL_RPATH "@executable_path/../Frameworks")
else()
    install(TARGETS pini RUNTIME DESTINATION bin)
endif()
install(TARGETS ex-agent-code BUNDLE DESTINATION . RUNTIME DESTINATION bin)
if(APPLE)
    # 先复制完整bundle，再安装辅助程序，避免bundle副本覆盖INSTALL_RPATH。
    install(TARGETS ex-pdf-worker pini pini-workbench-host pini-runtime pini-plugin-host pini-image-probe RUNTIME DESTINATION "ex-agent-code.app/Contents/MacOS")
endif()

qt_add_resources(ex_agent_chat viewer_assets PREFIX "/workspace-viewers" BASE plugins/workspace_viewers/mermaid/assets FILES plugins/workspace_viewers/mermaid/assets/mermaid.js plugins/workspace_viewers/mermaid/assets/mermaid.js.LEGAL.txt plugins/workspace_viewers/mermaid/assets/LICENSE.txt plugins/workspace_viewers/mermaid/assets/THIRD_PARTY_NOTICES.txt plugins/workspace_viewers/mermaid/assets/provenance.json)

target_include_directories(ex_agent_chat PUBLIC ${CMAKE_CURRENT_SOURCE_DIR}/plugins/workspace_viewers/html)

target_link_libraries(ex_agent_chat PRIVATE ical)

if(WIN32)
 target_link_libraries(ex_agent_chat PRIVATE psapi)
endif()

# macOS 从 bundle 资源读取品牌图标；保持既有 bundle 标识和数据目录兼容。
if(APPLE)
    set(pini_icon "${CMAKE_SOURCE_DIR}/ui/ExAgent/App/assets/pini.icns")
    set_source_files_properties(${pini_icon} PROPERTIES MACOSX_PACKAGE_LOCATION Resources)
    target_sources(ex-agent-code PRIVATE ${pini_icon})
endif()
