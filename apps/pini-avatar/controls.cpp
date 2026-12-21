#include "controls.h"
#include <QGuiApplication>
#include <QPainter>
#include <QStyleHints>

namespace {
const QRect bar(4, 175, 172, 28);
const QRect boxes[] = {
    {}, {4, 175, 28, 28}, {148, 175, 28, 28}, {151, 16, 28, 28}};
} // namespace
Controls::Item Controls::hit(QPoint pos, bool employees) const {
  if (!shown())
    return None;
  for (Item item : {Close, Previous, Next})
    if ((employees || item == Close) && boxes[item].contains(pos))
      return item;
  return None;
}
void Controls::cycle(bool reverse, bool employees) {
  if (!employees) {
    focused = Close;
    return;
  }
  if (focused == None)
    focused = reverse ? Close : Previous;
  else
    focused = Item(1 + (focused - 1 + (reverse ? 2 : 1)) % 3);
}
QImage Controls::paint(qreal scale, QString name, QString status,
                       bool employees) const {
  QImage img(QSize(180, 210) * scale, QImage::Format_RGBA8888);
  img.setDevicePixelRatio(scale);
  img.fill(Qt::transparent);
  QPainter p(&img);
  p.setRenderHint(QPainter::Antialiasing);
  bool dark =
      QGuiApplication::styleHints()->colorScheme() == Qt::ColorScheme::Dark;
  QColor base(dark ? "#2D3954" : "#FFFFFF"), ink(dark ? "#F4F7FF" : "#263552");
  auto pill = [&](QRectF rect) {
    p.setPen(Qt::NoPen);
    p.setBrush(QColor(10, 22, 60, 22));
    p.drawRoundedRect(rect.adjusted(-.5, 0, .5, 1.5), rect.height() / 2,
                      rect.height() / 2);
    p.setBrush(base);
    p.drawRoundedRect(rect, rect.height() / 2, rect.height() / 2);
  };
  auto font = p.font();
  font.setPixelSize(12);
  font.setWeight(QFont::Medium);
  p.setFont(font);
  auto rect = employees ? bar : bar.adjusted(14, 0, -14, 0);
  pill(rect);
  p.setPen(ink);
  const auto label =
      rect.adjusted(employees ? 27 : 8, 0, employees ? -27 : -8, 0);
  const auto suffix = "  ·  " + status;
  const auto metrics = p.fontMetrics();
  const int available = label.width() - metrics.horizontalAdvance(suffix);
  const auto line =
      available >= metrics.horizontalAdvance("…")
          ? metrics.elidedText(name, Qt::ElideRight, available) + suffix
          : metrics.elidedText(status, Qt::ElideRight, label.width());
  p.drawText(label, Qt::AlignCenter, line);
  for (Item item : {Previous, Next, Close}) {
    if (item != Close && !employees)
      continue;
    p.save();
    QRectF b = QRectF(boxes[item]).adjusted(2, 2, -2, -2);
    if (item == Close)
      pill(b);
    if (hovered == item || focused == item) {
      p.setPen(focused == item ? QPen(QColor(dark ? "#94BAFF" : "#3863E2"), 1.5)
                               : QPen(Qt::NoPen));
      p.setBrush(QColor(100, 145, 255, 42));
      p.drawEllipse(b.adjusted(1, 1, -1, -1));
    }
    p.translate(b.center());
    p.setPen(QPen(ink, 1.55, Qt::SolidLine, Qt::RoundCap, Qt::RoundJoin));
    if (item == Close) {
      p.drawLine(QPointF(-4, -4), QPointF(4, 4));
      p.drawLine(QPointF(4, -4), QPointF(-4, 4));
    } else {
      const int d = item == Previous ? 1 : -1;
      p.drawPolyline(QPolygonF{{1.7 * d, -3.6}, {-1.7 * d, 0}, {1.7 * d, 3.6}});
    }
    p.restore();
  }
  p.end();
  return img;
}
