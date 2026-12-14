#pragma once
#include <QGuiApplication>
#include <QWindow>
#include <QHash>
#include <QtQml/qqmlregistration.h>

namespace exagent {
class NavigationGuard : public QObject {
    Q_OBJECT
    QML_ELEMENT
public:
    using QObject::QObject;
    Q_INVOKABLE bool blocked(QObject *source = nullptr) const
    {
        // 每次导航都核对当前模态框。系统回调和快捷键也不能把编辑中的对话框带到其他会话。
        if (QGuiApplication::modalWindow()) return true;
        // 只在本次遍历内复用类型信息，不缓存弹框实例、可见性或拦截结果。
        QHash<const QMetaObject *, bool> modalTypes;
        for (auto *window : QGuiApplication::topLevelWindows()) {
            if (!window->isVisible()) continue;
            if (hasDialog(window, source, modalTypes)) return true;
        }
        return false;
    }
private:
    static bool hasDialog(QObject *parent, QObject *source, QHash<const QMetaObject *, bool> &modalTypes)
    {
        for (auto *child : parent->children()) {
            const auto *type = child->metaObject();
            auto candidate = modalTypes.constFind(type);
            if (candidate == modalTypes.cend()) {
                candidate = modalTypes.insert(type, type->indexOfProperty("modal") >= 0 ||
                                                     type->indexOfProperty("modality") >= 0);
            }
            // 跳过普通控件的属性求值，保留动态属性和任意深度子弹框检查。
            if (child != source && (candidate.value() || !child->dynamicPropertyNames().isEmpty()) &&
                child->property("visible").toBool()) {
                const auto modal = child->property("modal");
                if ((modal.metaType().id() == QMetaType::Bool && modal.toBool()) ||
                    child->property("modality").toInt() != Qt::NonModal) return true;
            }
            if (hasDialog(child, source, modalTypes)) return true;
        }
        return false;
    }
};
}
