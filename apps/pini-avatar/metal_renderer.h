#pragma once
#include "motion.h"
#include <QImage>
#include <QWindow>
class Renderer {
  struct Impl;
  QByteArray mesh;
  Impl *impl = nullptr;

public:
  Renderer() = default;
  Renderer(const Renderer &) = delete;
  ~Renderer();
  avatar::Zone pick(QPoint, const avatar::Frame &) const;
  bool init(QWindow &window);
  bool draw(const QImage &labels, const avatar::Frame &actor, float opacity);
};
