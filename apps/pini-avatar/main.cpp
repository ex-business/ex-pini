#include "controls.h"
#include "metal_renderer.h"
#include <QCursor>
#include <QElapsedTimer>
#include <QGuiApplication>
#include <QJsonDocument>
#include <QJsonObject>
#include <QKeyEvent>
#include <QMouseEvent>
#include <QStyleHints>

#include <QScreen>
#include <QSocketNotifier>
#include <QTimer>
#include <algorithm>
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
  QTimer frame, retry, hoverTimer;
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
  Controls controls;
  float opacity = 0;
  void syncPointer() {
    // macOS 未激活的透明窗口可能收不到
    // Enter/Leave。只计算本窗口命中，不保存坐标或抢焦点。
    if (grabbed || mode == Dragging || mode == Concealed || !isExposed())
      return;
    const auto point = mapFromGlobal(QCursor::pos());
    actor.lookAt(point.x(), point.y());
    const bool inside = QRect(QPoint(), size()).contains(point);
    const bool changed = controls.inside != inside;
    controls.inside = inside;
    const auto hovered =
        inside ? controls.hit(point, total > 0) : Controls::None;
    if (changed || hovered != controls.hovered) {
      controls.hovered = hovered;
      text = {};
    }
  }
  void updateControls() {
    text = {};
    if (!frame.isActive())
      render();
  }
  void activateControl(Controls::Item item) {
    if (item == Controls::Close) {
      if (linked)
        send("HIDE");
      else
        close();
    } else if (total && (item == Controls::Previous || item == Controls::Next))
      choose(item == Controls::Next ? 1 : -1);
  }
  void makeLabels() {
    const auto suffix =
        labels[pose] + (count > 1 ? QString(" ×%1").arg(count) : QString());
    text = controls.paint(devicePixelRatio(), name, suffix, total > 0);
  }
  void render() {
    if (!isExposed() || mode == Concealed)
      return;
    syncPointer();
    if (text.isNull() || text.devicePixelRatio() != devicePixelRatio())
      makeLabels();
    float dt = float(clock.restart()) / 1000;
    auto sample = actor.advance(pose, slot, dt, animated);
    // 只调整叠加层透明度，不移动骨架，不在淡入期间反复上传文字纹理。
    float delta = animated ? std::min(dt, .05f) / .12f : 1.f;
    opacity =
        std::clamp(opacity + (controls.shown() ? delta : -delta), 0.f, 1.f);
    if (!renderer.draw(*this, text, sample, opacity)) {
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
             Qt::NoDropShadowWindowHint);
    // macOS 上显示助手不抢聊天焦点，用户主动切入窗口后可以 Tab 操作。
    setProperty("_q_showWithoutActivating", true);
    connect(QGuiApplication::styleHints(), &QStyleHints::colorSchemeChanged,
            this, [this] { updateControls(); });
    resize(180, 210);
    setTitle(ipc ? "Pini Avatar" : "Pini Avatar · 独立演示");
    setPosition(screen()->availableGeometry().topLeft() + QPoint(60, 90));
    connect(&frame, &QTimer::timeout, this, &Stage::render);
    // 动画开启时共享现有帧时钟，关闭动画时仅命中状态变更才重绘。
    hoverTimer.setInterval(80);
    connect(&hoverTimer, &QTimer::timeout, this, [this] {
      syncPointer();
      if (text.isNull())
        render();
    });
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
      retry.stop();
      hoverTimer.stop();
      frame.stop();
      text = {};
      name.clear();
      controls = {};
      opacity = 0;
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
    if (!total && controls.focused != Controls::Close)
      controls.focused = Controls::None;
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
    if (!animated && isExposed())
      hoverTimer.start();
    else
      hoverTimer.stop();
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
      if (!animated)
        hoverTimer.start();
    } else {
      frame.stop();
      hoverTimer.stop();
    }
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
  bool event(QEvent *e) override {
    switch (e->type()) {
    case QEvent::Enter:
      controls.inside = true;
      updateControls();
      break;
    case QEvent::Leave:
      controls.inside = false;
      controls.hovered = Controls::None;
      updateControls();
      break;
    case QEvent::FocusOut:
      controls.focused = Controls::None;
      updateControls();
      break;
    default:
      break;
    }
    return QWindow::event(e);
  }
  void keyPressEvent(QKeyEvent *e) override {
    if (grabbed || e->modifiers() & (Qt::ControlModifier | Qt::AltModifier |
                                     Qt::MetaModifier))
      return;
    switch (e->key()) {
    case Qt::Key_Tab:
    case Qt::Key_Backtab:
      controls.cycle(e->key() == Qt::Key_Backtab ||
                         e->modifiers().testFlag(Qt::ShiftModifier),
                     total > 0);
      break;
    case Qt::Key_Escape:
      if (controls.focused == Controls::None)
        activateControl(Controls::Close);
      controls.focused = Controls::None;
      break;
    case Qt::Key_Left:
    case Qt::Key_Right:
      if (total) {
        controls.focused =
            e->key() == Qt::Key_Left ? Controls::Previous : Controls::Next;
        if (!e->isAutoRepeat())
          activateControl(controls.focused);
      }
      break;
    case Qt::Key_Space:
    case Qt::Key_Enter:
    case Qt::Key_Return:
      if (!e->isAutoRepeat())
        activateControl(controls.focused);
      break;
    default:
      QWindow::keyPressEvent(e);
      return;
    }
    updateControls();
  }
  void mousePressEvent(QMouseEvent *e) override {
    if (e->button() != Qt::LeftButton)
      return;
    const auto point = e->position().toPoint();
    // 控件尚未显现时不要把透明区的点击当作关闭或切换。
    const auto item = controls.hit(point, total > 0);
    if (item != Controls::None && opacity < .15f)
      return;
    controls.focused = Controls::None;
    controls.inside = true;
    updateControls();
    if (item != Controls::None) {
      activateControl(item);
      return;
    }
    if (point.y() >= 175 || point.y() < 28)
      return;
    previous = e->globalPosition().toPoint();
    grabPoint = previous - position();
    grabbed = true;
    moving = false;
    actor.press();
  }
  void mouseMoveEvent(QMouseEvent *e) override {
    if (!grabbed) {
      auto item = controls.hit(e->position().toPoint(), total > 0);
      if (controls.hovered != item) {
        controls.hovered = item;
        updateControls();
      }
      return;
    }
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
