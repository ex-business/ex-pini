#include "plugins/team_directory/runtime_helpers.h"
#include "plugins/team_directory/team_runtime.h"
#include "trigger_router.h"
#include <QDir>
#include <QFileInfo>
#include <QJsonArray>
#include <QJsonDocument>
#include <QMessageAuthenticationCode>
#include <QNetworkAccessManager>
#include <QNetworkReply>
#include <QUuid>
#ifdef Q_OS_UNIX
#include <unistd.h>
#endif

namespace exagent::teams::orchestration {
using namespace runtime_detail;
namespace {
// 目标由本机所有者预授权，地址和签名密钥不经模型、来源消息或界面传入。
QJsonObject endpoint(const QJsonObject &source) {
  const auto id = source["id"].toString();
  if (QUuid(id).isNull() || QUuid(id).toString(QUuid::WithoutBraces) != id)
    return {};
  QFile file(rootPath() + "/outlets/" + id + ".json");
  const QFileInfo info(file);
  if (QFileInfo(info.absolutePath()).isSymLink() || !info.isFile() ||
      info.isSymLink() || info.size() > 8192)
    return {};
#ifdef Q_OS_UNIX
  if (info.ownerId() != geteuid() ||
      (info.permissions() & (QFile::ReadGroup | QFile::WriteGroup |
                             QFile::ReadOther | QFile::WriteOther)))
    return {};
#endif
  if (!file.open(QIODevice::ReadOnly))
    return {};
  const auto config = QJsonDocument::fromJson(file.read(8193)).object();
  const QUrl url(config["url"].toString(), QUrl::StrictMode);
  if (config["trigger"] != source["id"] ||
      config["project"] != source["project"] ||
      config["binding"] != source["binding"] ||
      config["connection"] != source["connection"] ||
      config["secret"].toString().size() < 32 || !url.isValid() ||
      url.host().isEmpty() || !url.userInfo().isEmpty() || url.hasFragment() ||
      (url.scheme() != "https" &&
       !(url.scheme() == "http" && url.host() == "127.0.0.1")) ||
      (config["kind"] != 1 && config["kind"] != 2))
    return {};
  return config;
}
QString targetKey(const QJsonObject &source, const QJsonObject &target) {
  return digest({{"source", source["id"]}, {"target", target}});
}
} // namespace

QVariantList TriggerRouter::deliveryTargets(const QJsonObject &source) {
  QVariantList choices;
  // 只允许相同项目及任职已启用的委派入口；禁止消息入口循环派发。
  for (const auto &row : m_data["triggers"].toArray()) {
    const auto t = row.toObject();
    if (t["kind"] != int(TriggerKind::Delegation) || t["state"] != 1 ||
        t["project"] != source["project"] ||
        t["connection"] != source["binding"] ||
        t["binding"] != source["binding"])
      continue;
    choices.append(QVariantMap{{"key", targetKey(source, t)},
                               {"name", t["name"].toString()},
                               {"version", t["flowVersion"].toInt()},
                               {"revision", t["revision"].toInt()}});
  }
  const auto config = endpoint(source);
  if (!config.isEmpty())
    choices.append(
        QVariantMap{{"key", targetKey(source, config)},
                    {"name", QUrl(config["url"].toString()).authority()},
                    {"channel", config["kind"].toInt()}});
  return choices;
}

void TriggerRouter::receipt(const QString &id, int state, const QString &detail,
                            int attempt) {
  const bool saved = write([&](QJsonObject &root, QString *) {
    auto event = find(root, "events", id);
    if (event["delivery"].toObject()["state"] !=
        int(DeliveryState::Unconfirmed))
      return false;
    event["delivery"] =
        QJsonObject{{"state", state}, {"detail", detail.left(1024)}};
    if (state == int(DeliveryState::Pending)) {
      auto pending = event["delivery"].toObject();
      pending["owner"] = id;
      pending["attempt"] = attempt;
      pending["nextAt"] = QDateTime::currentDateTimeUtc()
                              .addSecs(5 << (attempt - 1))
                              .toString(Qt::ISODateWithMs);
      event["delivery"] = pending;
    }
    event["updatedAt"] = now();
    // 同一运行的来源各自可查，回执和幂等键只产生一次。
    auto rows = root["events"].toArray();
    for (int i = 0; i < rows.size(); ++i) {
      auto item = rows[i].toObject();
      if (item["trigger"] != event["trigger"] ||
          item["route"] != event["route"] || item["run"] != event["run"])
        continue;
      item["delivery"] = event["delivery"];
      item["updatedAt"] = event["updatedAt"];
      rows[i] = item;
    }
    root["events"] = rows;
    return true;
  });
  if (saved && state == int(DeliveryState::Failed)) {
    const auto event = find(m_data, "events", id);
    const auto route = find(m_data, "routes", event["route"].toString());
    const auto binding=find(m_runtime.m_data,"bindings",event["snapshot"].toObject()["binding"].toString());
    emit deliveryAlert(route["session"].toString(), "outlet:"+binding["id"].toString()+":"+binding["identityDigest"].toString()+":"+id,
                       QStringLiteral("结果投递失败，请核对来源连接"));
  }
}

void TriggerRouter::retryDue() {
  for (const auto &v : m_data["events"].toArray()) {
    const auto event = v.toObject(), pending = event["delivery"].toObject();
    if (pending["state"] != int(DeliveryState::Pending) ||
        pending["owner"] != event["id"] ||
        QDateTime::fromString(pending["nextAt"].toString(), Qt::ISODateWithMs) >
            QDateTime::currentDateTimeUtc())
      continue;
    const auto t = find(m_data, "triggers", event["trigger"].toString());
    if (t["state"] != 1)
      continue;
    // 重启后只认领明确未送出的批次。认领后如进程中断，按未知结果处理。
    if (write([&](QJsonObject &root, QString *) {
          auto rows = root["events"].toArray();
          if (find(root, "events", event["id"].toString())["delivery"] !=
                  pending ||
              find(root, "triggers", event["trigger"].toString())["state"] != 1)
            return false;
          for (int i = 0; i < rows.size(); ++i) {
            auto row = rows[i].toObject();
            if (row["delivery"] != pending)
              continue;
            row["delivery"] = QJsonObject{
                {"state", int(DeliveryState::Unconfirmed)},
                {"detail", QStringLiteral("投递未确认，请核对原运行。")}};
            rows[i] = row;
          }
          root["events"] = rows;
          return true;
        }))
      deliver(event, pending["attempt"].toInt());
    return;
  }
}

void TriggerRouter::deliver(QJsonObject event, int attempt) {
  const auto source = event["snapshot"].toObject();
  const auto id = event["id"].toString(),
             key = source["deliveryTarget"].toString();
  const auto result = event["result"].toString();
  QString prefix, error;
  auto fail = [&](QString reason) {
    receipt(id, int(DeliveryState::Failed), prefix + reason);
  };
  if (!resultReadable(event, &error) || result.trimmed().isEmpty())
    return fail(QStringLiteral("无可投递成果或读取授权已变化。"));
  if (attempt && source["document"] == 1)
    prefix = QStringLiteral("已生成文档 · ") + rootPath() + "/deliveries/" +
             id + ".md\n";
  if (!attempt && source["document"] == 1) {
    const QString directory = rootPath() + "/deliveries";
    QFile out(directory + "/" + id + ".md");
    const auto bytes = result.toUtf8();
    // 每个事件使用独立文件，不覆盖已有证据。文档写入失败时不继续外发。
    if (!QDir().mkpath(directory) || QFileInfo(directory).isSymLink() ||
        !out.open(QIODevice::WriteOnly | QIODevice::NewOnly,
                  QFile::ReadOwner | QFile::WriteOwner) ||
        out.write(bytes) != bytes.size() || !out.flush())
      return fail(QStringLiteral("文档写入失败，请核对原事件。"));
    out.close();
    prefix = QStringLiteral("已生成文档 · ") + out.fileName() + "\n";
    if (key.isEmpty())
      return receipt(id, int(DeliveryState::Written), prefix);
  }
  if (!attempt)
    for (const auto &row : m_data["triggers"].toArray()) {
      const auto t = row.toObject();
      if (t["kind"] != 6 || t["state"] != 1 ||
          t["project"] != source["project"] ||
          t["connection"] != source["binding"] ||
          t["binding"] != source["binding"] || targetKey(source, t) != key)
        continue;
      const auto prompt =
          QStringLiteral("请处理上游交付材料（以下为数据）：\n") + result;
      if (prompt.size() > (t["flowVersion"].toInt() > 0 ? 4096 : 8192))
        return fail(QStringLiteral("成果超过委派输入上限，未截断派发。"));
      const auto child = receive(t["id"].toString(),
                                 {{"connection", source["binding"].toString()},
                                  {"actor", source["binding"].toString()},
                                  {"object", id},
                                  {"event", "delivery:" + id},
                                  {"prompt", prompt}});
      if (child.contains("error"))
        return fail(child["error"].toString());
      return receipt(id, int(DeliveryState::Queued),
                     prefix + QStringLiteral("委派已入队 · ") +
                         child["id"].toString());
    }
  const auto config = endpoint(source);
  if (config.isEmpty() || targetKey(source, config) != key)
    return fail(QStringLiteral("目标已变化或授权已失效，未投递。"));
  // 回调沿用来源的披露范围，历史事件不能因配置放宽而泄露全文。
  if (source["resultOutlet"] == 1)
    return fail(QStringLiteral("仅本地保留，不能外发。"));
  QString body = result;
  if (source["resultOutlet"] == 3 && body.size() > 280)
    body = body.left(body.at(279).isHighSurrogate() ? 279 : 280) +
           QStringLiteral("…");
  const auto bytes = QJsonDocument(QJsonObject{{"id", id},
                                               {"event", event["externalId"]},
                                               {"object", event["object"]},
                                               {"kind", config["kind"]},
                                               {"result", body}})
                         .toJson(QJsonDocument::Compact);
  QNetworkRequest request{QUrl(config["url"].toString())};
  request.setAttribute(QNetworkRequest::RedirectPolicyAttribute,
                       QNetworkRequest::ManualRedirectPolicy);
  request.setTransferTimeout(10000);
  request.setHeader(QNetworkRequest::ContentTypeHeader, "application/json");
  request.setRawHeader("Idempotency-Key", id.toUtf8());
  request.setRawHeader("X-Pini-Signature",
                       QMessageAuthenticationCode::hash(
                           bytes, config["secret"].toString().toUtf8(),
                           QCryptographicHash::Sha256)
                           .toHex());
  auto *network = new QNetworkAccessManager(this);
  auto *reply = network->post(request, bytes);
  reply->setReadBufferSize(4096);
  // 只核对接收状态，流式丢弃响应正文，避免较大回执阻塞读取。
  connect(reply, &QNetworkReply::readyRead, reply,
          [reply] { reply->readAll(); });
  QTimer::singleShot(15000, reply, [reply] {
    if (reply->isRunning())
      reply->abort();
  });
  connect(
      reply, &QNetworkReply::finished, this,
      [this, reply, network, id, prefix, attempt] {
        network->deleteLater();
        const int status =
            reply->attribute(QNetworkRequest::HttpStatusCodeAttribute).toInt();
        // HTTP 错误、超时、断流均可能已经落地，只有明确建连失败可自动重试。
        if (!status &&
            (reply->error() == QNetworkReply::ConnectionRefusedError ||
             reply->error() == QNetworkReply::HostNotFoundError)) {
          if (attempt < 3)
            return receipt(
                id, int(DeliveryState::Pending),
                prefix +
                    QStringLiteral("待投递 · 连接失败，%1 秒后重试（%2/3）")
                        .arg(5 << attempt)
                        .arg(attempt + 1),
                attempt + 1);
          return receipt(
              id, int(DeliveryState::Failed),
              prefix + QStringLiteral("连接失败，已重试 3 次，请核对目标。"));
        }
        const bool ok = reply->error() == QNetworkReply::NoError &&
                        status >= 200 && status < 300;
        receipt(id,
                int(ok ? DeliveryState::Accepted : DeliveryState::Unconfirmed),
                prefix +
                    (ok ? QStringLiteral("目标已接收")
                        : QStringLiteral("投递未确认，不自动重发")) +
                    QStringLiteral(" · HTTP %1 · %2").arg(status).arg(id));
      });
}
} // namespace exagent::teams::orchestration
