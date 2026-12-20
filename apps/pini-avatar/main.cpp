#include "metal_renderer.h"
#include <QElapsedTimer>
#include <QGuiApplication>
#include <QJsonDocument>
#include <QJsonObject>
#include <QMouseEvent>
#include <QPainter>
#include <QScreen>
#include <QSocketNotifier>
#include <QTimer>
#include <csignal>
#include <fcntl.h>
#include <unistd.h>

enum Mode { Concealed, Preview, Pinned, Employee, Dragging };
static const QStringList labels = {"空闲",     "工作中",   "运行中", "完成",
                                   "等你确认", "需要处理", "排队中"};
class Stage final : public QWindow {

  Renderer renderer;
  avatar::Motion actor;
  avatar::Pose pose = avatar::Idle;
  QTimer frame, retry;
  int failures = 0;
  QElapsedTimer clock, wheel;
  QImage text;
  QString name = "Pini";
  bool linked, animated = true, grabbed = false, moving = false;
  Mode mode = Concealed;
  QPoint grabPoint, previous;
  int slot = 0, total = 0, count = 0;

  void moveInside(QPoint point) {
    auto *s = QGuiApplication::screenAt(point + QPoint(90, 96));
    auto area = (s ? s : screen())->availableGeometry();
    setPosition(std::clamp(point.x(), area.left(),
                           std::max(area.left(), area.right() + 1 - width())),
                std::clamp(point.y(), area.top(),
                           std::max(area.top(), area.bottom() + 1 - height())));
  }
  void makeLabels() {
    text = QImage(size() * devicePixelRatio(), QImage::Format_RGBA8888);
    text.setDevicePixelRatio(devicePixelRatio());
    text.fill(Qt::transparent);
    QPainter p(&text);
    p.setRenderHint(QPainter::Antialiasing);
    auto tag = [&](QRect box, QString str, int size) {
      auto font = p.font();
      font.setPixelSize(size);
      p.setFont(font);
      p.setPen(Qt::NoPen);
      p.setBrush(QColor(242, 246, 255, 244));
      p.drawRoundedRect(box, 10, 10);
      p.setPen(QColor("#243969"));
      p.drawText(box, Qt::AlignCenter, str);
    };
    auto font = p.font();
    font.setPixelSize(12);
    p.setFont(font);
    QString suffix =
        labels[pose] + (count > 1 ? QString(" ×%1").arg(count) : QString());
    QString str =
        p.fontMetrics().elidedText(
            name, Qt::ElideRight,
            std::max(12, 115 - p.fontMetrics().horizontalAdvance(suffix))) +
        " · " + suffix;
    tag({26, 175, 128, 26}, str, 12);
    if (total) {
      tag({0, 176, 24, 24}, "‹", 18);
      tag({156, 176, 24, 24}, "›", 18);
    }
    tag({151, 23, 23, 23}, "×", 15);
  }
  void render() {
    if (!isExposed() || mode == Concealed)
      return;
    if (text.isNull() || text.devicePixelRatio() != devicePixelRatio())
      makeLabels();
    float dt = float(clock.restart()) / 1000;
    auto sample = actor.advance(pose, slot, dt, animated);
    if (!renderer.draw(*this, text, sample)) {
      frame.stop();
      // 唤醒或换屏时 drawable 可能暂不可用，限次退避后等待下一次曝光。
      if (++failures <= 4)
        retry.start(60 * failures);
      else if (failures == 5)
        qWarning() << "角色帧暂不可用";
      return;
    }
    if (failures) {
      failures = 0;
      retry.stop();
      if (animated)
        frame.start(33);
    }
  }
  void send(const char *line) {
    if (linked) {
      puts(line);
      fflush(stdout);
    }
  }
  void choose(int direction) {
    if (linked) {
      send(direction > 0 ? "NEXT" : "PREV");
      return;
    }
    // 独立启动为演示模式，始终只保留一个模型。
    static const QStringList names = {"Pini", "设计", "开发", "测试",
                                      "产品", "审核", "运营"};
    total = names.size() - 1;
    slot = (slot + direction + names.size()) % names.size();
    name = names[slot];
    pose = avatar::Pose(slot);
    text = {};
    actor.press();
    actor.release();
    render();
  }

public:
  explicit Stage(bool ipc) : linked(ipc) {
    setSurfaceType(QSurface::MetalSurface);
    auto fmt = format();
    fmt.setAlphaBufferSize(8);
    setFormat(fmt);
    setFlags(Qt::FramelessWindowHint | Qt::WindowStaysOnTopHint |
             Qt::WindowDoesNotAcceptFocus | Qt::NoDropShadowWindowHint);
    resize(180, 210);
    setTitle(ipc ? "Pini Avatar" : "Pini Avatar · 独立演示");
    setPosition(screen()->availableGeometry().topLeft() + QPoint(60, 90));
    connect(&frame, &QTimer::timeout, this, &Stage::render);
    retry.setSingleShot(true);
    connect(&retry, &QTimer::timeout, this, &Stage::render);
    clock.start();
  }
  bool init() {
    create();
    if (!renderer.init(*this))
      return false;
    if (!linked) {
      mode = Pinned;
      choose(0);
      show();
    } else
      send("READY 1");
    return true;
  }
  bool receive(const QByteArray &bytes) {
    const auto json = QJsonDocument::fromJson(bytes).object();
    const int value = json["mode"].toInt(-1), action = json["pose"].toInt(-1);
    if (json["v"].toInt() != 1 || value < Concealed || value > Dragging ||
        action < 0 || action > avatar::Queued)
      return false;
    auto previousMode = mode;
    mode = Mode(value);
    if (mode == Concealed) {
      hide();
      frame.stop();
      text = {};
      name.clear();
      actor = {};
      grabbed = false;
      slot = 0;
      return true;
    }
    animated = json.value("motion").toBool();
    int next = json["slot"].toInt(-1);
    if (next < 0 || next > json["total"].toInt(-1) || next == INT_MAX)
      return false;
    if (slot != next && mode != Dragging) {
      actor.press();
      actor.release();
    }
    const QString label =
        next ? json["name"].toString().simplified().left(16) : QString("Pini");
    if (slot != next || pose != action || name != label ||
        total != json["total"].toInt() || count != json["count"].toInt())
      text = {};
    pose = avatar::Pose(action);
    name = label;
    slot = next;
    total = json["total"].toInt();
    count = json["count"].toInt();
    if (mode == Dragging || mode == Preview) {
      QPoint pos(json["x"].toInt(), json["y"].toInt());
      if (mode == Dragging) {
        if (previousMode != Dragging) {
          actor.grab(true);
          previous = pos;
        }
        const auto delta = pos - previous;
        previous = pos;
        actor.drag(delta.x(), delta.y());
        pos -= QPoint(90, 96);
      }
      moveInside(pos);
    } else if (previousMode == Dragging)
      actor.release();
    if (!isVisible())
      show();
    if (animated && isExposed())
      frame.start(33);
    else if (!animated)
      frame.stop();
    render();
    return true;
  }
  void exposeEvent(QExposeEvent *) override {
    if (isExposed() && mode != Concealed) {
      failures = 0;
      render();
      if (animated && !failures)
        frame.start(33);
    } else
      frame.stop();
  }
  void wheelEvent(QWheelEvent *e) override {
    if (!total || grabbed || (wheel.isValid() && wheel.elapsed() < 260))
      return;
    int dy = e->angleDelta().y();
    if (dy) {
      choose(dy < 0 ? 1 : -1);
      wheel.start();
    }
  }
  void mousePressEvent(QMouseEvent *e) override {
    if (e->button() != Qt::LeftButton)
      return;
    const auto point = e->position().toPoint();
    if (QRect(151, 23, 23, 23).contains(point)) {
      if (linked)
        send("HIDE");
      else
        close();
      return;
    }
    if (total && point.y() >= 175 && (point.x() < 25 || point.x() >= 155)) {
      choose(point.x() < 25 ? -1 : 1);
      return;
    }
    previous = e->globalPosition().toPoint();
    grabPoint = previous - position();
    grabbed = true;
    moving = false;
    actor.press();
  }
  void mouseMoveEvent(QMouseEvent *e) override {
    if (!grabbed)
      return;
    auto point = e->globalPosition().toPoint(), delta = point - previous;
    if (!moving) {
      if (delta.manhattanLength() < 6)
        return;
      moving = true;
      actor.grab(true);
    }
    previous = point;
    actor.drag(delta.x(), delta.y());
    moveInside(point - grabPoint);
  }
  void mouseReleaseEvent(QMouseEvent *) override {
    if (!grabbed)
      return;
    grabbed = false;
    actor.release();
  }
};
int main(int argc, char **argv) {
  QGuiApplication app(argc, argv);
  bool ipc = app.arguments().contains("--pini-ipc");
  Stage stage(ipc);
  if (!stage.init()) {
    qWarning() << "无法初始化骨骼或 Metal 渲染器";
    return 1;
  }
  if (!ipc)
    return app.exec();
  // 管道只由父进程持有；断开立即退出，不连接网络，不读取任何项目文件。
  signal(SIGPIPE, SIG_IGN);
  if (fcntl(0, F_SETFL, fcntl(0, F_GETFL) | O_NONBLOCK) < 0)
    return 1;
  QSocketNotifier input(0, QSocketNotifier::Read);
  QByteArray pending;
  QObject::connect(&input, &QSocketNotifier::activated, &app, [&] {
    char buf[4096];
    auto n = read(0, buf, sizeof(buf));
    if (n < 0 && (errno == EINTR || errno == EAGAIN))
      return;
    if (n <= 0) {
      app.quit();
      return;
    }
    pending.append(buf, n);
    if (pending.size() >= 4096) {
      if (!stage.receive(pending.left(4096)))
        app.exit(2);
      pending.remove(0, 4096);
    }
  });
  return app.exec();
}
