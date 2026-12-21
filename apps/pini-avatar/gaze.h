#pragma once
#include <QVector2D>

namespace avatar {
// 全部为局部动画参数，不进入客户端协议。
struct Attention {
  QVector2D eyes, head, ears;
  float focus = 0;
};
class Gaze {
  QVector2D target;
  Attention current;
  float dwell = 0, proximity = 0;

public:
  void point(float x, float y);
  Attention advance(float dt, bool animated, bool available);
};
} // namespace avatar
