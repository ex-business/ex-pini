#pragma once
#include "domain/project/project_catalog.h"
#include <QJsonObject>

namespace exagent::resources {
QString directoryKey(const QString &path);
bool rememberLocation(WorkspaceBinding &workspace);
bool restoreLocations(ProjectCatalog &catalog);
bool prepare(const ProjectCatalog &catalog, Project &project, QString *error);
QJsonObject describe(const Project &project, const WorkspaceBinding &workspace,
                     bool initialize, const QString &content, QString *error);
} // namespace exagent::resources
