cmake_minimum_required(VERSION 3.25)
project(PiniAgentBrowser VERSION 0.3.0 LANGUAGES CXX)
set(CMAKE_CXX_STANDARD 20)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
find_package(Qt6 6.12 REQUIRED COMPONENTS Widgets WebEngineWidgets)
qt_standard_project_setup(REQUIRES 6.12)
# 单独构建的本机插件。Pini 桌面端不链接浏览器代码，可独立分发或停用。
qt_add_executable(PiniAgentBrowser MACOSX_BUNDLE WIN32
    main.cpp browser_window.h browser_window.cpp private_page.h private_page.cpp
    channel.h channel.cpp protocol.h)
qt_add_resources(PiniAgentBrowser resources PREFIX "/browser" FILES inspect.js selection.js browser.qss)
target_link_libraries(PiniAgentBrowser PRIVATE Qt6::Widgets Qt6::WebEngineWidgets)
set_target_properties(PiniAgentBrowser PROPERTIES
    MACOSX_BUNDLE_BUNDLE_NAME "Pini Agent Browser"
    MACOSX_BUNDLE_GUI_IDENTIFIER "com.exbusiness.pini.agentbrowser"
    MACOSX_BUNDLE_BUNDLE_VERSION "${PROJECT_VERSION}"
    MACOSX_BUNDLE_SHORT_VERSION_STRING "${PROJECT_VERSION}")
install(TARGETS PiniAgentBrowser BUNDLE DESTINATION . RUNTIME DESTINATION .)


if(WIN32)
    # 将 Qt 运行库、平台插件和网页辅助进程放入独立安装目录。
    qt_generate_deploy_app_script(TARGET PiniAgentBrowser OUTPUT_SCRIPT browser_deploy)
    install(SCRIPT ${browser_deploy})
endif()
