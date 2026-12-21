#include "model.h"
#include "motion.h"
#include <QMatrix4x4>
#include <QQuaternion>
#include <algorithm>
#include <cmath>

namespace avatar {
// 每个姿态独立保存局部旋转。四元数先对齐半球，避免插值时绕远路翻转。
void solve(Frame &f, Pose pose, float t, float speed, float lag, float held,
           float wave, float celebrate, const Attention &attention) {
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
      m.rotate(4 * speed * std::sin(t * 3 - j * .48f) + lag * 9, 0, 0, 1);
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
        turn.rotate(-(5 + 8 * near) * attention.ears.x() +
                        ear * 6 * attention.ears.y(),
                    0, 0, 1);
      }
      turn.translate(-pivot);
      m = turn * m;
    }
    const int side = (j == model::Arm1 || j == model::Thigh1) ? 1 : -1;
    if (j == model::Arm1 || j == model::ArmMinus1) {
      if (pose == Work)
        m.rotate(side * step * 12, 1, 0, 0);
      if (pose == Run || held)
        m.rotate(-side * step * 32, 1, 0, 0);
      // 在画面平面绕肩抬手，减少手掌与头壳、尾巴的重叠。
      const float raise = side == 1 ? wave : 0.f;
      if (raise + celebrate > .001f) {
        const auto shoulder = m.column(3).toVector3D();
        QMatrix4x4 lift;
        lift.translate(shoulder +
                       QVector3D(side * .09f, 0, .26f) * (raise + celebrate));
        lift.rotate(side * (-18.f * celebrate +
                            raise * (44.f + 7.f * speed * std::sin(t * 6))),
                    0, 0, 1);
        lift.translate(-shoulder);
        m = lift * m;
      }
    }
    if (j == model::Thigh1 || j == model::ThighMinus1)
      m.rotate((pose == Run || held) ? side * step * 36 : 0, 1, 0, 0);
    // glTF 逆绑定矩阵为列主序。
    QMatrix4x4 bind;
    std::copy_n(model::inverse + 16 * j, 16, bind.data());
    const auto skin = m * bind;
    std::copy_n(skin.constData(), 16, f.bones[j]);
  }
}
} // namespace avatar
