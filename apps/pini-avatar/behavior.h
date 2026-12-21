#pragma once
#include "blend.h"
namespace avatar {
enum Zone { Outside, Body, LeftEar, RightEar, Belly, Tail, Stroke, Puff };
enum Job { General, Product, Artist, Developer, Tester, Reviewer };
struct Behavior {
  Zone reaction = Outside;
  float remaining = 0, cooldown = 0, idle = 0, age = 0, weight = 0;
  enum Rest { Watch, Sit, Stretch, Sleep };
  Rest rest = Watch;
  Pose prior = Idle;
  void touch(Zone part);
  void advance(Pose pose, float dt, bool available, bool nearby);
};
} // namespace avatar
