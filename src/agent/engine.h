#pragma once
#include "agent/models/gateway.h"
#include <QQueue>
#include <QSet>
namespace exagent::agent {
class Engine final : public QObject {
  Q_OBJECT
public:
  using Factory = models::Gateway::Factory;
  explicit Engine(QObject *parent = nullptr, QHash<int, Factory> adapters = {});
  void registerAdapter(int account, Factory factory);
  bool command(const QString &method, const QJsonObject &params,
               QString *error);
  void drain(const std::function<bool(const QJsonObject &)> &publish);
signals:
  void available();

private:
  QQueue<QJsonObject> events;
  qsizetype queuedBytes = 0;
  QHash<QString, RuntimeRun *> m_runs;
  models::Gateway m_gateway;
  QSet<QString> m_sessions;
};
} // namespace exagent::agent
