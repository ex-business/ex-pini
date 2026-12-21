#pragma once
namespace avatar {
enum Pose { Idle, Work, Run, Done, Waiting, Alert, Queued };

// 只混合身体层。目光、眨眼和手势有各自的时间线。
struct BodyBlend {
  float work = 0, run = 0, held = 0, wave = 0, cheer = 0;
  float finishLift = 0;

  void update(Pose pose, int projection, int slot, float dt, bool animated,
              bool available, bool suspended);

  bool finishTimeActive() const { return finishTime > 0; }

private:
  int lastProjection = 0, lastSlot = -1;
  Pose previous = Idle;
  bool tracking = false;
  float finishTime = 0;
};
} // namespace avatar
