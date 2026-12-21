#include "model.h"
#include "motion.h"
#include <QMatrix4x4>
#include <QQuaternion>
#include <algorithm>
#include <cmath>

namespace avatar {
// 每个姿态独立保存局部旋转。四元数先对齐半球，避免插值时绕远路翻转。
void solve(Frame &f, const BodyBlend &body, float t, float speed, float lag,
           const Attention &attention) {
  QMatrix4x4 world[23];
  const float step = std::sin(t * 15) * speed;
  for (int j = 0; j < 23; ++j) {
    QVector3D v;
    QQuaternion q(0, 0, 0, 0);
    for (int k = 0; k < 8; ++k) {
      const auto *tr = model::translation + 3 * (k * 23 + j);
      const auto *rot = model::rotation + 4 * (k * 23 + j);
      QQuaternion r(rot[3], rot[0], rot[1], rot[2]);
      q += r * (QQuaternion::dotProduct(q, r) < 0 ? -f.face[k] : f.face[k]);
      v += QVector3D(tr[0], tr[1], tr[2]) * f.face[k];
    }
    auto &m = world[j];
    if (model::parent[j] >= 0)
      m = world[model::parent[j]];
    m.translate(v);
    m.rotate(q.normalized());
    // 叠加程序动作时保持原关节轴心，尾尖比根部稍晚跟随。
    if (j >= model::Tail && j <= model::Curl4)
      m.rotate(4 * speed * (1.f - body.cheer) * std::sin(t * 3 - j * .48f) +
                   lag * 9,
               0, 0, 1);
    // 在父骨骼空间叠加视线，保留表情关键帧与原有耳根枢轴。
    if (j == model::Head || j == model::Ear1 || j == model::EarMinus1) {
      const auto pivot = m.column(3).toVector3D();
      QMatrix4x4 turn;
      turn.translate(pivot);
      if (j == model::Head) {
        // 注视时减弱自主摆动，避免两个方向争抢。
        turn.rotate(11 * attention.head.x(), 0, 1, 0);
        turn.rotate(-7 * attention.head.y(), 1, 0, 0);
        turn.rotate(-3 * attention.head.x(), 0, 0, 1);
        m.rotate(4 * f.dynamics[2] * (1 - attention.focus), 0, 1, 0);
      } else {
        const float ear = j == model::Ear1 ? 1.f : -1.f;
        const float near = std::max(0.f, ear * attention.ears.x());
        // 单耳回弹与双耳放松分开混合。
        const float axis = j == model::Ear1 ? 1.f : -1.f;
        const float flick = f.gesture[0];
        turn.rotate(-axis * 14 * f.gesture[1] +
                        (axis * flick > 0 ? 22 * flick : 0),
                    0, 0, 1);
        turn.rotate(-lag * 10 - (5 + 8 * near) * attention.ears.x() +
                        ear * 6 * attention.ears.y(),
                    0, 0, 1);
      }
      turn.translate(-pivot);
      m = turn * m;
    }
    const int side = (j == model::Arm1 || j == model::Thigh1) ? 1 : -1;
    if (j == model::Arm1 || j == model::ArmMinus1) {
      m.rotate(side * step * (12 * body.work - 32 * (body.run + body.held)), 1,
               0, 0);
      // 在画面平面绕肩抬手，减少手掌与头壳、尾巴的重叠。
      const float raise =
          (side == 1 ? body.wave * f.prop[3] + .78f * f.prop[2] : 0.f) +
          .8f * f.gesture[2];
      if (f.prop[0]) {
        const int job = int(f.prop[0]);
        const float beat = std::sin(t * (job == Developer  ? 17.f
                                         : job == Reviewer ? 3.f
                                                           : 7.f)) *
                           speed;
        const float stroke = job == Developer ? beat * side
                             : side == 1      ? beat
                                              : 0;
        m.rotate(18 + stroke * 12, 1, 0, 0);
        m.rotate(side * (job == Tester   ? 28
                         : job == Artist ? 20
                                         : 10) +
                     stroke * 6,
                 0, 0, 1);
      }
      if (raise + body.cheer > .001f) {
        const auto shoulder = m.column(3).toVector3D();
        QMatrix4x4 lift;
        lift.translate(shoulder +
                       QVector3D(side * .09f, 0, .26f) * (raise + body.cheer));
        lift.rotate(side * (-18.f * body.cheer +
                            raise * (44.f + 7.f * speed * std::sin(t * 6))),
                    0, 0, 1);
        lift.translate(-shoulder);
        m = lift * m;
      }
    }
    if (j == model::Thigh1 || j == model::ThighMinus1)
      m.rotate((body.run + body.held) * side * step * 36, 1, 0, 0);
    // glTF 逆绑定矩阵为列主序。
    QMatrix4x4 bind;
    std::copy_n(model::inverse + 16 * j, 16, bind.data());
    const auto skin = m * bind;
    std::copy_n(skin.constData(), 16, f.bones[j]);
  }
}
} // namespace avatar
