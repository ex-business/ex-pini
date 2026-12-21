#include "blend.h"
#include <algorithm>
#include <cmath>

namespace avatar {
void BodyBlend::update(Pose pose, int projection, int slot, float dt,
                       bool animated, bool available, bool suspended) {
  // 旧版宿主无序号时只展示当前姿势。首次进入、切换员工和拖动期间都不补播完成动作。
  const bool same = tracking && projection > 0 &&
                    projection == lastProjection && slot == lastSlot;
  const bool first = lastSlot < 0;
  if (!same || !animated || !available || pose != Done)
    finishTime = 0;
  // 总览的 Work 也可能来自无关的聊天，只有批次运行或员工执行能确认工作结束。
  else if (previous == Run || (slot > 0 && previous == Work))
    finishTime = .34f;
  tracking = animated && available;
  lastProjection = projection;
  lastSlot = slot;
  previous = pose;

  // 约 200 ms 达到目标的 95%，快速反向切换从当前权重继续。
  const float mix = first || !animated ? 1.f : 1.f - std::exp(-15.f * dt);
  auto approach = [mix](float &value, bool active) {
    value += ((active ? 1.f : 0.f) - value) * mix;
    if (value < .0001f)
      value = 0;
  };
  approach(work, available && pose == Work);
  approach(run, available && pose == Run);
  approach(held, suspended);
  approach(wave, available && pose == Waiting);
  approach(cheer, available && pose == Done);
  finishTime = std::max(0.f, finishTime - dt);
  const float u = finishTime / .34f;
  finishLift = 4.f * u * (1.f - u) * 10.f;
}
} // namespace avatar
