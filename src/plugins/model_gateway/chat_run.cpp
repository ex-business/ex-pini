#include "agent/context/engine.h"
#include "chat_run.h"
#include "agent/openai/file_tools.h"
#include "agent/openai/image_input.h"
#include "connection.h"
#include "domain/agent/account_status.h"
#include "domain/content/content_block.h"
#include <QJsonDocument>
#include <QUuid>
namespace exagent::gateway {
using State = content::TaskState;
ChatRun::ChatRun(QJsonObject spec, QObject *parent)
    : RuntimeRun(parent), m_spec(std::move(spec)) {
  m_timeout.setSingleShot(true);
  m_timeout.setInterval(90000);
  connect(&m_timeout, &QTimer::timeout, this, [this] {
    finish(int(State::Interrupted),
           QStringLiteral("模型请求超时，未重放任务。"));
  });
  m_flush.setSingleShot(true);
  m_flush.setInterval(32);
  connect(&m_flush, &QTimer::timeout, this, &ChatRun::flush);
}
void ChatRun::publish(QJsonObject e) {
  e.insert("runId", m_spec["runId"]);
  e.insert("conversationId", m_spec["conversationId"]);
  emit produced(e);
}
void ChatRun::start() {
  QString error;
  if (!validate(m_spec["gateway"].toObject(), &error)) {
    finish(int(State::Failed), error);
    return;
  }
  if (m_spec["reconcile"].toBool() ||
      m_spec["model"].toString().trimmed().isEmpty()) {
    finish(int(State::Failed),
           QStringLiteral("请指定模型；中断回合需发送新消息，不自动重放。"));
    return;
  }
  m_key = credential(m_spec["credentialFile"].toString(), &error);
  if (m_key.isEmpty()) {
    finish(int(State::Failed), error);
    return;
  }
  m_messages = m_spec["history"].toArray();
  if (!context::historyFits(m_messages)) {
    finish(int(State::Failed),
           QStringLiteral("模型历史超过上下文上限，请拆分会话。"));
    return;
  }
  QJsonArray content{QJsonObject{{"type", "input_text"},
                                 {"text", m_spec["context"].toString() + "\n" +
                                              m_spec["prompt"].toString()}}};
  if (!m_spec["images"].toArray().isEmpty() &&
      m_spec["gateway"].toObject()["images"] != 1) {
    finish(int(State::Failed), QStringLiteral("当前模型连接未启用图片能力。"));
    return;
  }
  if (!openai::imageInput(m_spec["images"].toArray(), content, error)) {
    finish(int(State::Failed), error);
    return;
  }
  QJsonArray parts;
  for (const auto &v : content) {
    const auto p = v.toObject();
    parts.append(
        p["type"] == "input_text"
            ? QJsonObject{{"type", "text"}, {"text", p["text"]}}
            : QJsonObject{{"type", "image_url"},
                          {"image_url", QJsonObject{{"url", p["image_url"]}}}});
  }
  m_messages.append(QJsonObject{{"role", "user"}, {"content", parts}});
  publish({{"kind", "turn"}, {"turnId", m_spec["runId"]}});
  send();
}
void ChatRun::send() {
  if (m_done)
    return;
  if (++m_rounds > 12) {
    finish(int(State::Interrupted), QStringLiteral("模型工具轮数达到上限。"));
    return;
  }
  m_calls.clear();
  m_text.clear();
  m_delta.clear();
  m_reason.clear();
  m_complete = false;
  m_buffer.clear();
  m_item = QUuid::createUuid().toString(QUuid::WithoutBraces);
  QJsonObject body{{"model", m_spec["model"]},
                   {"messages", m_messages},
                   {"stream", true},
                   {"stream_options", QJsonObject{{"include_usage", true}}}};
  if (m_spec["gateway"].toObject()["tools"] == 1) {
    QJsonArray tools;
    for (const auto &v : openai::fileTools(m_spec["write"].toBool())) {
      auto function = v.toObject();
      function.remove("type");
      tools.append(QJsonObject{{"type", "function"}, {"function", function}});
    }
    body.insert("tools", tools);
  }
  QNetworkRequest request(endpoint(m_spec["gateway"].toObject()));
  request.setHeader(QNetworkRequest::ContentTypeHeader, "application/json");
  request.setRawHeader("Authorization", "Bearer " + m_key);
  request.setAttribute(QNetworkRequest::RedirectPolicyAttribute,
                       QNetworkRequest::ManualRedirectPolicy);
  auto *reply = m_network.post(
      request, QJsonDocument(body).toJson(QJsonDocument::Compact));
  reply->setReadBufferSize(2097153);
  m_reply = reply;
  m_timeout.start();
  connect(reply, &QNetworkReply::readyRead, this, &ChatRun::receive);
  connect(reply, &QNetworkReply::finished, this, [this, reply] {
    if (m_done) {
      reply->deleteLater();
      return;
    }
    receive();
    if (m_done)
      return;
    const auto status =
        reply->attribute(QNetworkRequest::HttpStatusCodeAttribute).toInt();
    const bool ok = status == 200 && reply->error() == QNetworkReply::NoError;
    m_reply = nullptr;
    reply->deleteLater();
    m_timeout.stop();
    if (!ok) {
      if (status == 401 || status == 429)
        publish({{"kind", "accountUnavailable"},
                 {"status",
                  status == 401 ? accounts::NeedsLogin : accounts::Limited}});
      finish(
          int(State::Failed),
          QStringLiteral("模型请求失败（HTTP %1），未自动重试。").arg(status));
      return;
    }
    if (!m_complete || (m_reason != "stop" && m_reason != "tool_calls")) {
      finish(int(State::Failed),
             QStringLiteral("模型响应未正常完成或被截断，已有内容保留。"));
      return;
    }
    flush();
    publish({{"kind", "accountInfo"}});
    if (!m_usage.isEmpty())
      publish({{"kind", "usage"}, {"usage", m_usage}});
    publish({{"kind", "itemEnd"},
             {"item", m_item},
             {"state", int(State::Complete)}});
    if (m_calls.isEmpty()) {
      finish(int(State::Complete), QStringLiteral("模型 API 执行完成"));
      return;
    }
    if (m_reason != "tool_calls") {
      finish(int(State::Failed), QStringLiteral("模型工具结束标记无效。"));
      return;
    }
    m_pending = {};
    QJsonArray calls;
    QSet<QString> ids;
    for (const auto &call : m_calls) {
      const auto id = call["id"].toString();
      if (id.isEmpty() || id.size() > 256 || ids.contains(id) ||
          call["type"] != "function") {
        finish(int(State::Failed), QStringLiteral("模型工具调用标识无效。"));
        return;
      }
      ids.insert(id);
      calls.append(call);
      m_pending.append(call);
    }
    m_messages.append(QJsonObject{
        {"role", "assistant"}, {"content", m_text}, {"tool_calls", calls}});
    m_tool = 0;
    nextTool();
  });
}
void ChatRun::receive() {
  if (m_done || !m_reply)
    return;
  m_buffer += m_reply->read(2097153);
  if (m_buffer.size() > 2097152) {
    finish(int(State::Failed), QStringLiteral("模型流式事件超过容量限制。"));
    return;
  }
  m_buffer.replace("\r\n", "\n");
  while (!m_done) {
    const auto end = m_buffer.indexOf("\n\n");
    if (end < 0)
      break;
    const auto event = m_buffer.left(end);
    m_buffer.remove(0, end + 2);
    QByteArray data;
    for (const auto &line : event.split('\n'))
      if (line.startsWith("data:")) {
        if (!data.isEmpty())
          data += '\n';
        data += line.mid(5).trimmed();
      }
    if (data.isEmpty())
      continue;
    if (data == "[DONE]") {
      m_complete = true;
      continue;
    }
    QJsonParseError error;
    const auto doc = QJsonDocument::fromJson(data, &error);
    if (error.error != QJsonParseError::NoError || !doc.isObject()) {
      finish(int(State::Failed), QStringLiteral("模型流式数据格式无效。"));
      return;
    }
    chunk(doc.object());
  }
}
void ChatRun::chunk(const QJsonObject &object) {
  if (object.contains("error")) {
    finish(int(State::Failed), QStringLiteral("模型服务返回错误。"));
    return;
  }
  const auto usage = object["usage"].toObject();
  for (const auto &pair : {qMakePair("prompt_tokens", "input_tokens"),
                           qMakePair("completion_tokens", "output_tokens"),
                           qMakePair("total_tokens", "total_tokens")}) {
    if (usage.contains(pair.first)) {
      const auto value = usage[pair.first].toInteger(-1);
      if (value < 0 || value > 1000000000) {
        finish(int(State::Failed), QStringLiteral("模型用量字段无效。"));
        return;
      }
      m_usage.insert(pair.second, m_usage[pair.second].toInteger() + value);
    }
  }
  const auto choices = object["choices"].toArray();
  if (choices.isEmpty())
    return;
  if (choices.size() != 1 ||
      choices.first().toObject()["index"].toInt(-1) != 0) {
    finish(int(State::Failed), QStringLiteral("模型返回了不支持的候选数量。"));
    return;
  }
  const auto choice = choices.first().toObject(),
             delta = choice["delta"].toObject();
  if (choice["finish_reason"].isString())
    m_reason = choice["finish_reason"].toString();
  const auto text = delta["content"].toString();
  m_bytes += text.toUtf8().size();
  if (m_bytes > 1048576) {
    finish(int(State::Failed), QStringLiteral("模型输出超过容量限制。"));
    return;
  }
  m_text += text;
  m_delta += text;
  if (!text.isEmpty() && !m_flush.isActive())
    m_flush.start();
  for (const auto &v : delta["tool_calls"].toArray()) {
    const auto part = v.toObject();
    const auto index = part["index"].toInt(-1);
    if (index < 0 || index >= 16 ||
        m_spec["gateway"].toObject()["tools"] != 1) {
      finish(int(State::Failed), QStringLiteral("模型请求了未授权工具。"));
      return;
    }
    auto call = m_calls.value(index);
    auto fn = call["function"].toObject();
    const auto incoming = part["function"].toObject();
    for (const auto &key : {"name", "arguments"})
      if (incoming.contains(key))
        fn.insert(key, fn[key].toString() + incoming[key].toString());
    for (auto it = part.begin(); it != part.end(); ++it)
      if (it.key() != "index" && it.key() != "function")
        call.insert(it.key(), it.value());
    call.insert("function", fn);
    if (QJsonDocument(call).toJson().size() > 65536) {
      finish(int(State::Failed), QStringLiteral("模型工具参数超过容量限制。"));
      return;
    }
    m_calls.insert(index, call);
  }
}
void ChatRun::flush() {
  m_flush.stop();
  // 分片发布增量，避免累计正文重复排版及 JSON 转义后超过 IPC 帧上限。
  while (!m_delta.isEmpty()) {
    auto count = qMin(qsizetype(16384), m_delta.size());
    if (count < m_delta.size() && m_delta[count - 1].isHighSurrogate())
      --count;
    const auto text = m_delta.left(count);
    m_delta.remove(0, count);
    publish({{"kind", "output"},
             {"item", m_item},
             {"type", "assistant"},
             {"text", text},
             {"replace", false}});
  }
}
void ChatRun::nextTool() {
  if (m_done)
    return;
  if (m_tool >= m_pending.size()) {
    send();
    return;
  }
  const auto call = m_pending[m_tool].toObject();
  const auto name = call["function"].toObject()["name"].toString();
  if (name != "read_file" &&
      !(name == "write_file" && m_spec["write"].toBool())) {
    finish(int(State::Failed), QStringLiteral("模型请求了未提供的工具。"));
    return;
  }
  m_token = QUuid::createUuid().toString(QUuid::WithoutBraces);
  m_toolItem = QUuid::createUuid().toString(QUuid::WithoutBraces);
  publish(
      {{"kind", "approval"},
       {"token", m_token},
       {"detail",
        QStringLiteral("模型请求工作区工具：%1\n%2")
            .arg(name, call["function"].toObject()["arguments"].toString())}});
}
bool ChatRun::decide(const QString &token, bool allow) {
  if (m_done || m_token.isEmpty() || token != m_token)
    return false;
  m_token.clear();
  const auto call = m_pending[m_tool].toObject();
  const auto fn = call["function"].toObject();
  QJsonParseError error;
  const auto args =
      QJsonDocument::fromJson(fn["arguments"].toString().toUtf8(), &error);
  if (error.error != QJsonParseError::NoError || !args.isObject()) {
    finish(int(State::Failed), QStringLiteral("模型工具参数不是有效对象。"));
    return true;
  }
  const auto result =
      allow ? openai::fileTool(m_spec["cwd"].toString(),
                               m_spec["credentialFile"].toString(),
                               fn["name"].toString(), args.object(),
                               m_spec["write"].toBool())
            : openai::FileResult{false, QStringLiteral("用户拒绝执行。")};
  const auto output = result.text;
  // 厂商调用标识只用于协议关联，宿主消息使用独立的可信标识。
  publish({{"kind", "output"},
           {"item", m_toolItem},
           {"type", "tool"},
           {"title", fn["name"]},
           {"text", output},
           {"replace", true}});
  publish({{"kind", "itemEnd"},
           {"item", m_toolItem},
           {"state", int(!allow           ? State::Cancelled
                         : result.success ? State::Complete
                                          : State::Failed)}});
  m_messages.append(QJsonObject{
      {"role", "tool"}, {"tool_call_id", call["id"]}, {"content", output}});
  ++m_tool;
  QTimer::singleShot(0, this, &ChatRun::nextTool);
  return true;
}
void ChatRun::interrupt() {
  finish(int(State::Cancelled),
         QStringLiteral("已停止模型请求，已完成操作保留。"));
}
void ChatRun::finish(int state, const QString &detail) {
  if (m_done)
    return;
  m_done = true;
  m_timeout.stop();
  flush();
  if (m_reply) {
    m_reply->disconnect(this);
    m_reply->abort();
    m_reply->deleteLater();
    m_reply = nullptr;
  }
  m_key.fill(0);
  m_key.clear();
  publish({{"kind", "end"}, {"state", state}, {"detail", detail}});
  emit ended();
}
} // namespace exagent::gateway
