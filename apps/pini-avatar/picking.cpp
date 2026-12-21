#include "metal_renderer.h"
#include "model.h"
#include <cmath>
#include <qfloat16.h>
#include <vector>
namespace {
struct Vertex {
  float point[3], normal[3];
  unsigned char joints[4];
  qfloat16 weights[4];
  unsigned material;
  int offset;
  unsigned feature;
};
static_assert(sizeof(Vertex) == 48);
struct Point {
  float x, y, z;
  int bone;
};
} // namespace
// 仅在按下时投影当前网格。按深度选择最前方三角形，避免点到背后的尾巴或透明区域。
avatar::Zone Renderer::pick(QPoint cursor, const avatar::Frame &f) const {
  using namespace avatar;
  if (mesh.isEmpty())
    return Outside;
  const auto *vertices = reinterpret_cast<const Vertex *>(mesh.constData());
  const auto *morph =
      reinterpret_cast<const float *>(mesh.constData() + model::verticesBytes);
  const auto *indices = reinterpret_cast<const unsigned *>(
      mesh.constData() + model::verticesBytes + model::morphsBytes);
  const float c = std::cos(f.dynamics[0]), s = std::sin(f.dynamics[0]);
  std::vector<Point> points(model::verticesBytes / sizeof(Vertex));
  for (size_t i = 0; i < points.size(); ++i) {
    const auto &v = vertices[i];
    float x = v.point[0], y = v.point[1], z = v.point[2], p[3] = {},
          maxWeight = 0;
    int bone = 0;
    if (v.offset >= 0)
      for (int k = 0; k < 8; k++) {
        const float *d = morph + 3 * (v.offset + k);
        float w = v.feature == 1
                      ? std::lerp(f.face[k], float(k == 1), f.dynamics[3])
                      : f.face[k];
        x += w * d[0];
        y += w * d[1];
        z += w * d[2];
      }
    for (int j = 0; j < 4; j++) {
      const float w = float(v.weights[j]);
      if (w <= 0)
        continue;
      if (w > maxWeight) {
        maxWeight = w;
        bone = v.joints[j];
      }
      const float *b = f.bones[v.joints[j]];
      for (int k = 0; k < 3; k++)
        p[k] += w * (x * b[k] + y * b[k + 4] + z * b[k + 8] + b[k + 12]);
    }
    float h = p[1] * (1 + f.dynamics[1] * .32f + f.dynamics[2] * .008f) - 1.8f;
    points[i] = {90 + 39 * (p[0] * c + h * s - .12f) - cursor.x(),
                 167 - 39 * (h * c - p[0] * s + 1.8f) - f.effects[1] -
                     cursor.y(),
                 p[2], bone};
  }
  float depth = -100;
  Zone zone = Outside;
  for (int i = 0; i < model::indicesBytes / 4; i += 3) {
    auto a = points[indices[i]], b = points[indices[i + 1]],
         d = points[indices[i + 2]];
    float u = b.x * d.y - b.y * d.x, v = d.x * a.y - d.y * a.x,
          w = a.x * b.y - a.y * b.x;
    if (!((u >= 0 && v >= 0 && w >= 0) || (u <= 0 && v <= 0 && w <= 0)) ||
        u + v + w == 0)
      continue;
    float z = (a.z * u + b.z * v + d.z * w) / (u + v + w);
    if (z <= depth)
      continue;
    depth = z;
    zone = a.bone == model::EarMinus1                        ? LeftEar
           : a.bone == model::Ear1                           ? RightEar
           : a.bone >= model::Tail && a.bone <= model::Curl4 ? Tail
           : a.bone == model::Spine                          ? Belly
                                                             : Body;
  }
  return zone;
}
