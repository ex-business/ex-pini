#include "gaze.h"
#include <algorithm>
#include <cmath>

namespace avatar {
void Gaze::point(float x, float y) {
  // 使用 180 × 210 窗口内面罩中心作原点；窗口外再留一小段缓冲。
  const float outside = std::max({-x, x - 180.f, -y, y - 210.f, 0.f});
  QVector2D delta(x - 85.f, 85.f - y);
  const float distance = delta.length();
  proximity = std::max(0.f, 1.f - outside / 24.f);
  if (outside >= 24 || distance <= 8) {
    target = {};
    return;
  }
  target =
      delta.normalized() * std::min(1.f, (distance - 8.f) / 56.f) * proximity;
}

Attention Gaze::advance(float dt, bool animated, bool available) {
  if (!animated) {
    *this = {};
    return {};
  }
  // 抓取、起跳时让位给原有动作，离开后不再等待停留计时。
  const QVector2D aim = available ? target : QVector2D();
  // 面罩中心也保持注视，不让待机摇头干扰微小的指针移动。
  const float focus = available ? proximity : 0.f;
  current.focus += (focus - current.focus) * (1.f - std::exp(-10.f * dt));
  const bool engaged = focus > 0;
  dwell = engaged ? std::min(dwell + dt, 1.f) : 0;
  auto ease = [dt](QVector2D &value, QVector2D goal, float rate) {
    value += (goal - value) * (1.f - std::exp(-rate * dt));
    if ((value - goal).lengthSquared() < .000004f)
      value = goal;
  };
  ease(current.eyes, aim, engaged ? 29.f : 15.f);
  ease(current.head, dwell >= .12f ? aim : QVector2D(), 10.f);
  ease(current.ears, dwell >= .24f ? current.head : QVector2D(), 8.f);
  return current;
}
} // namespace avatar
