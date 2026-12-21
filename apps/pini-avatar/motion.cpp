#include "motion.h"
#include <algorithm>
#include <cmath>
namespace avatar {
void Spring::advance(float target, float stiffness, float damping, float dt) {
  speed += ((target - value) * stiffness - speed * damping) * dt;
  value += speed * dt;
}
void Motion::press() {
  action = Charge;
  elapsed = power = 0;
}
void Motion::grab(bool resist) {
  action = resist ? Grip : Swing;
  elapsed = distance = dx = dy = 0;
}
void Motion::drag(float x, float y) {
  dx += x;
  dy += y;
  distance += std::hypot(x, y);
  if (std::abs(x) > 1)
    direction = x > 0 ? 1 : -1;
}
void Motion::release() {
  if (action == Charge) {
    power = std::min(1.f, elapsed / .55f);
    action = Jump;
    elapsed = 0;
    bounce.speed = 2;
    return;
  }
  if (action != Swing && action != Grip)
    return;
  action = Landing;
  elapsed = 0;
  bounce.speed = -5;
}
Frame Motion::advance(Pose pose, int slot, int projection, float delta,
                      bool animated) {
  // 拖动位移按一帧累计，休眠唤醒不补算长时间积压的物理帧。
  float dt = std::clamp(delta, .001f, .08f);
  if (!animated) {
    action = Normal;
    tilt = {};
    bounce = {};
    tail = {};
    phase = 0;
  } else
    phase += dt;
  elapsed += dt;
  if (action == Grip && ((distance > 86 && elapsed > .14f) || elapsed > .65f)) {
    action = Swing;
    elapsed = 0;
    tilt.speed = -direction * 4;
    bounce.speed = 1.8f;
  }
  // 蓄力只控制起跳高度；按抛物线着地，再触发一次落地反馈。
  const float flight = .32f + .22f * power;
  if (action == Jump && elapsed >= flight) {
    action = Landing;
    elapsed = 0;
    bounce.speed = -3.6f - power * 2;
  }
  if (action == Landing && elapsed > .55f)
    action = Normal;
  const bool grip = action == Grip, swing = action == Swing,
             land = action == Landing;
  const float target = grip ? direction * (.13f + std::min(.2f, distance / 420))
                       : swing ? std::clamp(dx / dt / 1500, -.57f, .57f)
                               : 0;
  const float height = action == Charge ? -.08f - std::min(.1f, elapsed * .2f)
                       : grip           ? .07f
                       : swing ? .05f + std::clamp(-dy / dt / 4800, -.08f, .08f)
                               : 0;
  dx = dy = 0;
  const int steps = int(std::ceil(dt * 120));
  for (int i = 0; i < steps; ++i) {
    tilt.advance(target, 155, 12, dt / steps);
    bounce.advance(height, 365, 16, dt / steps);
    tail.advance(tilt.value, 96, 10, dt / steps);
  }
  // 落地缓冲时不接管新姿态，恢复时只读取当下状态。
  const bool available = action == Normal || (land && elapsed >= .1f);
  if (!animated)
    mood = {};
  mood.advance(pose, dt, animated && available, nearby);
  body.update(pose, projection, slot, dt, animated, available, grip || swing);
  float t = phase, breath = std::sin(t * 2.6f), beat = std::sin(t * 15);
  // 交互优先于任务表情，结束后回到当前员工的最新姿态。
  constexpr Expression faces[] = {Smile,   Focus,   Focus,  Cheer,
                                  Curious, Concern, Curious};
  Expression face = faces[pose];
  if (grip || swing)
    face = Surprise;
  else if (action == Charge || (land && elapsed < .1f))
    face = Blink;
  else if (action == Jump)
    face = Cheer;
  else if (pose == Idle && animated && std::fmod(t, 12.f) > 11.45f)
    face = Wink;

  const auto touch = mood.reaction;
  const float rest = mood.weight, relax = (mood.rest == Behavior::Sleep ||
                                           mood.rest == Behavior::Sit)
                                              ? rest
                                              : 0;
  if (touch == Stroke || (mood.rest == Behavior::Sleep && rest > .4f))
    face = Blink;
  if (touch == Belly || touch == Puff)
    face = Surprise;
  if (touch == Tail || touch == LeftEar || touch == RightEar)
    face = Curious;
  Frame frame{};
  // 道具只跟随实际工作职位，切换和拖动时不保留旧道具。
  frame.prop[0] = pose == Work && available ? job : General;
  frame.prop[2] = pose == Queued && available ? 1.f : 0.f;
  frame.prop[3] =
      pose == Waiting ? std::clamp((1.25f - mood.age) * 3, 0.f, 1.f) : 0;
  float pulse = std::sin(mood.remaining * 4.36f);
  frame.gesture[0] = (touch == LeftEar    ? -1.f
                      : touch == RightEar ? 1.f
                                          : 0.f) *
                     // 符号只标识命中侧，回弹不能误传给另一只耳朵。
                     std::abs(std::sin(mood.remaining * 15)) * pulse;
  frame.gesture[1] =
      relax + (touch == Stroke ? pulse : 0) + (pose == Alert ? 1.f : 0.f);
  frame.gesture[2] = mood.rest == Behavior::Stretch ? rest : 0;
  frame.gesture[3] = touch == Puff ? std::sin(mood.remaining * 3.14f) : 0;

  float mix = !animated || phase <= dt
                  ? 1.f
                  : 1.f - std::exp(-dt * (face == Blink ? 28 : 16));
  for (int i = 0; i < 8; ++i) {
    weights[i] += ((i == face ? 1.f : 0.f) - weights[i]) * mix;
    frame.face[i] = weights[i];
  }
  float lift = animated ? body.run * std::abs(beat) * 3.f + body.finishLift : 0;
  if (action == Jump) {
    float u = elapsed / flight;
    lift = 4 * u * (1 - u) * (12 + 17 * power);
  }
  frame.effects[0] = land ? elapsed / .55f : -1.f;
  frame.effects[1] = lift;
  frame.effects[2] = action == Charge ? std::min(1.f, elapsed / .55f) : 0;
  frame.effects[3] = t;
  frame.dynamics[0] = tilt.value;
  frame.dynamics[1] = bounce.value - .34f * relax -
                      .26f * (touch == Belly ? pulse : 0) +
                      .13f * frame.gesture[2];
  // 历史完成只保留笑脸和指针跟随，待机呼吸随动作权重淡出。
  frame.dynamics[2] = animated ? breath * (1.f - body.cheer) : 0;
  // 自然眨眼只叠加眼形，不打断手臂或头部动作。
  frame.dynamics[3] =
      animated && available && pose != Done
          ? std::clamp(1.6f - std::abs(std::fmod(t, 3.6f) - 3.45f) * 16.f, 0.f,
                       1.f)
          : 0.f;
  // 弧形笑眼与睁眼的轮廓直接插值会短暂鼓起，经过闭眼形态再睁开。
  const float smileTransition = 4.f * weights[Cheer] * (1.f - weights[Cheer]);
  if (animated)
    frame.dynamics[3] =
        std::max(frame.dynamics[3], smileTransition * smileTransition);
  constexpr float palette[][4] = {{.24, .37, .94, 1},
                                  {.49, .32, .88, 1},
                                  {.04, .64, .62, 1},
                                  {.94, .53, .14, 1},
                                  {.92, .32, .49, 1}};
  std::copy_n(palette[slot % 5], 4, frame.color);
  auto attention = gaze.advance(dt, animated, action == Normal);
  if (touch == Tail || touch == Puff ||
      (mood.rest == Behavior::Watch && rest)) {
    float turn = touch == Tail   ? pulse
                 : touch == Puff ? -frame.gesture[3]
                                 : rest;
    attention.head = {1.7f * turn, .55f * turn};
    attention.eyes = {turn, .42f * turn};
  } else if (touch == Stroke)
    attention.head = {.6f * pulse * std::sin(t * 9), -.5f * pulse};
  frame.gaze[0] = attention.eyes.x();
  frame.gaze[1] = attention.eyes.y();
  frame.gaze[2] = attention.head.length();
  solve(frame, body, t, animated ? 1.f : 0.f, tail.value, attention);
  return frame;
}
} // namespace avatar
