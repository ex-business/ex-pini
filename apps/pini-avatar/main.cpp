#include "controls.h"
#include "interaction.h"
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
#include <QThreadPool>
#include <QTimer>
#include <algorithm>
#include <csignal>
#include <fcntl.h>
#include <optional>
#include <unistd.h>

enum Mode { Concealed, Preview, Pinned, Employee, Dragging };
static const QStringList labels = {"空闲",     "工作中",   "运行中", "完成",
                                   "等你确认", "需要处理", "排队中"};
class Stage final : public QWindow {

  Renderer renderer;
  // 仅一帧在渲染线程执行。交换链繁忙时覆盖待发帧，鼠标和宿主消息不等待 Metal。
  QThreadPool renderQueue;
  struct Submission {
    avatar::Frame sample;
    QImage labels;
    float alpha;
  };
  std::optional<Submission> queuedFrame;
  bool rendering = false;
  quint64 generation = 0;
  void invalidateFrame() {
    ++generation;
    queuedFrame.reset();
  }
  avatar::Motion actor;
  avatar::Pose pose = avatar::Idle;
  QTimer frame, retry, hoverTimer;
  int failures = 0;
  QElapsedTimer clock, wheel;
  QImage text;
  QThreadPool labelQueue;
  bool painting = false, dirty = true;
  quint64 labelRevision = 0;
  void dirtyLabels() {
    ++labelRevision;
    dirty = true;
  }
  QString name = "Pini";
  bool linked, animated = true, grabbed = false, moving = false;
  Mode mode = Concealed;
  QPoint grabPoint, previous;
  int projection = 0, slot = 0, total = 0, count = 0;

