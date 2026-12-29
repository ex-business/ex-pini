#pragma once
#include "runtime/workflow/web_delivery_limits.h"
#include <QFileInfo>
#include <QRegularExpression>

namespace exagent::teams::delivery::web {
// 预览、启动和取证使用相同的本机可执行文件清单，不接受模型提供的程序路径。
inline QString nodePath() {
  for (auto path:{"/opt/homebrew/bin/node","/usr/local/bin/node","/usr/bin/node"})
    if (const QFileInfo file(path); file.isFile() && file.isExecutable()) return path;
  return {};
}
inline QString chromePath() {
  for (auto path:{"/Applications/Google Chrome.app/Contents/MacOS/Google Chrome","/usr/bin/google-chrome","/usr/bin/chromium"})
    if (const QFileInfo file(path); file.isFile() && file.isExecutable()) return path;
  return {};
}
inline QString environmentIssue() {
  if (nodePath().isEmpty()) return QStringLiteral("未找到可用的 Node.js，无法执行本机离线取证。请先核对环境。");
  if (chromePath().isEmpty()) return QStringLiteral("未找到可用的本机 Chrome 或 Chromium，无法离线取证。请先核对环境。");
  return {};
}
inline QString capabilitySummary(int supplementLimit=deliveryPlan::webSupplementLimit) {
  return QStringLiteral("离线桌面浏览器 · 视口宽 %1–%2、高 %3–%4 像素 · 同版自动补验最多 %5 轮。"
                        "每组最多 63 个动作，按时长和记录容量核算。支持点击、拖动、定向滚轮、键盘、聚焦文本框输入、截图与重载。跨班和跨日统计可用业务日期和真实流水核对，不支持关页后跨夜续接，不得自行增加自然跨夜实测。新项目如需导出报表，可明确采用合成数据 CSV 并单独列入验收，启动确认后方可取证。窄屏不代表真机，不能证明真实触摸、实际听感或故障注入结果。")
      .arg(deliveryPlan::webMinWidth).arg(deliveryPlan::webMaxWidth)
      .arg(deliveryPlan::webMinHeight).arg(deliveryPlan::webMaxHeight).arg(supplementLimit);
}
// 只判断当前取证项的否定和另验范围。“无需联网，但必须真机实测”不能把后者一并放过。
inline bool separatelyVerified(const QString &line, qsizetype start, qsizetype end) {
  static const QRegularExpression before(QStringLiteral(
      R"((?:无需|禁止|不得|不含|不要求|不做|不作为|不需要|不依赖|不包含|不支持|不能证明|不代表|另验|待验|另行|留给|仅静态核对)\s*[：:]?\s*(?:(?:本批|本次|进行|执行|覆盖|验证|实测|测试|验收|检查|支持|使用|提供|在|对|的|该|用)\s*)*$)"));
  static const QRegularExpression after(QStringLiteral(
      R"(^\s*[（(：:]?\s*(?:本批|本次)?(?:另验|待验|另行|留给|不纳入|不要求|无需|不作为|不在本|仅静态核对))"));
  return before.match(line.left(start)).hasMatch() || after.match(line.mid(end)).hasMatch();
}
// 视口标签可在尺寸前后，也可由多个尺寸共用。只跨越尺寸清单和短连接词，不把图标、素材尺寸当成窗口。
inline QString preflight(const QString &criteria, const QString &section = QStringLiteral("验收")) {
  const auto unavailable = environmentIssue();
  if (!unavailable.isEmpty()) return unavailable;
  static const auto size = QStringLiteral(R"((?<!\d)(\d{1,5})\s*[×xX*]\s*(\d{1,5})(?!\d))");
  static const auto viewport = QStringLiteral("(?:视口|窗口|屏幕|分辨率|桌面端|窄屏|宽屏)");
  static const QRegularExpression dimensions(size);
  static const QRegularExpression join(QStringLiteral(R"(^\s*(?:、|，|,|和|与|或|及|以及|或者|/)\s*$)"));
  static const QRegularExpression left(viewport +
      QStringLiteral(R"((?:尺寸|大小|分辨率|宽高|要求|必须|需|应|须|请|支持|设置|调整|切换|分别|为|至少|不低于|实测|验证|下|含|包括|覆盖|采用|使用|到|至|按|[：:（(=]|\s)*$)"));
  static const QRegularExpression right(
      QStringLiteral(R"(^\s*(?:px|像素)?\s*(?:的|下的|三档|两档|等|[）)])?\s*(?:浏览器|桌面|页面|测试)?\s*)") + viewport);
  static const QRegularExpression physical(QStringLiteral(
      "自然跨夜实测|关页跨夜实测|真实跨夜观察|真机实测|真机验证|真机触控|实机触摸|真人试玩|真实手机触摸|真实触摸|人工试听|实际听感|实际听到|"
      "(?:实测|验证|注入|模拟)(?:存储禁用|存储不可用|损坏存档|断网故障)|(?:故障注入|关闭浏览器后重新打开)(?:验证|实测)"));
  static const QRegularExpression listing(QStringLiteral(R"(^\s*(?:、|和|或|及|与|以及|或者|/)\s*$)"));
  static const QRegularExpression artwork(QStringLiteral(
      R"((?:图标|海报|插图|图片|图像|素材|贴图|纹理|画布|原图|照片|插画|背景图|精灵图|Logo|SVG)\s*(?:的|原始|资源|导出)?\s*$)"),
      QRegularExpression::CaseInsensitiveOption);
  int row = 0;
  for (const auto &line : criteria.split('\n')) {
    ++row;
    auto devices = physical.globalMatch(line);
    while (devices.hasNext()) {
      const auto device = devices.next();
      // 仅共用明确并列的取证项。“不要求真机验证或人工试听”和“无需登录并实测”作用域不同。
      auto end = device.capturedEnd();
      while (devices.hasNext()) {
        const auto next = devices.peekNext();
        if (!listing.match(line.mid(end, next.capturedStart() - end)).hasMatch()) break;
        end = devices.next().capturedEnd();
      }
      if (!separatelyVerified(line, device.capturedStart(), end))
        return QStringLiteral("%1第 %2 行“%3”需要额外设备或验证环境。请保留原要求，先明确哪些需单独验收。")
            .arg(section).arg(row).arg(device.captured());
    }
    auto it = dimensions.globalMatch(line);
    while (it.hasNext()) {
      // 清单统一匹配视口标签及否定，仍逐个核验上下限。只跨越明确的连接词，不能跨过其他数字或新要求。
      const auto first = it.next();
      auto last = first;
      int badWidth = -1, badHeight = -1;
      for (;;) {
        const int w = last.captured(1).toInt(), h = last.captured(2).toInt();
        if (badWidth < 0 && (w < deliveryPlan::webMinWidth || w > deliveryPlan::webMaxWidth ||
                            h < deliveryPlan::webMinHeight || h > deliveryPlan::webMaxHeight)) {
          badWidth = w;
          badHeight = h;
        }
        if (!it.hasNext()) break;
        const auto next = it.peekNext();
        if (!join.match(line.mid(last.capturedEnd(), next.capturedStart() - last.capturedEnd())).hasMatch()) break;
        last = it.next();
      }
      if (badWidth < 0) continue;
      const auto prefix = left.match(line.left(first.capturedStart()));
      const auto suffix = right.match(line.mid(last.capturedEnd()));
      if (!prefix.hasMatch() && !suffix.hasMatch()) continue;
      const auto start = prefix.hasMatch() ? prefix.capturedStart() : first.capturedStart();
      const auto end = last.capturedEnd() + (suffix.hasMatch() ? suffix.capturedLength() : 0);
      if (!suffix.hasMatch() && prefix.captured().startsWith(QStringLiteral("分辨率")) &&
          artwork.match(line.left(start)).hasMatch()) continue;
      if (separatelyVerified(line, start, end)) continue;
      return QStringLiteral("%1第 %2 行的 %3×%4 超出本机离线取证范围。")
          .arg(section).arg(row).arg(badWidth).arg(badHeight) + capabilitySummary();
    }
  }
  return {};
}
}
