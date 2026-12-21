#pragma once
#include "motion.h"
#include <QImage>
#include <QWindow>
class Renderer {
  struct Impl;
  Impl *impl = nullptr;

public:
  Renderer() = default;
  Renderer(const Renderer &) = delete;
  ~Renderer();
  bool init(QWindow &window);
  bool draw(QWindow &window, const QImage &labels, const avatar::Frame &actor,
            float opacity);
};
