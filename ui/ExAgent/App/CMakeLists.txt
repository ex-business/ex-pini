set_source_files_properties(WorkbenchPreferences.qml ChatPreferences.qml Theme.qml UiText.qml InteractionMotion.qml PerformanceTrace.qml BlockRendererRegistry.qml PROPERTIES QT_QML_SINGLETON_TYPE TRUE)
include(components/sources.cmake)
qt_add_qml_module(ex_agent_workbench
    STATIC
    URI ExAgent.App
    VERSION 1.0
    RESOURCES assets/glass-waves.svg assets/glass-bot.svg assets/figma/avatar-0.svg assets/figma/avatar-1.svg assets/figma/avatar-2.svg assets/figma/avatar-3.svg assets/figma/avatar-4.svg assets/figma/avatar-5.svg
        assets/figma/human-participation-dark.svg assets/figma/human-participation.svg assets/figma/notification.svg assets/figma/notification-dark.svg assets/figma/team-dark.svg assets/figma/branch-dark.svg assets/figma/folder-dark.svg assets/figma/settings-dark.svg assets/figma/link-dark.svg assets/pini.png assets/figma/team.svg assets/figma/branch.svg assets/figma/folder.svg assets/figma/folder-open.svg assets/figma/settings.svg assets/figma/link.svg assets/figma/search.svg assets/figma/logo.svg
    SOURCES ${CMAKE_SOURCE_DIR}/src/plugins/avatar/avatar_plugin.h ${CMAKE_SOURCE_DIR}/src/plugins/avatar/avatar_plugin.cpp
        ${CMAKE_SOURCE_DIR}/src/plugins/agent_browser/agent_browser_plugin.h
        ${CMAKE_SOURCE_DIR}/src/plugins/agent_browser/agent_browser_plugin.cpp
    QML_FILES
        Main.qml
        WorkbenchPreferences.qml
        ChatPreferences.qml
        Theme.qml
        UiText.qml
        InteractionMotion.qml
        PerformanceTrace.qml
        BlockRendererRegistry.qml
        ${PINI_COMPONENTS}
)
target_link_libraries(ex_agent_workbench PUBLIC ex_agent_chat Qt6::Quick Qt6::QuickControls2)
target_link_libraries(ex-agent-code PRIVATE ex_agent_workbenchplugin)

target_include_directories(ex_agent_workbench PRIVATE "${CMAKE_SOURCE_DIR}/src/plugins/avatar" "${CMAKE_SOURCE_DIR}/src/plugins/agent_browser")
