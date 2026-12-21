#pragma once
#include <QByteArray>
#include <QString>

namespace exagent::wallpaper {
enum Mode { Follow = 0, Off = 1, Aurora = 2, Custom = 3, Snow = 4, Particles = 5 };
constexpr int ImageLimit = 12 * 1024 * 1024;
constexpr int SvgLimit = 768 * 1024;
QString encode(const QByteArray &bytes);
QString fromManifest(const QString &directory, const QString &name);
bool valid(const QString &source);
}
