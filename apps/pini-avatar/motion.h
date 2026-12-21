#pragma once
#include "behavior.h"
#include "gaze.h"
#include <array>
#include <vector>
namespace avatar {
enum Expression {
  Smile,
  Blink,
  Curious,
  Focus,
  Surprise,
  Concern,
  Wink,
  Cheer
};
struct Frame {
  float bones[23][16];
  float face[8];
  float color[4];
  float effects[4];
  float dynamics[4];
  float gaze[4];
  float prop[4];
  float gesture[4];
};
void solve(Frame &, const BodyBlend &, float, float, float,
           const Attention &attention);
struct Spring {
  float value = 0, speed = 0;
  void advance(float target, float stiffness, float damping, float dt);
};
class Motion {
  enum Action { Normal, Grip, Swing, Landing, Charge, Jump };
  Action action = Normal;
  std::array<float, 8> weights{};
  BodyBlend body;
  Gaze gaze;
  Spring tilt, bounce, tail;
  float power = 0, elapsed = 0, phase = 0, distance = 0, direction = 1, dx = 0,
        dy = 0;

public:
  Behavior mood;
  bool nearby = false;
  int job = General;
  bool active() const {
    return action != Normal || mood.remaining > 0 || body.finishTimeActive();
  }
  void cancel() {
    if (action == Charge)
      action = Normal;
    else
      release();
  }
  void jump(float strength) {
    press();
    elapsed = strength;
    release();
  }
  void lookAt(float x, float y) { gaze.point(x, y); }
  void press();
  void grab(bool resist);
  void drag(float x, float y);
  void release();
  Frame advance(Pose pose, int slot, int projection, float delta,
                bool animated);
};
} // namespace avatar
