#pragma once
#include "behavior.h"
#include <QElapsedTimer>
#include <QRect>
struct Interaction {
  QElapsedTimer dwell, stroke, taps, held;
  int direction = 0, lastX = 0, repeats = 0;
  avatar::Zone pressed = avatar::Outside;
  bool hover(QPoint point, bool inside, avatar::Behavior &mood);
  avatar::Zone tap();
};
struct Dock {
  QRect window;
  int edge = 0, hint = 0, offset = 0;
  void approach(QPoint topLeft);
  QPoint anchor() const;
};
