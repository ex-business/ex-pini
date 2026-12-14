#pragma once
#include "domain/project/project_catalog.h"
#include <QUuid>

namespace exagent {
// 项目导航与规划会话共用目录身份规则，避免跨项目绑定重新激活已归档目录。
inline WorkspaceBinding makeWorkspaceBinding(const ProjectCatalog &catalog, const QString &path,
                                             const QVariantMap &launch = {}) {
    WorkspaceBinding binding{QUuid::createUuid().toString(QUuid::WithoutBraces), path};
    binding.launch = launch;
    for (const auto &group : catalog.projects) for (const auto &other : group.workspaces)
        if (other.path == path) { binding.state = other.state; binding.branch = other.branch; }
    return binding;
}
} // namespace exagent
