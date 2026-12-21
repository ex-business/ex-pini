#include "behavior.h"
#include <QRandomGenerator>
#include <algorithm>
namespace avatar {
void Behavior::touch(Zone part) {
  if (cooldown > 0)
    return;
  reaction = part;
  remaining = part == Puff ? 1.f : .72f;
  if (part == Puff)
    cooldown = 1.7f;
}
void Behavior::advance(Pose pose, float dt, bool available, bool nearby) {
  if (prior != pose) {
    age = 0;
    prior = pose;
  }
  age += dt;
  cooldown = std::max(0.f, cooldown - dt);
  remaining = available ? std::max(0.f, remaining - dt) : 0;
  if (!remaining)
    reaction = Outside;
  // 休息只占用空闲时间，任何工作或用户靠近立即唤醒。
  if (pose != Idle || !available || nearby || remaining) {
    idle = weight = 0;
    return;
  }
  idle += dt;
  if (idle < 7)
    return;
  const float duration = rest == Sleep ? 12.f : 3.f;
  weight = std::clamp(std::min(idle - 7, 7 + duration - idle) * 2, 0.f, 1.f);
  if (idle >= 7 + duration) {
    rest = Rest((int(rest) + 1 + QRandomGenerator::global()->bounded(3)) % 4);
    idle = 0;
  }
}
} // namespace avatar
