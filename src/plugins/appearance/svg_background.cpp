#include "svg_background.h"
#include "wallpaper_asset.h"
#include <QPainter>
#include <QXmlStreamReader>
#include <QXmlStreamWriter>

namespace exagent {
namespace {
// Qt 按文档顺序解析 CSS。前置根节点下的样式，兼容样式位于图形之后的旧壁纸。
QByteArray orderedSvg(const QString &value) {
    if (!value.startsWith("data:image/svg+xml;base64,") || !wallpaper::valid(value)) return {};
    const auto data = QByteArray::fromBase64(value.section(',',1).toLatin1());
    QXmlStreamReader xml(data);
    QByteArray result;
    QXmlStreamWriter writer(&result);
    QStringList styles;
    int depth = 0;
    qsizetype insertion = 0;
    while (!xml.atEnd()) {
        xml.readNext();
        if (xml.isStartElement()) {
            const auto attrs = xml.attributes();
            if (depth == 1 && xml.name() == u"style"
                && (attrs.isEmpty() || (attrs.size() == 1 && attrs.value(u"type") == u"text/css"))) {
                styles.append(xml.readElementText());
                continue;
            }
            ++depth;
        } else if (xml.isEndElement()) {
            --depth;
        }
        writer.writeCurrentToken(xml);
        if (xml.isStartElement() && depth == 1) {
            writer.writeCharacters(QStringLiteral(" "));
            insertion = result.size();
        }
    }
    if (styles.isEmpty() || xml.hasError() || writer.hasError() || !insertion) return data;
    QByteArray header;
    QXmlStreamWriter css(&header);
    for (const auto &text : styles) css.writeTextElement(QStringLiteral("style"),text);
    result.insert(insertion,header);
    return result;
}

// 暂停时使用静态首帧，避免窗口尺寸改变触发绘制后动画仍然向前跳。
void loadScene(QSvgRenderer &renderer, const QString &value, bool playing) {
    renderer.setOptions(playing ? QtSvg::DisableSMILAnimations : QtSvg::DisableAnimations);
    renderer.load(orderedSvg(value));
    renderer.setAnimationEnabled(playing);
}
}

SvgBackground::SvgBackground(QQuickItem *parent) : QQuickPaintedItem(parent) {
    renderer.setFramesPerSecond(24);
    renderer.setAnimationEnabled(false);
    connect(&renderer, &QSvgRenderer::repaintNeeded, this, [this] {
        if (motion) update();
    });
}

void SvgBackground::setImageData(const QString &value) {
    if (source == value) return;
    source = value;
    // 即使从其他 QML 入口调用，也要复用导入校验，禁止文档引用外部内容。
    loadScene(renderer, source, motion);
    update();
    emit imageDataChanged();
}

void SvgBackground::setPlaying(bool value) {
    if (motion == value) return;
    motion = value;
    if (!source.isEmpty()) loadScene(renderer, source, motion);
    update();
    emit playingChanged();
}

void SvgBackground::paint(QPainter *painter) {
    if (!renderer.isValid() || renderer.viewBoxF().isEmpty()) return;
    // 等比铺满并居中裁剪，缩放窗口时不改变原图比例。
    const auto size = renderer.viewBoxF().size().scaled(boundingRect().size(), Qt::KeepAspectRatioByExpanding);
    QRectF target(QPointF(),size);
    target.moveCenter(boundingRect().center());
    renderer.render(painter,target);
}
}
