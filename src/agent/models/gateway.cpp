#include "gateway.h"
#include "agent/cli/cli_run.h"
#include "agent/codex/codex_run.h"
#include "agent/openai/responses_run.h"
#include "plugins/acp_agent/acp_run.h"
#include "plugins/model_gateway/chat_run.h"

namespace exagent::models {
using namespace exagent::agent;

Gateway::Gateway(QHash<int, Factory> adapters)
    : m_factories(std::move(adapters)) {
  registerAdapter(AcpNative, [](QJsonObject p, QObject *owner) {
    return new acp::Run(std::move(p), owner);
  });
  registerAdapter(PiNative, cli::createPi);
  registerAdapter(ClaudeNative, cli::createClaude);
  registerAdapter(SystemCodex, [](QJsonObject p, QObject *owner) {
    return new codex::Run(std::move(p), owner);
  });
  registerAdapter(DedicatedCodex, [](QJsonObject p, QObject *owner) {
    return new codex::Run(std::move(p), owner);
  });
  registerAdapter(OpenAIResponses, [](QJsonObject p, QObject *owner) {
    return new openai::ResponsesRun(std::move(p), owner);
  });
  registerAdapter(ModelGateway, [](QJsonObject p, QObject *owner) {
    return new gateway::ChatRun(std::move(p), owner);
  });
}
void Gateway::registerAdapter(int account, Factory factory) {
  if (account > 0 && factory && !m_factories.contains(account))
    m_factories.insert(account, std::move(factory));
}

RuntimeRun *Gateway::create(const QJsonObject &request, QObject *owner) const {
  const int account = request["account"].toInt();
  const auto factory = m_factories.value(account);
  // 不认识的模型不能回退到默认账号，避免误投递。
  return account > 0 && factory ? factory(request, owner) : nullptr;
}
} // namespace exagent::models
