# 资源前缀保持兼容，路径基准由宿主 src 目录提供。
qt_add_resources(ex_agent_chat "appearance_packs" PREFIX "/appearance" BASE plugins/appearance/packs
    FILES plugins/appearance/packs/aurora-forest.svg plugins/appearance/packs/sakura.json plugins/appearance/packs/forest.json plugins/appearance/packs/aurora.json
          plugins/appearance/packs/design.json plugins/appearance/packs/midnight.json plugins/appearance/packs/paper.json plugins/appearance/packs/dark.json plugins/appearance/packs/en.json plugins/appearance/packs/light.json plugins/appearance/packs/zh-CN.json)
