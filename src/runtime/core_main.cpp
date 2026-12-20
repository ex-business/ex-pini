#include "forward.h"
#include "services/local/service_worker.h"
#include "plugins/team_directory/orchestration/graph_execution.h"
#include "plugins/team_directory/orchestration/plan_contract.h"
#include <QFile>
#include <QJsonDocument>
#include <cstdio>

namespace {
int validate(const QByteArray &command) {
    using namespace exagent::teams::orchestration;
    QFile input;
    if (!input.open(stdin, QIODevice::ReadOnly)) return 2;
    constexpr int limit = 2 * 1024 * 1024;
    const auto data = input.read(limit + 1);
    QString error;
    QJsonObject result;
    if (data.size() > limit)
        error = QStringLiteral("流程输入超过上限。");
    else if (command == "--validate-plan")
        result = parsePlan(QString::fromUtf8(data), &error);
    else {
        result = QJsonDocument::fromJson(data).object();
        error = validateExecutionGraph(result).join('\n');
    }
    // 这里只做结构校验，实际派发仍必须由项目宿主验证员工、权限与当前版本。
    const auto reply = error.isEmpty() ? QJsonObject{{"ok", true}, {"result", result}}
                                       : QJsonObject{{"ok", false}, {"error", error}};
    std::puts(QJsonDocument(reply).toJson(QJsonDocument::Compact).constData());
    return error.isEmpty() ? 0 : 2;
}
}
int main(int argc, char **argv) {
    const QByteArray command = argc > 1 ? argv[1] : "";
    // 兼容旧入口允许实例参数先出现的顺序，避免与完整宿主循环转发。
    for (int i = 1; i < argc; ++i)
        if (QByteArray(argv[i]) == "--agent-worker" || QByteArray(argv[i]) == "--ipc-service")
            return exagent::runServiceWorker(argc, argv);
    QCoreApplication app(argc, argv);
    if (argc == 2 && command == "--help") {
        std::puts("pini-runtime --validate-plan | --validate-graph  (JSON stdin)\n"
                  "pini-runtime [--instance-profile UUID]  (完整工作台宿主)\n"
                  "使用 pini list 发现命令，安全退出请调用 pini automations.background.handoff。");
        return 0;
    }
    if (argc == 2 && (command == "--validate-plan" || command == "--validate-graph"))
        return validate(command);
    // 原本机控制端点仍由完整工作台提供。替换进程保留监督 PID 和原有退出语义。
    return exagent::runtime::forwardTo("pini-workbench-host", argv);
}
