#pragma once
#include "plugins/mobile_gateway/http_server.h"
#include "plugins/workbench_control/control_host.h"
#include <QFileSystemWatcher>
#include <functional>
namespace exagent::teams::orchestration {
class TriggerRouter;
// 来源适配器只负责签名与接收；去重、路由、执行和结果均由独立路由服务处理。
class TriggerIngress final : public QObject {
public:
    TriggerIngress(TriggerRouter &,control::Host &);
    QJsonObject status() const;
    std::function<void()> changed;
private:
    mobile::Response request(const mobile::Request &);
    TriggerRouter &m_router;
    mobile::HttpServer m_server;
    void stop();
    void listen(int port,quint64 generation,int attempt);
    enum State : int { Stopped=0, Listening=1, Preparing=2, Failed=3, Retrying=4 };
    State m_state=Stopped;
    bool m_keyReading=false;
    quint64 m_generation=0;
    QString m_trigger,m_keyFile,m_error;
    QByteArray m_secret;
    QFileSystemWatcher m_keyWatcher;
};
}
