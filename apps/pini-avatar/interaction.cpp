#include "interaction.h"
#include <algorithm>
bool Interaction::hover(QPoint point, bool inside, avatar::Behavior &mood) {
  if (!inside) {
    dwell.invalidate();
    stroke.invalidate();
    direction = 0;
    return false;
  }
  if (!dwell.isValid())
    dwell.start();
  // 顶部须连续往返，快速路过只跟随视线。
  if (!QRect(55, 43, 64, 25).contains(point)) {
    stroke.invalidate();
    direction = 0;
  } else if (!stroke.isValid() || stroke.elapsed() > 480) {
    stroke.start();
    lastX = point.x();
    direction = 0;
  } else if (std::abs(point.x() - lastX) >= 12) {
    int sign = point.x() > lastX ? 1 : -1;
    if (direction == -sign && dwell.elapsed() > 140)
      mood.touch(avatar::Stroke);
    direction = sign;
    lastX = point.x();
    stroke.start();
  }
  return dwell.elapsed() >= 320;
}
avatar::Zone Interaction::tap() {
  if (!taps.isValid() || taps.elapsed() > 780)
    repeats = 0;
  taps.start();
  if (++repeats >= 3) {
    repeats = 0;
    return avatar::Puff;
  }
  return pressed;
}
void Dock::approach(QPoint p) {
  hint = 0;
  // 只接受本宿主的左右外沿，避开顶部工具栏和底部输入区域。
  if (window.height() < 350 || p.y() < window.top() + 36 ||
      p.y() + 210 > window.bottom() - 90)
    return;
  if (std::abs(p.x() + 180 - window.left()) <= 22)
    hint = -1;
  else if (std::abs(p.x() - window.right() - 1) <= 22)
    hint = 1;
  offset = p.y() - window.y();
}
QPoint Dock::anchor() const {
  return {edge < 0 ? window.left() - 180 : window.right() + 1,
          window.y() +
              std::clamp(offset, 36, std::max(36, window.height() - 301))};
}
