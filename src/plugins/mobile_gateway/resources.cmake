# 资源前缀保持兼容，路径基准由宿主 src 目录提供。
qt_add_resources(ex_agent_chat mobile_client PREFIX "/mobile" BASE "${CMAKE_SOURCE_DIR}/ui/mobile" FILES "${CMAKE_SOURCE_DIR}/ui/mobile/relay.js" "${CMAKE_SOURCE_DIR}/ui/mobile/panel.js" "${CMAKE_SOURCE_DIR}/ui/mobile/index.html" "${CMAKE_SOURCE_DIR}/ui/mobile/client.js" "${CMAKE_SOURCE_DIR}/ui/mobile/style.css" "${CMAKE_SOURCE_DIR}/ui/mobile/appearance.js" "${CMAKE_SOURCE_DIR}/ui/mobile/feed.js" "${CMAKE_SOURCE_DIR}/ui/mobile/content.js" "${CMAKE_SOURCE_DIR}/ui/mobile/attachments.js")

qt_add_resources(ex_agent_chat mobile_visuals PREFIX "/mobile" BASE "${CMAKE_SOURCE_DIR}/ui/ExAgent/App/assets" FILES
    "${CMAKE_SOURCE_DIR}/ui/ExAgent/App/assets/glass-bot.svg"
    "${CMAKE_SOURCE_DIR}/ui/ExAgent/App/assets/glass-waves.svg"
    "${CMAKE_SOURCE_DIR}/ui/ExAgent/App/assets/pini.png")
