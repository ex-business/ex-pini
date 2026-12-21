#pragma once
#include <QImage>
#include <QString>

// 控件始终使用逻辑坐标。命中区与绘制共用同一份布局，显隐不参与窗口尺寸计算。
class Controls {
public:
  enum Item { None, Previous, Next, Close };
  Item hovered = None, focused = None;
  bool inside = false;
  bool shown() const { return inside || focused != None; }
  Item hit(QPoint pos, bool employees) const;
  void cycle(bool reverse, bool employees);
  QImage paint(qreal scale, QString name, QString status, bool employees,
               bool dark) const;
};
