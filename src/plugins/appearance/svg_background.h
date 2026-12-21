#pragma once
#include <QQuickPaintedItem>
#include <QSvgRenderer>
#include <QtQml/qqmlregistration.h>

namespace exagent {
// 主题是进程内插件，壁纸只绘制经校验的 SVG，不创建浏览器或独立宿主。
class SvgBackground : public QQuickPaintedItem {
    Q_OBJECT
    QML_ELEMENT
    Q_PROPERTY(QString imageData READ imageData WRITE setImageData NOTIFY imageDataChanged)
    Q_PROPERTY(bool playing READ playing WRITE setPlaying NOTIFY playingChanged)
public:
    explicit SvgBackground(QQuickItem *parent = nullptr);
    QString imageData() const { return source; }
    void setImageData(const QString &value);
    bool playing() const { return motion; }
    void setPlaying(bool value);
    void paint(QPainter *painter) override;
signals:
    void imageDataChanged();
    void playingChanged();
private:
    QString source;
    bool motion = false;
    QSvgRenderer renderer;
};
}
