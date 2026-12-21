#pragma once
#include "gaze.h"
#include <array>
#include <vector>
namespace avatar {
enum Pose { Idle, Work, Run, Done, Waiting, Alert, Queued };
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
};
void solve(Frame &, Pose, float, float, float, float, float wave,
           float celebrate, const Attention &attention);
struct Spring {
  float value = 0, speed = 0;
  void advance(float target, float stiffness, float damping, float dt);
};
class Motion {
  enum Action { Normal, Grip, Swing, Landing, Charge, Jump };
  Action action = Normal;
  std::array<float, 8> weights{};
  float wave = 0, celebrate = 0;
  Gaze gaze;
  Spring tilt, bounce, tail;
  float power = 0, elapsed = 0, phase = 0, distance = 0, direction = 1, dx = 0,
        dy = 0;

public:
  void lookAt(float x, float y) { gaze.point(x, y); }
  void press();
  void grab(bool resist);
  void drag(float x, float y);
  void release();
  Frame advance(Pose pose, int slot, float delta, bool animated);
};
} // namespace avatar