  avatar::Frame last{};
  Interaction gestures;
  Dock dock;
  QTimer pending;
  int ticket = 0;
  float strength = 0;
  bool secondPress = false;
  void settle() {
    if (!dock.edge)
      return;
    if (dock.window.height() >= 350) {
      auto p = dock.anchor();
      auto *s = QGuiApplication::screenAt(p + QPoint(90, 105));
      if (s && s->availableGeometry().contains(QRect(p, size()))) {
        setPosition(p);
        return;
      }
    }
    dock.edge = 0;
    moveInside(position());
  }
  void cancelTouch() {
    pending.stop();
    gestures = {};
    actor.cancel();
    grabbed = moving = false;
    dock.hint = 0;
  }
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
    actor.nearby = QRect(QPoint(), size()).contains(point);
    const bool inside = gestures.hover(point, actor.nearby, actor.mood);
    const bool changed = controls.inside != inside;
    controls.inside = inside;
    const auto hovered =
        inside ? controls.hit(point, total > 0) : Controls::None;
    if (changed || hovered != controls.hovered) {
      controls.hovered = hovered;
      dirtyLabels();
    }
  }
  void updateControls() {
    dirtyLabels();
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
    // 中文字体首次回退可能耗时。离屏排版不占用交互或 Metal
    // 线程，只接收最新状态。
    const bool dark =
        QGuiApplication::styleHints()->colorScheme() == Qt::ColorScheme::Dark;
    painting = true;
    labelQueue.start([this, suffix, dark, scale = devicePixelRatio(),
                      employee = name, multiple = total > 0, layout = controls,
                      version = labelRevision] {
      const auto image = layout.paint(scale, employee, suffix, multiple, dark);
      QMetaObject::invokeMethod(
          this,
          [this, version, image] {
            painting = false;
            if (!isExposed() || mode == Concealed)
              return;
            if (version == labelRevision) {
              text = image;
              dirty = false;
            }
            if (!frame.isActive())
              render();
          },
          Qt::QueuedConnection);
    });
  }
  void render() {
    if (!isExposed() || mode == Concealed)
      return;
    syncPointer();
    if (text.isNull() || text.devicePixelRatio() != devicePixelRatio()) {
      dirtyLabels();
      text = QImage(size() * devicePixelRatio(), QImage::Format_RGBA8888);
      text.setDevicePixelRatio(devicePixelRatio());
      text.fill(Qt::transparent);
      opacity = 0;
    }
    if (dirty && !painting)
      makeLabels();
    float dt = float(clock.restart()) / 1000;
    auto sample = actor.advance(pose, slot, projection, dt, animated);
    sample.prop[1] = dock.hint;
    // 互动时提升刷新率，静置后退回低频；关闭动态时由事件驱动。
    if (animated) {
      // 向上取整，避免 16ms 定时器持续领先 60Hz 交换链并阻塞点击。
      const auto hz = screen()->refreshRate();
      const int interactive =
          qCeil(1000. / (hz >= 24 ? std::min(60., double(hz)) : 60.));
      const int period =
          (grabbed || mode == Dragging || actor.nearby || actor.active() ||
           pose == avatar::Work || pose == avatar::Run || opacity > 0)
              ? interactive
              : 66;
      if (frame.interval() != period)
        frame.setInterval(period);
    }
    // 只调整叠加层透明度，不移动骨架，不在淡入期间反复上传文字纹理。
    float delta = animated ? std::min(dt, .05f) / .12f : 1.f;
    opacity = std::clamp(
        opacity + (controls.shown() ? (dirty ? 0.f : delta) : -delta), 0.f,
        1.f);
    submit({sample, text, opacity});
  }
  void submit(const Submission &packet) {
    if (rendering) {
      queuedFrame = packet;
      return;
    }
    rendering = true;
    renderQueue.start([this, packet, epoch = generation] {
      // 工作线程仅读取帧快照，不访问 QWindow 或可变交互状态。
      const bool ok = renderer.draw(packet.labels, packet.sample, packet.alpha);
      QMetaObject::invokeMethod(
          this,
          [this, sample = packet.sample, epoch, ok] {
            rendering = false;
            if (!isExposed() || mode == Concealed) {
              queuedFrame.reset();
              return;
            }
            if (epoch == generation)
              completeFrame(sample, ok);
            if (queuedFrame) {
              auto latest = *queuedFrame;
              queuedFrame.reset();
              submit(latest);
            }
          },
          Qt::QueuedConnection);
    });
  }
  void completeFrame(const avatar::Frame &sample, bool ok) {
    if (!ok) {
      queuedFrame.reset();
      frame.stop();
      // 唤醒或换屏时 drawable 可能暂不可用，限次退避后等待下一次曝光。
      if (++failures <= 4)
        retry.start(60 * failures);
      else if (failures == 5)
        qWarning() << "角色帧暂不可用";
      return;
    }
    last = sample;
    if (failures) {
      failures = 0;
      retry.stop();
      if (animated)
        frame.start();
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
    render();
  }

public:
  ~Stage() override {
    // 必须先收回渲染线程，再释放图层与网格。
    labelQueue.waitForDone();
    renderQueue.waitForDone();
  }
  explicit Stage(bool ipc) : linked(ipc) {
    renderQueue.setMaxThreadCount(1);
    labelQueue.setMaxThreadCount(1);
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
    frame.setTimerType(Qt::PreciseTimer);
    frame.setInterval(66);
    pending.setSingleShot(true);
    pending.setTimerType(Qt::PreciseTimer);
    connect(&pending, &QTimer::timeout, this, [this] {
      if (!grabbed && animated && isExposed())
        actor.jump(strength);
    });
    connect(qGuiApp, &QGuiApplication::screenRemoved, this, [this] {
      cancelTouch();
      dock.edge = 0;
      moveInside(position());
    });
    connect(qGuiApp, &QGuiApplication::applicationStateChanged, this,
            [this](Qt::ApplicationState state) {
              if (state == Qt::ApplicationActive) {
                moveInside(position());
                settle();
              }
            });
    connect(&frame, &QTimer::timeout, this, &Stage::render);
    // 动画开启时共享现有帧时钟，关闭动画时仅命中状态变更才重绘。
    hoverTimer.setInterval(80);
    connect(&hoverTimer, &QTimer::timeout, this, [this] {
      syncPointer();
      if (dirty || text.isNull())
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
      cancelTouch();
      dock = {};
      ticket = 0;
      invalidateFrame();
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
    // 只根据当前投影的连续状态决定是否庆祝，切换员工不再模拟点击。
    const int serial = json["ticket"].toInt();
    if (slot != next || projection != json["projection"].toInt() ||
        ticket != serial) {
      invalidateFrame();
      cancelTouch();
      actor = {};
    }
    ticket = serial;
    actor.job = std::clamp(json["job"].toInt(), 0, int(avatar::Reviewer));
    dock.window = QRect(json["left"].toInt(), json["top"].toInt(),
                        json["width"].toInt(), json["height"].toInt());
    if (mode == Dragging || mode == Preview)
      dock.edge = 0;
    else if (!grabbed)
      settle();
    projection = json["projection"].toInt();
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
    if (animated && isExposed() && !frame.isActive())
      frame.start();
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
        frame.start();
      if (!animated)
        hoverTimer.start();
    } else {
      invalidateFrame();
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
    case QEvent::UngrabMouse:
      if (grabbed)
        cancelTouch();
      break;
    case QEvent::Enter:
      updateControls();
      break;
    case QEvent::Leave:
      controls.inside = false;
      controls.hovered = Controls::None;
      updateControls();
      break;
    // 原生响应视图持有键盘焦点时，窗口失活也要取消未完成的抓取。
    case QEvent::WindowDeactivate:
    case QEvent::FocusOut:
      if (grabbed)
        cancelTouch();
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

    updateControls();
    if (item != Controls::None) {
      activateControl(item);
      return;
    }
    gestures.pressed = renderer.pick(point, last);
    if (gestures.pressed == avatar::Outside)
      return;
    // 部分系统只投递两组按下和松开。统一在第二次松开后判定，允许中途转为拖动。
    secondPress =
        pending.isActive() && gestures.pressed == avatar::Body &&
        (e->globalPosition().toPoint() - previous).manhattanLength() <=
            QGuiApplication::styleHints()->mouseDoubleClickDistance();
    pending.stop();
    gestures.held.start();
    previous = e->globalPosition().toPoint();
    grabPoint = previous - position();
    grabbed = true;
    moving = false;
    actor.press();
  }
  void mouseDoubleClickEvent(QMouseEvent *e) override {
    if (!grabbed)
      mousePressEvent(e);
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
      if (delta.manhattanLength() <
          QGuiApplication::styleHints()->startDragDistance())
        return;
      moving = true;
      dock.edge = 0;
      actor.grab(true);
    }
    previous = point;
    actor.drag(delta.x(), delta.y());
    moveInside(point - grabPoint);
    dock.approach(position());
    if (!animated)
      render();
  }
  void mouseReleaseEvent(QMouseEvent *e) override {
    if (!grabbed || e->button() != Qt::LeftButton)
      return;
    grabbed = false;
    if (moving) {
      moving = false;
      actor.release();
      dock.edge = dock.hint;
      dock.hint = 0;
      settle();
      if (!animated)
        render();
      return;
    }
    actor.cancel();
    auto zone = gestures.tap();
    if (secondPress && ticket > 0 && slot > 0 && mode == Employee &&
        zone == avatar::Body) {
      send(("OPEN " + QByteArray::number(ticket)).constData());
      return;
    }
    if (zone == avatar::Body) {
      strength = std::min(550LL, gestures.held.elapsed()) / 1000.f;
      pending.start(QGuiApplication::styleHints()->mouseDoubleClickInterval());
    } else if (animated)
      actor.mood.touch(zone);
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
