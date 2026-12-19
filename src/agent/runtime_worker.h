#pragma once
#include "agent/models/gateway.h"
#include <QQueue>
#include <QSet>
namespace exagent::agent {
class Worker final : public QObject {
  Q_OBJECT
public:
  using Factory = models::Gateway::Factory;
  explicit Worker(QObject *parent = nullptr, QHash<int, Factory> adapters = {});
  void registerAdapter(int account, Factory factory);
  bool command(const QString &method, const QJsonObject &params,
               QString *error);
  QQueue<QJsonObject> events;
  qsizetype queuedBytes = 0;
signals:
  void available();

private:
  QHash<QString, RuntimeRun *> m_runs;
  models::Gateway m_gateway;
  QSet<QString> m_sessions;
};
} // namespace exagent::agent
